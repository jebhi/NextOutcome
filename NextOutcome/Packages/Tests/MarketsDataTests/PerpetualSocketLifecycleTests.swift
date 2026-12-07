import XCTest
import MarketsDomain
@testable import MarketsData

private enum SocketTestError: Error { case closed }
private final class ControlledPerpetualConnection: PerpetualSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []
    private var queue: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var closed = false
    var isClosed: Bool { lock.withLock { closed } }
    func send(_ text: String) async throws { try lock.withLock { if closed { throw SocketTestError.closed }; messages.append(text) } }
    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                if closed { continuation.resume(throwing: SocketTestError.closed) }
                else if !queue.isEmpty { continuation.resume(returning: queue.removeFirst()) }
                else { waiter = continuation }
            }
        }
    }
    func ping() async throws { try lock.withLock { if closed { throw SocketTestError.closed } } }
    func close() {
        let pending = lock.withLock { () -> CheckedContinuation<Data, Error>? in
            closed = true
            let pending = waiter; waiter = nil; return pending
        }
        pending?.resume(throwing: SocketTestError.closed)
    }
    func feed(_ text: String) {
        let data = Data(text.utf8)
        let pending = lock.withLock { () -> CheckedContinuation<Data, Error>? in
            guard !closed else { return nil }
            let pending = waiter; waiter = nil
            if pending == nil { queue.append(data) }
            return pending
        }
        pending?.resume(returning: data)
    }
    func requests(_ req: String, channel: String) -> Int {
        lock.withLock { messages.filter {
            guard let item = try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] else { return false }
            return item["req"] as? String == req && (item["chs"] as? [String] ?? []).contains(channel)
        }.count }
    }
}
private final class ControlledPerpetualFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var connections: [ControlledPerpetualConnection] = []
    var count: Int { lock.withLock { connections.count } }
    func open() -> ControlledPerpetualConnection {
        lock.withLock { let connection = ControlledPerpetualConnection(); connections.append(connection); return connection }
    }
    func connection(_ index: Int) -> ControlledPerpetualConnection? { lock.withLock { connections.indices.contains(index) ? connections[index] : nil } }
}
private actor PerpetualEventRecorder {
    var quotes: [PerpetualQuote] = []
    var disconnected = 0
    var trades: [PerpetualExecutedTrade] = []
    func record(_ event: PerpetualLiveEvent) {
        switch event { case .trade(let trade): trades.append(trade); case .ticker(let quote): quotes.append(quote); case .connection(false): disconnected += 1; default: break }
    }
}
final class PerpetualSocketLifecycleTests: XCTestCase {
    func testPongThenTeardownErrorCompletesOnce() async throws {
        try await URLSessionPerpetualConnection.awaitPong { reply in
            reply(nil)
            reply(SocketTestError.closed)
        }
    }

    func testPingTeardownErrorSurvivesLateSuccess() async {
        do {
            try await URLSessionPerpetualConnection.awaitPong { reply in
                reply(SocketTestError.closed)
                reply(nil)
            }
            XCTFail("The first terminal event was an error")
        } catch { XCTAssertTrue(error is SocketTestError) }
    }

    func testPingCancellationWithoutCallbackReleasesWaiter() async {
        let sent = expectation(description: "ping sent")
        let waiter = Task {
            try await URLSessionPerpetualConnection.awaitPong { _ in sent.fulfill() }
        }
        await fulfillment(of: [sent], timeout: 2)
        waiter.cancel()
        do { try await waiter.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    private func eventually(_ condition: @escaping () async -> Bool) async throws {
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Expected socket lifecycle condition did not occur")
    }
    private func observe(_ stream: PerpetualLiveStream, id: Int, into recorder: PerpetualEventRecorder) -> Task<Void, Never> {
        Task { for await event in stream.liveUpdates(instrumentID: id, candleInterval: "1s") { await recorder.record(event) } }
    }
    private func ticker(_ sequence: Int, time: Int64, id: Int = 6) -> String {
        "{\"ch\":\"tickers::\(id)\",\"data\":{\"iid\":\(id),\"mark\":\"100\"},\"ets\":\(time),\"sq\":\(sequence)}"
    }
    func testSharedSocketSubscriptionsAndLastCancellationReleaseCorrectChannels() async throws {
        let factory = ControlledPerpetualFactory()
        let stream = PerpetualLiveStream(fetch: { [] }, connect: { factory.open() })
        let firstRecord = PerpetualEventRecorder(), secondRecord = PerpetualEventRecorder(), otherRecord = PerpetualEventRecorder()
        let first = observe(stream, id: 6, into: firstRecord)
        let second = observe(stream, id: 6, into: secondRecord)
        let other = observe(stream, id: 7, into: otherRecord)
        defer { first.cancel(); second.cancel(); other.cancel() }
        try await eventually { factory.connection(0)?.requests("sub", channel: "tickers::7") == 1 }
        let connection = try XCTUnwrap(factory.connection(0))
        XCTAssertEqual(factory.count, 1)
        XCTAssertEqual(connection.requests("sub", channel: "tickers::6"), 1)
        connection.feed(ticker(1, time: 1_000_000))
        try await eventually {
            let firstCount = await firstRecord.quotes.count, secondCount = await secondRecord.quotes.count
            return firstCount == 1 && secondCount == 1
        }
        let otherCount = await otherRecord.quotes.count
        XCTAssertEqual(otherCount, 0)
        first.cancel()
        // Cancellation leaves the shared asset subscribed; routing a new frame proves the survivor remains alive.
        connection.feed(ticker(2, time: 1_000_100))
        try await eventually { await secondRecord.quotes.count == 2 }
        XCTAssertEqual(connection.requests("unsub", channel: "tickers::6"), 0)
        second.cancel()
        try await eventually { connection.requests("unsub", channel: "tickers::6") == 1 }
        XCTAssertFalse(connection.isClosed)
        XCTAssertEqual(connection.requests("unsub", channel: "tickers::7"), 0)
        other.cancel()
        try await eventually { connection.isClosed }
        XCTAssertEqual(factory.count, 1)
    }
    func testDisconnectResubscribesOnceWithoutReplayingCacheAndStopsAfterFinalCancel() async throws {
        let factory = ControlledPerpetualFactory()
        let stream = PerpetualLiveStream(fetch: { [] }, connect: { factory.open() })
        let record = PerpetualEventRecorder()
        let consumer = observe(stream, id: 6, into: record)
        defer { consumer.cancel() }
        try await eventually { factory.connection(0)?.requests("sub", channel: "tickers::6") == 1 }
        let initial = try XCTUnwrap(factory.connection(0))
        initial.feed(ticker(1, time: 1_000_000))
        initial.feed(ticker(1, time: 1_000_000))
        try await eventually { await record.quotes.count == 1 }
        initial.close()
        try await eventually { factory.connection(1)?.requests("sub", channel: "tickers::6") == 1 }
        let reconnected = try XCTUnwrap(factory.connection(1))
        let afterReconnect = await record.quotes.count, disconnects = await record.disconnected
        XCTAssertEqual(afterReconnect, 1)
        XCTAssertGreaterThanOrEqual(disconnects, 2)
        XCTAssertEqual(factory.count, 2)
        reconnected.feed(ticker(2, time: 1_000_200))
        try await eventually { await record.quotes.count == 2 }
        consumer.cancel()
        try await eventually { reconnected.isClosed }
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(factory.count, 2)
    }
    func testExecutedTradesReachChartObserversWithActualPriceAndQuantity() async throws {
        let factory = ControlledPerpetualFactory()
        let stream = PerpetualLiveStream(fetch: { [] }, connect: { factory.open() })
        let recorder = PerpetualEventRecorder()
        let observer = observe(stream, id: 6, into: recorder)
        defer { observer.cancel() }
        try await eventually { factory.connection(0)?.requests("sub", channel: "trades::6") == 1 }
        let payload = #"{"ch":"trades::6","sq":1,"data":[{"iid":6,"tid":10,"p":"105.25","qty":"2","ts":1000000}]}"#
        factory.connection(0)?.feed(payload)
        try await eventually { await recorder.trades.count == 1 }
        let firstTrade = await recorder.trades.first
        let trade = try XCTUnwrap(firstTrade)
        XCTAssertEqual(trade.price * trade.quantity, Decimal(string: "210.5"))
        XCTAssertEqual(trade.timestamp.timeIntervalSince1970, 1000)
        factory.connection(0)?.feed(payload)
        try await Task.sleep(nanoseconds: 20_000_000)
        let count = await recorder.trades.count
        XCTAssertEqual(count, 1)
    }

    func testTradeNumberCanBeReusedByAnotherInstrument() async throws {
        let factory = ControlledPerpetualFactory()
        let stream = PerpetualLiveStream(fetch: { [] }, connect: { factory.open() })
        let first = PerpetualEventRecorder(), second = PerpetualEventRecorder()
        let firstTask = observe(stream, id: 6, into: first)
        let secondTask = observe(stream, id: 7, into: second)
        defer { firstTask.cancel(); secondTask.cancel() }
        try await eventually {
            guard let connection = factory.connection(0) else { return false }
            return connection.requests("sub", channel: "trades::6") == 1 &&
                   connection.requests("sub", channel: "trades::7") == 1
        }
        let connection = try XCTUnwrap(factory.connection(0))
        for asset in [6, 7] {
            connection.feed(#"{"ch":"trades::\#(asset)","sq":1,"data":[{"iid":\#(asset),"tid":10,"side":"long","p":"2","qty":"3","ts":1000000}]}"#)
        }
        try await eventually {
            let a = await first.trades, b = await second.trades
            return a.map(\.instrumentID) == [6] && b.map(\.instrumentID) == [7]
        }
    }

}
