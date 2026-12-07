import XCTest
import Foundation
import OrderbookDomain
import DesignSystem
@testable import OrderbookPresentation

private final class ManualProbabilityProvider: ProbabilityStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<ProbabilityLiveEvent>.Continuation?
    func prices(assetID: String) -> AsyncStream<Decimal> {
        AsyncStream { $0.yield(Decimal(string: "0.95")!); $0.finish() }
    }
    func liveUpdates(assetID: String) -> AsyncStream<ProbabilityLiveEvent> {
        AsyncStream { continuation in
            lock.lock(); self.continuation = continuation; lock.unlock()
        }
    }
    func send(_ event: ProbabilityLiveEvent) {
        lock.lock(); let sink = continuation; lock.unlock(); sink?.yield(event)
    }
}
private struct CapabilityRepository: OrderbookRepository {
    func book(assetID: String) async throws -> OrderBook { OrderBook(assetID: assetID, lastTradePrice: Decimal(string: "0.9")!) }
    func priceHistory(assetID: String, interval: PriceHistoryInterval) async throws -> [PriceHistoryPoint] {
        [.init(date: Date().addingTimeInterval(-300), price: Decimal(string: "0.2")!)]
    }
    func serverTime() async throws -> Date { Date() }
    func recentTrades(eventID: String, limit: Int) async throws -> [RecentTrade] { [] }
    func recentTrades(conditionIDs: [String], assetIDs: [String]?, limit: Int) async throws -> [RecentTrade] { [] }
}
private struct CapabilityBookStream: MarketStreaming {
    func events(assetID: String) -> AsyncStream<OrderBookEvent> { AsyncStream { $0.finish() } }
}

@MainActor
final class MarketLiveRealtimeCapabilityTests: XCTestCase {
    private func makeModel() -> MarketLiveViewModel {
        let repository = CapabilityRepository()
        return MarketLiveViewModel(assetID: "a", observeBook: .init(repository: repository, stream: CapabilityBookStream()),
                                   fetchHistory: .init(repository: repository))
    }
    func testMonthlyProbabilityRangesUseThirtyDaysOfMonthlyHistory() {
        XCTAssertEqual(ChartTimeRange.oneMonth.title, "1M")
        XCTAssertEqual(ChartTimeRange.oneMonth.historyInterval, .oneMonth)
        XCTAssertEqual(ChartTimeRange.oneMonth.duration, 30 * 86_400)
        XCTAssertEqual(CryptoChartRange.oneMonth.historyInterval, .oneMonth)
        XCTAssertEqual(CryptoChartRange.oneMonth.duration, ChartTimeRange.oneMonth.duration)
    }

    func testRealtimeIsHiddenUntilActualSubscriptionQuoteArrives() async throws {
        let provider = ManualProbabilityProvider(), model = makeModel()
        model.start(probabilityStream: provider)
        defer { model.stop() }
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(model.range, .all)
        XCTAssertFalse(model.hasRealtime)
        XCTAssertEqual(model.availableRanges, [.all, .oneHour, .oneDay, .oneWeek, .oneMonth])
        provider.send(.connection(.live))
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertFalse(model.hasRealtime)
        provider.send(.quote(.init(date: Date(), price: Decimal(string: "0.55")!)))
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(model.availableRanges.contains(.realtime))
        model.range = .realtime
        XCTAssertEqual(model.history.map(\.price), [Decimal(string: "0.55")!])
    }
    func testHistoricalChartStaysFrozenWhileLiveUpdatesAndReconnectRevokesCapability() async throws {
        let provider = ManualProbabilityProvider(), model = makeModel()
        model.start(probabilityStream: provider)
        defer { model.stop() }
        try await Task.sleep(nanoseconds: 20_000_000)
        model.range = .oneDay
        try await Task.sleep(nanoseconds: 20_000_000)
        let snapshot = model.history
        provider.send(.quote(.init(date: Date(), price: Decimal(string: "0.7")!)))
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(model.history, snapshot)
        XCTAssertTrue(model.hasRealtime)
        model.range = .realtime
        XCTAssertEqual(model.history.last?.price, Decimal(string: "0.7")!)
        provider.send(.connection(.reconnecting))
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertFalse(model.hasRealtime)
        XCTAssertEqual(model.range, .all)
    }
}
