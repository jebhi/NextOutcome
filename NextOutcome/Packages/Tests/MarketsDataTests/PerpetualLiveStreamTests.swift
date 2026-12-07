import XCTest
import MarketsDomain
@testable import MarketsData

private actor TickerCounter {
    var count = 0
    func fetch() -> [PerpetualQuote] {
        count += 1
        return [PerpetualQuote(instrumentID: 1, markPrice: 100, indexPrice: nil, fundingRate: nil, openInterest: nil, timestamp: Date())]
    }
}
private enum BrowseSocketError: Error { case closed }
private final class BrowseTestSocket: PerpetualSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var queued: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var closed = false
    private var sent = 0
    var ready: Bool { lock.withLock { sent > 0 && waiter != nil } }
    func send(_ text: String) async throws { lock.withLock { sent += 1 } }
    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                if closed { continuation.resume(throwing: BrowseSocketError.closed) }
                else if !queued.isEmpty { continuation.resume(returning: queued.removeFirst()) }
                else { waiter = continuation }
            }
        }
    }
    func ping() async throws {}
    func close() {
        let pending = lock.withLock { () -> CheckedContinuation<Data, Error>? in
            closed = true; let pending = waiter; waiter = nil; return pending
        }
        pending?.resume(throwing: BrowseSocketError.closed)
    }
    func feed(sequence: Int, mark: Int, time: Int64, fields: String = "") {
        let data = Data("{\"ch\":\"tickers::1\",\"data\":{\"iid\":1,\"mark\":\"\(mark)\"\(fields)},\"ets\":\(time),\"sq\":\(sequence)}".utf8)
        let pending = lock.withLock { () -> CheckedContinuation<Data, Error>? in
            let pending = waiter; waiter = nil
            if pending == nil { queued.append(data) }
            return pending
        }
        pending?.resume(returning: data)
    }
}
private actor BrowseQuoteRecorder {
    private(set) var snapshots: [[PerpetualQuote]] = []
    var count: Int { snapshots.count }
    func append(_ snapshot: [PerpetualQuote]) { snapshots.append(snapshot) }
    func append(_ event: PerpetualLiveEvent) {
        if case .ticker(let quote) = event { snapshots.append([quote]) }
    }
    func last(_ id: Int = 1) -> PerpetualQuote? { snapshots.last?.first { $0.instrumentID == id } }
}

final class PerpetualLiveStreamTests: XCTestCase {
    private func eventually(_ predicate: @escaping () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if await predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Expected browse/detail stream condition did not occur")
    }
    private func source(_ socket: BrowseTestSocket) -> PerpetualLiveStream {
        PerpetualLiveStream(fetch: {
            [.init(instrumentID: 1, markPrice: 100, indexPrice: 99, fundingRate: 0.001,
                   openInterest: 10, timestamp: Date(timeIntervalSince1970: 1000)),
             .init(instrumentID: 2, markPrice: 200, indexPrice: 199, fundingRate: nil,
                   openInterest: nil, timestamp: Date(timeIntervalSince1970: 1000))]
        }, connect: { socket })
    }
    private func observe(_ updates: AsyncStream<[PerpetualQuote]>, into recorder: BrowseQuoteRecorder) -> Task<Void, Never> {
        Task { for await quotes in updates { await recorder.append(quotes) } }
    }

    func testBrowseCoalescesBurstToLatestButDetailAndLiveRiskEventsAreImmediate() async throws {
        let socket = BrowseTestSocket(), stream = source(socket)
        let browse = BrowseQuoteRecorder(), detail = BrowseQuoteRecorder(), live = BrowseQuoteRecorder()
        let browseTask = observe(stream.browseUpdates(), into: browse)
        let detailTask = observe(stream.updates(), into: detail)
        let liveTask = Task { for await event in stream.liveUpdates(instrumentID: 1, candleInterval: "1s") { await live.append(event) } }
        defer { browseTask.cancel(); detailTask.cancel(); liveTask.cancel() }
        try await eventually {
            let browseCount = await browse.count, detailCount = await detail.count
            return socket.ready && browseCount == 1 && detailCount >= 1
        }
        let count = await browse.count
        for value in 1...8 { socket.feed(sequence: value, mark: 100 + value, time: 1_000_000 + Int64(value)) }
        try await eventually {
            let detailMark = await detail.last()?.markPrice, liveMark = await live.last()?.markPrice
            return detailMark == 108 && liveMark == 108
        }
        let immediately = await browse.last()?.markPrice, immediateCount = await browse.count
        XCTAssertEqual(immediately, 100)
        XCTAssertEqual(immediateCount, count)
        try await eventually { await browse.last()?.markPrice == 108 }
        let delivered = await browse.count, snapshot = await browse.snapshots.last
        XCTAssertEqual(delivered, count + 1)
        XCTAssertEqual(snapshot?.count, 2) // Catalogue identity is retained.
        XCTAssertEqual(snapshot?.first { $0.instrumentID == 2 }?.markPrice, 200)
        XCTAssertEqual(PerpetualLiveStream.browseInterval, .milliseconds(150))
    }

    func testBrowseSuppressesUnchangedTimestampAndBurstReturningToPublishedValues() async throws {
        let socket = BrowseTestSocket(), stream = source(socket)
        let browse = BrowseQuoteRecorder(), live = BrowseQuoteRecorder()
        let browseTask = observe(stream.browseUpdates(), into: browse)
        let liveTask = Task { for await event in stream.liveUpdates(instrumentID: 1, candleInterval: "1s") { await live.append(event) } }
        defer { browseTask.cancel(); liveTask.cancel() }
        try await eventually {
            let count = await browse.count
            return socket.ready && count == 1
        }
        socket.feed(sequence: 1, mark: 100, time: 1_000_010)
        socket.feed(sequence: 2, mark: 101, time: 1_000_020)
        socket.feed(sequence: 3, mark: 100, time: 1_000_030)
        try await eventually { await live.last()?.timestamp == Date(timeIntervalSince1970: 1000.03) }
        try await Task.sleep(for: .milliseconds(220))
        let count = await browse.count
        XCTAssertEqual(count, 1)
    }

    func testCancellingPendingBrowseBatchCannotPublishIntoRestartedGeneration() async throws {
        let socket = BrowseTestSocket(), stream = source(socket)
        let browse = BrowseQuoteRecorder(), live = BrowseQuoteRecorder(), restarted = BrowseQuoteRecorder()
        let browseTask = observe(stream.browseUpdates(), into: browse)
        let liveTask = Task { for await event in stream.liveUpdates(instrumentID: 1, candleInterval: "1s") { await live.append(event) } }
        defer { browseTask.cancel(); liveTask.cancel() }
        try await eventually {
            let count = await browse.count
            return socket.ready && count == 1
        }
        socket.feed(sequence: 1, mark: 140, time: 1_000_010)
        try await eventually { await live.last()?.markPrice == 140 }
        browseTask.cancel()
        // Let onTermination detach before restarting, without waiting for the batch deadline.
        try await Task.sleep(for: .milliseconds(20))
        let restartTask = observe(stream.browseUpdates(), into: restarted)
        defer { restartTask.cancel() }
        try await eventually { await restarted.last()?.markPrice == 140 }
        try await Task.sleep(for: .milliseconds(220))
        let stoppedCount = await browse.count, restartCount = await restarted.count
        XCTAssertEqual(stoppedCount, 1)
        XCTAssertEqual(restartCount, 1) // Cached initial snapshot, no stale timer replay.
    }

    func testPartialQuotesPreserveFieldsAndOlderSocketCannotOverwriteAcceptedMark() async throws {
        let socket = BrowseTestSocket(), stream = source(socket)
        let browse = BrowseQuoteRecorder(), detail = BrowseQuoteRecorder()
        let browseTask = observe(stream.browseUpdates(), into: browse)
        let detailTask = observe(stream.updates(), into: detail)
        let liveTask = Task { for await _ in stream.liveUpdates(instrumentID: 1, candleInterval: "1s") {} }
        defer { browseTask.cancel(); detailTask.cancel(); liveTask.cancel() }
        try await eventually {
            let count = await browse.count
            return socket.ready && count == 1
        }
        socket.feed(sequence: 1, mark: 110, time: 1_000_010, fields: ",\"idx\":\"109\"")
        socket.feed(sequence: 2, mark: 120, time: 1_000_020)
        socket.feed(sequence: 3, mark: 5, time: 999_000)
        try await eventually { await browse.last()?.markPrice == 120 }
        let latest = await detail.last(), batched = await browse.last()
        XCTAssertEqual(latest?.markPrice, 120)
        XCTAssertEqual(latest?.indexPrice, 109)
        XCTAssertEqual(latest?.fundingRate, 0.001)
        XCTAssertEqual(latest?.openInterest, 10)
        XCTAssertEqual(batched?.markPrice, 120)
        XCTAssertEqual(batched?.indexPrice, 109)
        XCTAssertEqual(batched?.timestamp, Date(timeIntervalSince1970: 1000.02))
    }

    func testObserversShareOnePollAndLastCancellationStopsIt() async throws {
        let counter = TickerCounter()
        let stream = PerpetualLiveStream { await counter.fetch() }
        let first = Task { for await _ in stream.updates() { if Task.isCancelled { break } } }
        let second = Task { for await _ in stream.updates() { if Task.isCancelled { break } } }
        try await Task.sleep(nanoseconds: 120_000_000)
        let calls = await counter.count
        XCTAssertEqual(calls, 1)
        first.cancel(); second.cancel()
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let after = await counter.count
        XCTAssertEqual(after, calls)
        let restart = Task { for await _ in stream.updates() { if Task.isCancelled { break } } }
        try await Task.sleep(nanoseconds: 120_000_000)
        let restarted = await counter.count
        XCTAssertEqual(restarted, calls + 1)
        restart.cancel()
    }
}
