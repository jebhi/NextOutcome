import XCTest
import OrderbookDomain
@testable import OrderbookData

private enum RTDSTestError: Error { case closed }

private final class ControlledRTDSConnection: RTDSConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Data] = []
    private var receiver: CheckedContinuation<Data, Error>?
    private var sender: CheckedContinuation<Void, Error>?
    private var sent: [String] = []
    private var closed = false
    let holdsReceiveOnClose: Bool
    let holdsSend: Bool

    init(holdsReceiveOnClose: Bool = false, holdsSend: Bool = false) {
        self.holdsReceiveOnClose = holdsReceiveOnClose
        self.holdsSend = holdsSend
    }

    var isClosed: Bool { lock.withLock { closed } }
    var hasReceiver: Bool { lock.withLock { receiver != nil } }
    var hasSender: Bool { lock.withLock { sender != nil } }
    var subscriptionCount: Int { lock.withLock { sent.filter { $0.contains("subscribe") }.count } }

    func send(_ text: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.withLock {
                if closed { continuation.resume(throwing: RTDSTestError.closed) }
                else if holdsSend && text.contains("subscribe") { sender = continuation }
                else { sent.append(text); continuation.resume() }
            }
        }
    }

    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                if closed { continuation.resume(throwing: RTDSTestError.closed) }
                else if !queue.isEmpty { continuation.resume(returning: queue.removeFirst()) }
                else { receiver = continuation }
            }
        }
    }

    func close() {
        let pending = lock.withLock { () -> CheckedContinuation<Data, Error>? in
            closed = true
            guard !holdsReceiveOnClose else { return nil }
            let pending = receiver
            receiver = nil
            return pending
        }
        pending?.resume(throwing: RTDSTestError.closed)
    }

    /// Delivers an old callback even after close, like a delayed URLSession completion.
    func feed(_ text: String) {
        let data = Data(text.utf8)
        let pending = lock.withLock { () -> CheckedContinuation<Data, Error>? in
            let pending = receiver
            receiver = nil
            if pending == nil, !closed { queue.append(data) }
            return pending
        }
        pending?.resume(returning: data)
    }

    func releaseBlockedOperations() {
        let pending = lock.withLock { () -> (CheckedContinuation<Data, Error>?, CheckedContinuation<Void, Error>?) in
            let pending = (receiver, sender)
            receiver = nil
            sender = nil
            return pending
        }
        pending.0?.resume(throwing: RTDSTestError.closed)
        pending.1?.resume(throwing: RTDSTestError.closed)
    }
}

private final class RTDSConnectionFactory: @unchecked Sendable {
    private let lock = NSLock()
    private let first: ControlledRTDSConnection
    private var connections: [ControlledRTDSConnection] = []

    init(first: ControlledRTDSConnection) { self.first = first }
    var count: Int { lock.withLock { connections.count } }
    func open() -> ControlledRTDSConnection {
        lock.withLock {
            let connection = connections.isEmpty ? first : ControlledRTDSConnection()
            connections.append(connection)
            return connection
        }
    }
    func connection(_ index: Int) -> ControlledRTDSConnection? {
        lock.withLock { connections.indices.contains(index) ? connections[index] : nil }
    }
    func cleanup() {
        let active = lock.withLock { connections }
        for connection in active { connection.close(); connection.releaseBlockedOperations() }
    }
}

private actor RTDSUpdateRecorder {
    private(set) var prices: [Decimal] = []
    func record(_ update: CryptoSpotPriceUpdate) {
        if case .tick(let point) = update { prices.append(point.price) }
    }
}

final class RTDSSocketLifecycleTests: XCTestCase {
    private let topic = "crypto_prices_twap_sixty"

    private func frame(_ timestamp: Int, price: Int = 60_000) -> String {
        "{\"topic\":\"\(topic)\",\"type\":\"update\",\"payload\":{\"symbol\":\"btc/usd\",\"timestamp\":\(timestamp),\"value\":\(price)}}"
    }

    private func historyFrame(_ timestamp: Int) -> String {
        "{\"topic\":\"\(topic)\",\"type\":\"subscribe\",\"payload\":{\"symbol\":\"btc/usd\",\"data\":[{\"timestamp\":\(timestamp),\"value\":60000}]}}"
    }

    private func socket(_ factory: RTDSConnectionFactory) -> RTDSSocket {
        RTDSSocket(topic: topic, activityTimeout: .milliseconds(400),
                   watchdogInterval: .milliseconds(10), retryDelay: { _ in .milliseconds(10) },
                   connect: { factory.open() })
    }

    private func observe(_ socket: RTDSSocket, recorder: RTDSUpdateRecorder) -> Task<Void, Never> {
        Task { for await update in socket.priceUpdates(symbol: "BTC") { await recorder.record(update) } }
    }

    private func eventually(within timeout: Duration = .seconds(3), _ predicate: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if await predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("RTDS lifecycle condition did not complete")
    }

    func testHistoryReplayCannotExtendFirstLiveTickDeadline() async throws {
        let first = ControlledRTDSConnection()
        let factory = RTDSConnectionFactory(first: first)
        let consumer = observe(socket(factory), recorder: RTDSUpdateRecorder())
        defer { consumer.cancel(); factory.cleanup() }
        try await eventually { first.hasReceiver }
        try await Task.sleep(for: .milliseconds(220))
        first.feed(historyFrame(1_000_000))
        try await eventually(within: .milliseconds(300)) { factory.connection(1)?.hasReceiver == true }
        XCTAssertTrue(first.isClosed, "Historical replay must not postpone recovery of a silent live feed")

        let second = try XCTUnwrap(factory.connection(1))
        try await Task.sleep(for: .milliseconds(220))
        second.feed(historyFrame(1_000_000))
        try await eventually(within: .milliseconds(300)) { factory.connection(2)?.hasReceiver == true }
        XCTAssertTrue(second.isClosed, "Replaying the same old history on another connection must not restart its deadline")
    }

    func testHistoryAndPongCannotKeepAStalledLiveConnectionAlive() async throws {
        let first = ControlledRTDSConnection()
        let factory = RTDSConnectionFactory(first: first)
        let recorder = RTDSUpdateRecorder()
        let socket = RTDSSocket(topic: topic, activityTimeout: .seconds(1),
                                liveActivityTimeout: .milliseconds(200),
                                watchdogInterval: .milliseconds(10), retryDelay: { _ in .milliseconds(10) },
                                connect: { factory.open() })
        let consumer = observe(socket, recorder: recorder)
        defer { consumer.cancel(); factory.cleanup() }
        try await eventually { first.hasReceiver }
        first.feed(frame(1_000_000))
        try await eventually { await recorder.prices.count == 1 }
        try await Task.sleep(for: .milliseconds(100))
        first.feed("pong")
        first.feed(historyFrame(1_001_000))
        try await eventually(within: .milliseconds(250)) { factory.connection(1)?.hasReceiver == true }
        XCTAssertTrue(first.isClosed)
        factory.connection(1)?.feed(frame(1_002_000, price: 60_010))
        try await eventually { await recorder.prices.count == 2 }
    }

    func testReconnectBackoffStaysBoundedForShortMarketWindows() {
        for attempt in 1...20 {
            let delay = RTDSSocket.backoff(attempt)
            XCTAssertGreaterThanOrEqual(delay, .milliseconds(400))
            XCTAssertLessThanOrEqual(delay, .seconds(6))
        }
    }

    func testHungReceiveReconnectsAndRejectsLateOldConnectionFrames() async throws {
        let first = ControlledRTDSConnection(holdsReceiveOnClose: true)
        let factory = RTDSConnectionFactory(first: first)
        let recorder = RTDSUpdateRecorder()
        let consumer = observe(socket(factory), recorder: recorder)
        defer { consumer.cancel(); factory.cleanup() }
        try await eventually { first.hasReceiver }
        first.feed(frame(1_000_000))
        try await eventually { await recorder.prices.count == 1 }
        try await eventually { factory.connection(1)?.hasReceiver == true }
        XCTAssertTrue(first.isClosed)
        XCTAssertTrue(first.hasReceiver)
        let second = try XCTUnwrap(factory.connection(1))
        XCTAssertEqual(second.subscriptionCount, 1)
        second.feed(frame(1_001_000, price: 60_001))
        try await eventually { await recorder.prices.count == 2 }
        first.feed(frame(1_002_000, price: 99_999))
        second.feed(frame(1_003_000, price: 60_002))
        try await eventually { await recorder.prices.count == 3 }
        let prices = await recorder.prices
        XCTAssertEqual(prices, [60_000, 60_001, 60_002])
    }

    func testHungSubscriptionSendDoesNotBlockReplacement() async throws {
        let first = ControlledRTDSConnection(holdsSend: true)
        let factory = RTDSConnectionFactory(first: first)
        let recorder = RTDSUpdateRecorder()
        let consumer = observe(socket(factory), recorder: recorder)
        defer { consumer.cancel(); factory.cleanup() }
        try await eventually { first.hasSender }
        try await eventually { factory.connection(1)?.hasReceiver == true }
        XCTAssertTrue(first.isClosed)
        factory.connection(1)?.feed(frame(1_000_000))
        try await eventually { await recorder.prices.count == 1 }
    }

    func testCancellationClosesHungConnectionWithoutReconnecting() async throws {
        let first = ControlledRTDSConnection(holdsReceiveOnClose: true)
        let factory = RTDSConnectionFactory(first: first)
        let consumer = observe(socket(factory), recorder: RTDSUpdateRecorder())
        defer { consumer.cancel(); factory.cleanup() }
        try await eventually { first.hasReceiver }
        consumer.cancel()
        try await eventually { first.isClosed }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(factory.count, 1)
    }

    func testSlowFirstPriceAndUnchangedPricesWithNewTimestampsKeepConnection() async throws {
        let first = ControlledRTDSConnection()
        let factory = RTDSConnectionFactory(first: first)
        let recorder = RTDSUpdateRecorder()
        let consumer = observe(socket(factory), recorder: recorder)
        defer { consumer.cancel(); factory.cleanup() }
        try await eventually { first.hasReceiver }
        for index in 1...5 {
            try await Task.sleep(for: .milliseconds(100))
            first.feed(frame(1_000_000 + index * 1_000))
            try await eventually { await recorder.prices.count == index }
        }
        XCTAssertEqual(factory.count, 1)
        XCTAssertFalse(first.isClosed)
    }
}
