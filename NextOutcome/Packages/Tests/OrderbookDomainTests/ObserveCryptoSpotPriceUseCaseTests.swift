//
//  ObserveCryptoSpotPriceUseCaseTests.swift
//  NextOutcome
//
//  Created by Sok Pich on 13/07/2026.
//

import XCTest
@testable import OrderbookDomain
import Foundation

/// No-op / preset fakes for the two ports `ObserveCryptoSpotPriceUseCase` folds together.
private struct FakeCryptoSpotPriceStreaming: CryptoSpotPriceStreaming {
    /// Live points to emit, in order, before finishing.
    let points: [CryptoSpotPricePoint]
    /// Captures the symbol the stream was opened with, so a test can assert mapping.
    let recordSymbol: (@Sendable (String) -> Void)?

    init(points: [CryptoSpotPricePoint], recordSymbol: (@Sendable (String) -> Void)? = nil) {
        self.points = points
        self.recordSymbol = recordSymbol
    }

    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        recordSymbol?(symbol)
        return AsyncStream { continuation in
            for point in points { continuation.yield(point) }
            continuation.finish()
        }
    }
}

/// Minimal `CryptoSpotPriceRepository` returning a preset seed history.
private struct FakeCryptoSpotPriceRepository: CryptoSpotPriceRepository {
    let history: [CryptoSpotPricePoint]

    func spotPriceHistory(symbol: String, eventStart: Date, eventEnd: Date) async throws -> [CryptoSpotPricePoint] {
        history
    }

    func priceWindow(symbol: String, eventStart: Date, eventEnd: Date) async throws -> CryptoPriceWindow {
        CryptoPriceWindow(openPrice: nil, closePrice: nil, timestamp: Date(), completed: false)
    }

    func candles(symbol: String, interval: CandleInterval, before: Date?) async throws -> [Candle] {
        []
    }
}

final class ObserveCryptoSpotPriceUseCaseTests: XCTestCase {
    private func date(_ offset: TimeInterval) -> Date { Date(timeIntervalSince1970: offset) }

    func testPendingRoundPublishesCurrentOracleQuoteWithoutPuttingItInRoundHistory() async {
        let beforeOpen = CryptoSpotPricePoint(date: date(98), price: 63_100)
        let latest = CryptoSpotPricePoint(date: date(99), price: 63_110)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: []),
            stream: FakeCryptoSpotPriceStreaming(points: [beforeOpen, latest])
        )
        var snapshots: [CryptoSpotPriceSnapshot] = []
        for await snapshot in useCase.snapshots(symbol: "BTC", eventStart: date(100), eventEnd: date(400)) {
            snapshots.append(snapshot)
        }
        XCTAssertEqual(snapshots.last?.latest, latest)
        XCTAssertTrue(snapshots.allSatisfy { $0.points.isEmpty })
    }

    func testCurrentQuoteContinuesAcrossRoundOpenAndIgnoresNextRound() async {
        let pending = CryptoSpotPricePoint(date: date(99), price: 63_100)
        let open = CryptoSpotPricePoint(date: date(100), price: 63_110)
        let current = CryptoSpotPricePoint(date: date(101), price: 63_120)
        let nextRound = CryptoSpotPricePoint(date: date(401), price: 64_000)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: []),
            stream: FakeCryptoSpotPriceStreaming(points: [pending, open, current, nextRound])
        )
        var final: CryptoSpotPriceSnapshot?
        for await snapshot in useCase.snapshots(symbol: "BTC", eventStart: date(100), eventEnd: date(400)) {
            final = snapshot
        }
        XCTAssertEqual(final?.latest, current)
        XCTAssertEqual(final?.points, [open, current])
    }

    func testPendingRoundReplayProvidesAQuoteBeforeRestHistoryCanContainSamples() async {
        let quote = CryptoSpotPricePoint(date: date(99), price: 63_100)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: []),
            stream: ReplayingSpotStream(updates: [.history([quote])])
        )
        var final: CryptoSpotPriceSnapshot?
        for await snapshot in useCase.snapshots(symbol: "BTC", eventStart: date(100), eventEnd: date(400)) {
            final = snapshot
        }
        XCTAssertEqual(final?.latest, quote)
        XCTAssertEqual(final?.points, [])
    }

    func testCurrentQuoteAndRoundHistoryKeepTheLastDuplicateInTheSeed() async {
        let first = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let replacement = CryptoSpotPricePoint(date: date(100), price: 63_110)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: [first, replacement]),
            stream: FakeCryptoSpotPriceStreaming(points: [])
        )
        var final: CryptoSpotPriceSnapshot?
        for await snapshot in useCase.snapshots(symbol: "BTC", eventStart: date(100), eventEnd: date(400)) {
            final = snapshot
        }
        XCTAssertEqual(final?.latest, replacement)
        XCTAssertEqual(final?.points, [replacement])
    }

    func testStalledSocketRecoversHistoryForTheSameSymbolAndRound() async {
        let opened = expectation(description: "Live subscription opened")
        let terminated = expectation(description: "Live subscription cancelled")
        let recovered = expectation(description: "New price received through recovery")
        let seed = CryptoSpotPricePoint(date: date(0), price: 63_000)
        let latest = CryptoSpotPricePoint(date: date(101), price: 63_020)
        let repository = RecoveringSpotRepository(seed: [seed], recovered: [seed, latest])
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: repository,
            stream: SuspendedSpotStream(opened: opened, terminated: terminated),
            recoveryInterval: .milliseconds(20), staleAfter: .zero
        )
        let consumer = Task {
            var receivedRecovery = false
            for await series in useCase.execute(symbol: "ETH", eventStart: date(0), eventEnd: date(300)) {
                if !receivedRecovery && series.last == latest {
                    receivedRecovery = true
                    recovered.fulfill()
                }
            }
        }
        await fulfillment(of: [opened, recovered], timeout: 2)
        consumer.cancel()
        await consumer.value
        await fulfillment(of: [terminated], timeout: 2)
        let requests = await repository.requests
        XCTAssertGreaterThanOrEqual(requests.count, 2)
        XCTAssertTrue(requests.allSatisfy { $0.symbol == "ETH" && $0.start == date(0) && $0.end == date(300) })
    }

    /// Both sources may win the initial race. Their final merge must keep the newest
    /// live price and sorted REST history.
    func test_mergesRestHistoryAndLivePointsRegardlessOfArrivalOrder() async {
        let history = [
            CryptoSpotPricePoint(date: date(0), price: 63_000),
            CryptoSpotPricePoint(date: date(60), price: 63_010),
        ]
        let live = [
            CryptoSpotPricePoint(date: date(120), price: 63_025),
            CryptoSpotPricePoint(date: date(180), price: 63_040),
        ]
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: history),
            stream: FakeCryptoSpotPriceStreaming(points: live)
        )

        var emissions: [[CryptoSpotPricePoint]] = []
        for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
            emissions.append(series)
        }

        XCTAssertEqual(emissions.last, history + live)
        XCTAssertTrue(emissions.allSatisfy { $0 == $0.sorted { $0.date < $1.date } })
        XCTAssertEqual(emissions.last?.last?.price, 63_040, "currentPrice source must be the newest live point")
    }

    /// The live stream must be opened with the event's own asset symbol (BTC, ETH, SOL, …),
    /// never a hardcoded one — the same regression guard the polling path already has.
    func test_opensStreamWithProvidedSymbol() async {
        final class Box: @unchecked Sendable { var symbols: [String] = [] }
        let box = Box()
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: []),
            stream: FakeCryptoSpotPriceStreaming(points: []) { box.symbols.append($0) }
        )

        for await _ in useCase.execute(symbol: "ETH", eventStart: date(0), eventEnd: date(300)) {}

        XCTAssertEqual(box.symbols, ["ETH"])
    }

    func test_seedSortsAndKeepsLatestDuplicateWithoutInventingPrices() async {
        let history = [
            CryptoSpotPricePoint(date: date(60), price: 63_010),
            CryptoSpotPricePoint(date: date(0), price: 63_000),
            CryptoSpotPricePoint(date: date(60), price: 63_015),
        ]
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: history),
            stream: FakeCryptoSpotPriceStreaming(points: [])
        )
        var emissions: [[CryptoSpotPricePoint]] = []
        for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
            emissions.append(series)
        }
        XCTAssertEqual(emissions, [[history[1], history[2]]])
    }

    func test_outOfOrderTicksCannotMoveCurrentPriceBackwardAndDuplicatesReplace() async {
        let first = CryptoSpotPricePoint(date: date(100), price: 63_000)
        let replacement = CryptoSpotPricePoint(date: date(100), price: 63_010)
        let late = CryptoSpotPricePoint(date: date(99), price: 50_000)
        let next = CryptoSpotPricePoint(date: date(101), price: 63_020)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: [first]),
            stream: FakeCryptoSpotPriceStreaming(points: [replacement, late, next])
        )
        var emissions: [[CryptoSpotPricePoint]] = []
        for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
            emissions.append(series)
        }
        XCTAssertEqual(emissions.last, [replacement, next])
        XCTAssertFalse(emissions.contains { $0.last == late })
        XCTAssertEqual(emissions.last?.last?.price, 63_020)
    }

    func test_liveSeriesKeepsTheOpenAndExcludesNextRound() async {
        let history = [
            CryptoSpotPricePoint(date: date(0), price: 63_000),
            CryptoSpotPricePoint(date: date(1), price: 63_001),
            CryptoSpotPricePoint(date: date(300), price: 63_010),
        ]
        let next = CryptoSpotPricePoint(date: date(301), price: 63_020)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: history),
            stream: FakeCryptoSpotPriceStreaming(points: [next])
        )
        var final: [CryptoSpotPricePoint] = []
        for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
            final = series
        }
        XCTAssertEqual(final, history)
    }

    func test_replayBackfillsBeforeEntryAndKeepsLatestLivePrice() async {
        let priorRound = CryptoSpotPricePoint(date: date(-1), price: 62_999)
        let opened = CryptoSpotPricePoint(date: date(0), price: 63_000)
        let beforeEntry = CryptoSpotPricePoint(date: date(135), price: 63_013)
        let entry = CryptoSpotPricePoint(date: date(180), price: 63_018)
        let live = CryptoSpotPricePoint(date: date(181), price: 63_019)
        let next = CryptoSpotPricePoint(date: date(182), price: 63_020)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: [priorRound, opened, entry]),
            stream: ReplayingSpotStream(updates: [.tick(live), .history([priorRound, beforeEntry, live]), .tick(next)])
        )

        var emissions: [[CryptoSpotPricePoint]] = []
        for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
            emissions.append(series)
        }
        XCTAssertEqual(emissions.last, [opened, beforeEntry, entry, live, next])
    }

    func test_liveTickArrivesWhileRestIsSuspendedAndLateHistoryPreservesLivePrice() async {
        let history = AsyncStream<[CryptoSpotPricePoint]>.makeStream()
        let live = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let open = CryptoSpotPricePoint(date: date(0), price: 63_000)
        let stale = CryptoSpotPricePoint(date: date(100), price: 62_000)
        let receivedLive = expectation(description: "live price before REST finishes")
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: DelayedSpotRepository(history: history.stream),
            stream: FakeCryptoSpotPriceStreaming(points: [live])
        )
        let consumer = Task {
            var emissions: [[CryptoSpotPricePoint]] = []
            for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
                emissions.append(series)
                if emissions.count == 1 {
                    XCTAssertEqual(series, [live])
                    receivedLive.fulfill()
                }
            }
            return emissions
        }
        await fulfillment(of: [receivedLive], timeout: 2)
        history.continuation.yield([open, stale])
        history.continuation.finish()
        let emissions = await consumer.value
        XCTAssertEqual(emissions.last, [open, live])
    }

    func test_futureTickDoesNotPreventFollowingInRoundTick() async {
        let future = CryptoSpotPricePoint(date: date(301), price: 64_000)
        let current = CryptoSpotPricePoint(date: date(299), price: 63_100)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: []),
            stream: FakeCryptoSpotPriceStreaming(points: [future, current])
        )
        var final: [CryptoSpotPricePoint] = []
        for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
            final = series
        }
        XCTAssertEqual(final, [current])
    }

    func testFutureInRoundQuoteCannotPinTheFollowingCurrentStream() async {
        let clock = ReferenceSpotClock(date(100))
        let prior = CryptoSpotPricePoint(date: date(99), price: 63_099)
        let future = CryptoSpotPricePoint(date: date(130), price: 63_130)
        let checkpoint = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let current = CryptoSpotPricePoint(date: date(101), price: 63_101)
        let correction = CryptoSpotPricePoint(date: date(101), price: 63_102)
        let updates = AsyncStream<CryptoSpotPriceUpdate>.makeStream()
        let receivedCheckpoint = expectation(description: "Current quote survives the future tail")
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: [prior, future]),
            stream: ControlledSpotUpdateStream(updates: updates.stream),
            recoveryInterval: .zero, referenceTime: { clock.now() }
        )
        let consumer = Task {
            var emissions: [CryptoSpotPriceSnapshot] = []
            var reportedCheckpoint = false
            for await snapshot in useCase.snapshots(symbol: "SOL", eventStart: date(0), eventEnd: date(200)) {
                emissions.append(snapshot)
                if !reportedCheckpoint, snapshot.latest == checkpoint, snapshot.points.contains(prior) {
                    reportedCheckpoint = true
                    receivedCheckpoint.fulfill()
                }
            }
            return emissions
        }
        updates.continuation.yield(.tick(future))
        updates.continuation.yield(.history([prior, future]))
        updates.continuation.yield(.tick(checkpoint))
        await fulfillment(of: [receivedCheckpoint], timeout: 2)
        clock.set(date(101))
        updates.continuation.yield(.tick(current))
        updates.continuation.yield(.tick(correction))
        updates.continuation.finish()
        let emissions = await consumer.value

        XCTAssertTrue(emissions.allSatisfy { $0.latest != future && !$0.points.contains(future) })
        XCTAssertEqual(emissions.last?.latest, correction)
        XCTAssertEqual(emissions.last?.points, [prior, checkpoint, correction])
    }

    func testClockCorrectionRemovesAnAcceptedFutureTailAndResumesTheSameStream() async {
        let clock = ReferenceSpotClock(date(130))
        let prior = CryptoSpotPricePoint(date: date(99), price: 63_099)
        let future = CryptoSpotPricePoint(date: date(130), price: 63_130)
        let checkpoint = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let current = CryptoSpotPricePoint(date: date(101), price: 63_101)
        let updates = AsyncStream<CryptoSpotPriceUpdate>.makeStream()
        let receivedFuture = expectation(description: "Quote accepted before the clock correction")
        let receivedCheckpoint = expectation(description: "Quote accepted after the clock correction")
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: [prior]),
            stream: ControlledSpotUpdateStream(updates: updates.stream),
            recoveryInterval: .zero, referenceTime: { clock.now() }
        )
        let consumer = Task {
            var emissions: [CryptoSpotPriceSnapshot] = []
            var reportedFuture = false
            var reportedCheckpoint = false
            for await snapshot in useCase.snapshots(symbol: "SOL", eventStart: date(0), eventEnd: date(200)) {
                emissions.append(snapshot)
                if !reportedFuture, snapshot.latest == future, snapshot.points.contains(prior) {
                    reportedFuture = true
                    receivedFuture.fulfill()
                }
                if !reportedCheckpoint, snapshot.latest == checkpoint {
                    reportedCheckpoint = true
                    receivedCheckpoint.fulfill()
                }
            }
            return emissions
        }
        updates.continuation.yield(.tick(future))
        await fulfillment(of: [receivedFuture], timeout: 2)
        clock.set(date(100))
        updates.continuation.yield(.tick(future))
        updates.continuation.yield(.tick(checkpoint))
        await fulfillment(of: [receivedCheckpoint], timeout: 2)
        clock.set(date(101))
        updates.continuation.yield(.tick(current))
        updates.continuation.finish()
        let emissions = await consumer.value

        XCTAssertEqual(emissions.first { $0.latest == checkpoint }?.points, [prior, checkpoint])
        XCTAssertEqual(emissions.last?.latest, current)
        XCTAssertEqual(emissions.last?.points, [prior, checkpoint, current])
    }

    func testFutureQuoteDoesNotKeepTheRecoveryTimerFresh() async {
        let reference = date(100)
        let future = CryptoSpotPricePoint(date: date(130), price: 63_130)
        let current = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let updates = AsyncStream<CryptoSpotPriceUpdate>.makeStream()
        updates.continuation.yield(.tick(future))
        let receivedRecovery = expectation(description: "Invalid future quote permits REST recovery")
        let repository = RecoveringSpotRepository(seed: [], recovered: [current])
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: repository, stream: ControlledSpotUpdateStream(updates: updates.stream),
            recoveryInterval: .milliseconds(20), staleAfter: .seconds(60), referenceTime: { reference }
        )
        let consumer = Task {
            var reportedRecovery = false
            for await snapshot in useCase.snapshots(symbol: "SOL", eventStart: date(0), eventEnd: date(200)) {
                XCTAssertNotEqual(snapshot.latest, future)
                if !reportedRecovery, snapshot.latest == current {
                    reportedRecovery = true
                    receivedRecovery.fulfill()
                }
            }
        }
        await fulfillment(of: [receivedRecovery], timeout: 2)
        consumer.cancel()
        updates.continuation.finish()
        await consumer.value
        let requests = await repository.requests
        XCTAssertGreaterThanOrEqual(requests.count, 2)
    }

    func testReferenceClockPreservesPendingQuotesAndClosedWindowHistory() async {
        let pendingReference = date(99)
        let pending = CryptoSpotPricePoint(date: date(99), price: 63_099)
        let open = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let close = CryptoSpotPricePoint(date: date(200), price: 63_200)
        let nextRound = CryptoSpotPricePoint(date: date(201), price: 63_201)
        let pendingUseCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: [pending, open]),
            stream: ReplayingSpotStream(updates: [.history([open]), .tick(open)]),
            recoveryInterval: .zero, referenceTime: { pendingReference }
        )
        var pendingSnapshot: CryptoSpotPriceSnapshot?
        for await snapshot in pendingUseCase.snapshots(symbol: "SOL", eventStart: date(100), eventEnd: date(200)) {
            pendingSnapshot = snapshot
        }
        XCTAssertEqual(pendingSnapshot?.latest, pending)
        XCTAssertEqual(pendingSnapshot?.points, [])

        let historicalReference = date(300)
        let historicalUseCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: [pending, open, close, nextRound]),
            stream: FakeCryptoSpotPriceStreaming(points: [nextRound]),
            recoveryInterval: .zero, referenceTime: { historicalReference }
        )
        var historicalSnapshot: CryptoSpotPriceSnapshot?
        for await snapshot in historicalUseCase.snapshots(symbol: "SOL", eventStart: date(100), eventEnd: date(200)) {
            historicalSnapshot = snapshot
        }
        XCTAssertEqual(historicalSnapshot?.latest, close)
        XCTAssertEqual(historicalSnapshot?.points, [open, close])
    }

    func testActiveObservationFinishesWithLiveStreamWhileRestIsSuspended() async {
        let liveCompleted = expectation(description: "Live source completed")
        let restTerminated = expectation(description: "Pending REST history cancelled")
        let receivedTick = expectation(description: "Live tick received")
        let observationCompleted = expectation(description: "Observation completed for resubscription")
        let history = AsyncStream<[CryptoSpotPricePoint]> { continuation in
            continuation.onTermination = { _ in restTerminated.fulfill() }
        }
        let live = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: DelayedSpotRepository(history: history),
            stream: CompletingSpotStream(point: live, completed: liveCompleted)
        )
        let consumer = Task {
            for await snapshot in useCase.snapshots(
                symbol: "BTC", eventStart: date(0), eventEnd: date(300),
                finishesWhenLiveStreamEnds: true
            ) {
                if snapshot.latest == live { receivedTick.fulfill() }
            }
            observationCompleted.fulfill()
        }

        await fulfillment(of: [liveCompleted, receivedTick, observationCompleted, restTerminated], timeout: 2)
        consumer.cancel()
        await consumer.value
    }

    func test_cancellingAfterLiveCompletesStillCancelsSuspendedRest() async {
        let liveCompleted = expectation(description: "live stream completed")
        let restTerminated = expectation(description: "REST history cancelled")
        let receivedTick = expectation(description: "live tick received")
        let history = AsyncStream<[CryptoSpotPricePoint]> { continuation in
            continuation.onTermination = { _ in restTerminated.fulfill() }
        }
        let live = CryptoSpotPricePoint(date: date(100), price: 63_100)
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: DelayedSpotRepository(history: history),
            stream: CompletingSpotStream(point: live, completed: liveCompleted)
        )
        let consumer = Task {
            for await series in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {
                if series == [live] { receivedTick.fulfill() }
            }
        }
        await fulfillment(of: [liveCompleted, receivedTick], timeout: 2)
        consumer.cancel()
        await consumer.value
        await fulfillment(of: [restTerminated], timeout: 2)
    }

    func test_cancellingConsumerCancelsSuspendedRestAndLiveSubscription() async {
        let opened = expectation(description: "live subscription opened")
        let liveTerminated = expectation(description: "live subscription terminated")
        let restTerminated = expectation(description: "REST history cancelled")
        let history = AsyncStream<[CryptoSpotPricePoint]> { continuation in
            continuation.onTermination = { _ in restTerminated.fulfill() }
        }
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: DelayedSpotRepository(history: history),
            stream: SuspendedSpotStream(opened: opened, terminated: liveTerminated)
        )
        let consumer = Task {
            for await _ in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {}
        }
        await fulfillment(of: [opened], timeout: 2)
        consumer.cancel()
        await consumer.value
        await fulfillment(of: [liveTerminated, restTerminated], timeout: 2)
    }

    func test_cancellingConsumerTearsDownLiveSubscription() async {
        let opened = expectation(description: "live subscription opened")
        let terminated = expectation(description: "live subscription terminated")
        let useCase = ObserveCryptoSpotPriceUseCase(
            repository: FakeCryptoSpotPriceRepository(history: []),
            stream: SuspendedSpotStream(opened: opened, terminated: terminated)
        )
        let consumer = Task {
            for await _ in useCase.execute(symbol: "BTC", eventStart: date(0), eventEnd: date(300)) {}
        }
        await fulfillment(of: [opened], timeout: 2)
        consumer.cancel()
        await consumer.value
        await fulfillment(of: [terminated], timeout: 2)
    }
}

private final class ReferenceSpotClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) { self.value = value }
    func now() -> Date { lock.withLock { value } }
    func set(_ value: Date) { lock.withLock { self.value = value } }
}

private struct ControlledSpotUpdateStream: CryptoSpotPriceStreaming {
    let updates: AsyncStream<CryptoSpotPriceUpdate>

    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> { AsyncStream { $0.finish() } }
    func priceUpdates(symbol: String) -> AsyncStream<CryptoSpotPriceUpdate> { updates }
}

private actor RecoveringSpotRepository: CryptoSpotPriceRepository {
    struct Request: Sendable { let symbol: String; let start: Date; let end: Date }
    let seed: [CryptoSpotPricePoint]
    let recovered: [CryptoSpotPricePoint]
    private(set) var requests: [Request] = []

    init(seed: [CryptoSpotPricePoint], recovered: [CryptoSpotPricePoint]) {
        self.seed = seed
        self.recovered = recovered
    }
    func spotPriceHistory(symbol: String, eventStart: Date, eventEnd: Date) async throws -> [CryptoSpotPricePoint] {
        requests.append(.init(symbol: symbol, start: eventStart, end: eventEnd))
        return requests.count == 1 ? seed : recovered
    }
    func priceWindow(symbol: String, eventStart: Date, eventEnd: Date) async throws -> CryptoPriceWindow {
        .init(openPrice: nil, closePrice: nil, timestamp: Date(), completed: false)
    }
    func candles(symbol: String, interval: CandleInterval, before: Date?) async throws -> [Candle] { [] }
}

private struct ReplayingSpotStream: CryptoSpotPriceStreaming {
    let updates: [CryptoSpotPriceUpdate]

    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> { AsyncStream { $0.finish() } }

    func priceUpdates(symbol: String) -> AsyncStream<CryptoSpotPriceUpdate> {
        AsyncStream { continuation in
            for update in updates { continuation.yield(update) }
            continuation.finish()
        }
    }
}

private struct SuspendedSpotStream: CryptoSpotPriceStreaming, @unchecked Sendable {
    let opened: XCTestExpectation
    let terminated: XCTestExpectation
    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        AsyncStream { continuation in
            continuation.onTermination = { _ in terminated.fulfill() }
            opened.fulfill()
        }
    }
}

private struct DelayedSpotRepository: CryptoSpotPriceRepository {
    let history: AsyncStream<[CryptoSpotPricePoint]>

    func spotPriceHistory(symbol: String, eventStart: Date, eventEnd: Date) async throws -> [CryptoSpotPricePoint] {
        var iterator = history.makeAsyncIterator()
        return await iterator.next() ?? []
    }

    func priceWindow(symbol: String, eventStart: Date, eventEnd: Date) async throws -> CryptoPriceWindow {
        CryptoPriceWindow(openPrice: nil, closePrice: nil, timestamp: Date(), completed: false)
    }

    func candles(symbol: String, interval: CandleInterval, before: Date?) async throws -> [Candle] { [] }
}

private struct CompletingSpotStream: CryptoSpotPriceStreaming, @unchecked Sendable {
    let point: CryptoSpotPricePoint
    let completed: XCTestExpectation

    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        AsyncStream { continuation in
            continuation.yield(point)
            continuation.finish()
            completed.fulfill()
        }
    }
}
