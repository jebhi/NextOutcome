import XCTest
import OrderbookDomain
@testable import OrderbookData

private final class QuoteSocket: MarketStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<OrderBookEvent>.Continuation?
    private var starts = 0, stops = 0
    var counts: (Int, Int) { lock.lock(); defer { lock.unlock() }; return (starts, stops) }
    func events(assetID: String) -> AsyncStream<OrderBookEvent> {
        AsyncStream { continuation in
            lock.lock(); starts += 1; self.continuation = continuation; lock.unlock()
            continuation.onTermination = { _ in self.lock.lock(); self.stops += 1; self.lock.unlock() }
        }
    }
    func send(_ event: OrderBookEvent) {
        lock.lock(); let target = continuation; lock.unlock(); target?.yield(event)
    }
}
private struct QuoteRepository: OrderbookRepository {
    var seed: OrderBook? = nil
    func book(assetID: String) async throws -> OrderBook { seed ?? OrderBook(assetID: assetID) }
    func priceHistory(assetID: String, interval: PriceHistoryInterval) async throws -> [PriceHistoryPoint] { [] }
    func serverTime() async throws -> Date { Date() }
    func recentTrades(eventID: String, limit: Int) async throws -> [RecentTrade] { [] }
    func recentTrades(conditionIDs: [String], assetIDs: [String]?, limit: Int) async throws -> [RecentTrade] { [] }
}
private actor QuoteCollector {
    var values: [Decimal] = []
    func append(_ value: Decimal) { values.append(value) }
}
private actor LiveQuoteCollector {
    var values: [PriceHistoryPoint] = []
    func append(_ event: ProbabilityLiveEvent) { if case .quote(let point) = event { values.append(point) } }
}
final class LiveProbabilityStreamTests: XCTestCase {
    func testRestSeedCacheReplayAndConnectionHandshakeCannotProveRealtime() async throws {
        let socket = QuoteSocket()
        let seed = OrderBook(assetID: "a", bids: [.init(price: Decimal(string: "0.4")!, size: 1)],
                             asks: [.init(price: Decimal(string: "0.5")!, size: 1)])
        let provider = LiveProbabilityStream(repository: QuoteRepository(seed: seed), stream: socket)
        let cached = QuoteCollector(), live = LiveQuoteCollector()
        let t1 = Task { for await value in provider.prices(assetID: "a") { await cached.append(value) } }
        let t2 = Task { for await event in provider.liveUpdates(assetID: "a") { await live.append(event) } }
        defer { t1.cancel(); t2.cancel() }
        try await Task.sleep(nanoseconds: 80_000_000)
        socket.send(.connectionState(.live))
        socket.send(.tickSize(Decimal(string: "0.01")!))
        // A partial delta cannot borrow REST asks to produce a "live" midpoint.
        socket.send(.priceChanges([.init(side: .bid, price: Decimal(string: "0.4")!, size: 2)]))
        try await Task.sleep(nanoseconds: 80_000_000)
        let seeded = await cached.values, observed = await live.values
        XCTAssertEqual(seeded, [Decimal(string: "0.45")!])
        XCTAssertTrue(observed.isEmpty)
        socket.send(.snapshot(bids: seed.bids, asks: seed.asks, tickSize: nil, lastTrade: nil))
        try await Task.sleep(nanoseconds: 80_000_000)
        let received = await live.values
        XCTAssertEqual(received.map(\.price), [Decimal(string: "0.45")!])
        XCTAssertEqual(socket.counts.0, 1)
    }

    func testLiveChannelDoesNotReplayOldSocketValueToLateObserver() async throws {
        let socket = QuoteSocket()
        let provider = LiveProbabilityStream(repository: QuoteRepository(), stream: socket)
        let first = LiveQuoteCollector(), late = LiveQuoteCollector()
        let t1 = Task { for await event in provider.liveUpdates(assetID: "a") { await first.append(event) } }
        try await Task.sleep(nanoseconds: 80_000_000)
        socket.send(.lastTrade(Decimal(string: "0.6")!))
        try await Task.sleep(nanoseconds: 80_000_000)
        let t2 = Task { for await event in provider.liveUpdates(assetID: "a") { await late.append(event) } }
        defer { t1.cancel(); t2.cancel() }
        try await Task.sleep(nanoseconds: 80_000_000)
        let old = await first.values, pending = await late.values
        XCTAssertEqual(old.map(\.price), [Decimal(string: "0.6")!])
        XCTAssertTrue(pending.isEmpty)
        socket.send(.lastTrade(Decimal(string: "0.61")!))
        try await Task.sleep(nanoseconds: 80_000_000)
        let fresh = await late.values
        XCTAssertEqual(fresh.map(\.price), [Decimal(string: "0.61")!])
        XCTAssertEqual(socket.counts.0, 1)
    }

    func testSharesQuotesReplaysToLateObserverAndClosesAfterLastCancellation() async throws {
        let socket = QuoteSocket()
        let provider = LiveProbabilityStream(repository: QuoteRepository(), stream: socket)
        let first = QuoteCollector(), second = QuoteCollector()
        let t1 = Task { for await value in provider.prices(assetID: "a") { await first.append(value) } }
        try await Task.sleep(nanoseconds: 80_000_000)
        socket.send(.snapshot(bids: [.init(price: Decimal(string: "0.4")!, size: 1)],
                              asks: [.init(price: Decimal(string: "0.5")!, size: 1)], tickSize: nil, lastTrade: nil))
        try await Task.sleep(nanoseconds: 80_000_000)
        let t2 = Task { for await value in provider.prices(assetID: "a") { await second.append(value) } }
        try await Task.sleep(nanoseconds: 80_000_000)
        let a = await first.values, b = await second.values
        XCTAssertEqual(a, [Decimal(string: "0.45")!]); XCTAssertEqual(b, a)
        XCTAssertEqual(socket.counts.0, 1)
        t1.cancel()
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(socket.counts.1, 0)
        t2.cancel()
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(socket.counts.1, 1)
    }
}
