import XCTest
@testable import DesignSystem

final class RealtimeTradeFlurryTests: XCTestCase {
    private func event(_ id: String, time: Double = 1000, amount: Double = 10) -> RealtimeTradeFlurryEvent {
        .init(id: id, timestamp: time, amountUSD: amount, isBuy: true)
    }
    func testFirstSnapshotOnlySeedsAndNewTradeAppears() {
        var timeline = RealtimeTradeFlurryTimeline()
        timeline.ingest([event("history")], contextID: "market", at: 0, referenceTime: 1000, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
        timeline.ingest([event("history"), event("new", time: 1001)], contextID: "market", at: 1, referenceTime: 1001, isActive: true)
        XCTAssertEqual(timeline.layers(at: 1.2).map(\.id), ["new"])
        XCTAssertEqual(timeline.layers(at: 1.2).first?.event.amountUSD, 10)
    }
    func testRecentSnapshotCanShowFreshTradesInPillMode() {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([event("fresh", time: 1000, amount: 9), event("stale", time: 980, amount: 12)],
                        contextID: "market", at: 0, referenceTime: 1000, isActive: true)

        let layers = timeline.layers(at: 0.2)
        XCTAssertEqual(layers.map(\.id), ["fresh"])
        XCTAssertEqual(layers.first?.event.amountUSD, 9)
    }
    func testFreshSnapshotIsNotConsumedBeforeOverlayBecomesActive() {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([event("fresh", time: 1000, amount: 9)], contextID: "market", at: 0,
                        referenceTime: 1000, isActive: false)
        XCTAssertFalse(timeline.hasEntries)

        timeline.ingest([event("fresh", time: 1000, amount: 9)], contextID: "market", at: 0.2,
                        referenceTime: 1000.2, isActive: true)

        XCTAssertEqual(timeline.layers(at: 0.4).map(\.id), ["fresh"])
    }
    func testEmptyActiveSnapshotDoesNotConsumeFirstFillWhileInactive() {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([], contextID: "market", at: 0, referenceTime: 1000, isActive: true)
        timeline.ingest([event("fresh", time: 1000.1, amount: 9)], contextID: "market", at: 0.1,
                        referenceTime: 1000.1, isActive: false)
        XCTAssertFalse(timeline.hasEntries)

        timeline.ingest([event("fresh", time: 1000.1, amount: 9)], contextID: "market", at: 0.2,
                        referenceTime: 1000.2, isActive: true)

        XCTAssertEqual(timeline.layers(at: 0.4).map(\.id), ["fresh"])
        XCTAssertEqual(timeline.layers(at: 0.4).first?.event.amountUSD, 9)
    }
    func testInvalidActiveSnapshotDoesNotConsumeFirstFillWhileInactive() {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([event("invalid", amount: 0)], contextID: "market", at: 0,
                        referenceTime: 1000, isActive: true)
        timeline.ingest([event("fresh", amount: 9)], contextID: "market", at: 0.1,
                        referenceTime: 1000.1, isActive: false)
        timeline.ingest([event("fresh", amount: 9)], contextID: "market", at: 0.2,
                        referenceTime: 1000.2, isActive: true)

        XCTAssertEqual(timeline.layers(at: 0.4).map(\.id), ["fresh"])
    }
    func testDeferredFirstSnapshotStillRejectsStaleTrades() {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([], contextID: "market", at: 0, referenceTime: 1000, isActive: true)
        timeline.ingest([event("fresh")], contextID: "market", at: 0.1,
                        referenceTime: 1000.1, isActive: false)
        timeline.ingest([event("fresh")], contextID: "market", at: 16,
                        referenceTime: 1016, isActive: true)

        XCTAssertFalse(timeline.hasEntries)
    }
    func testRecentSnapshotDoesNotReplayPausedTradesAfterFirstDisplay() {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([event("first")], contextID: "market", at: 0,
                        referenceTime: 1000, isActive: true)
        XCTAssertEqual(timeline.layers(at: 0.2).map(\.id), ["first"])
        timeline.ingest([event("paused", time: 1001)], contextID: "market", at: 1,
                        referenceTime: 1001, isActive: false)
        timeline.ingest([event("first"), event("paused", time: 1001)], contextID: "market", at: 2,
                        referenceTime: 1002, isActive: true)

        XCTAssertFalse(timeline.hasEntries)
    }
    func testReorderingDoesNotReplayOldTrades() {
        var timeline = RealtimeTradeFlurryTimeline()
        timeline.ingest([event("a"), event("b")], contextID: "m", at: 0, referenceTime: 1000, isActive: true)
        timeline.ingest([event("b"), event("a")], contextID: "m", at: 1, referenceTime: 1001, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
    }
    func testPausedUpdatesAreSeenButNeverReplayed() {
        var timeline = RealtimeTradeFlurryTimeline()
        timeline.ingest([event("old")], contextID: "m", at: 0, referenceTime: 1000, isActive: true)
        timeline.ingest([event("paused", time: 1001)], contextID: "m", at: 1, referenceTime: 1001, isActive: false)
        timeline.ingest([event("paused", time: 1001)], contextID: "m", at: 100, referenceTime: 1002, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
    }
    func testNoInvalidOrExpiredAmountsAndNoContextReplay() {
        var timeline = RealtimeTradeFlurryTimeline()
        timeline.ingest([event("seed")], contextID: "m", at: 0, referenceTime: 1000, isActive: true)
        timeline.ingest([event("nan", amount: .nan), event("zero", amount: 0), event("stale", time: 900)],
                        contextID: "m", at: 1, referenceTime: 1001, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
        timeline.ingest([event("other", time: 1002)], contextID: "other-market", at: 2, referenceTime: 1002, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
    }
    func testVisibleBudgetAndLifecycleAreBounded() {
        var timeline = RealtimeTradeFlurryTimeline(maximumVisible: 2)
        timeline.ingest([event("seed")], contextID: "m", at: 0, referenceTime: 1000, isActive: true)
        timeline.ingest([event("1", time: 1001), event("2", time: 1002), event("3", time: 1003)],
                        contextID: "m", at: 1, referenceTime: 1003, isActive: true)
        XCTAssertEqual(timeline.layers(at: 1.2).count, 2)
        timeline.prune(at: 4)
        XCTAssertFalse(timeline.hasEntries)
    }
    func testReducedMotionPillKeepsAmountVisibleWithoutMovement() throws {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([event("fill", amount: 9)], contextID: "market", at: 0,
                        referenceTime: 1000, isActive: true)

        let initial = try XCTUnwrap(timeline.layers(at: 0, reduceMotion: true).first)
        XCTAssertEqual(initial.event.amountUSD, 9)
        XCTAssertEqual(initial.opacity, 1)
        XCTAssertEqual(initial.scale, 1)
        XCTAssertEqual(initial.y, 0)
        XCTAssertEqual(timeline.layers(at: 2.3, reduceMotion: true), [initial])
        XCTAssertEqual(timeline.layers(at: 0.2).map(\.id), ["fill"])

        timeline.ingest([event("fill", amount: 9)], contextID: "market", at: 1,
                        referenceTime: 1001, isActive: true)
        XCTAssertEqual(timeline.layers(at: 1, reduceMotion: true), [initial])
        timeline.prune(at: 2.5)
        XCTAssertFalse(timeline.hasEntries)
    }
    func testReducedMotionStackUsesVisibleRowsImmediately() {
        var timeline = RealtimeTradeFlurryTimeline(style: .stacked)
        timeline.ingest((0..<6).map { event(String($0), time: 1000 + Double($0) * 0.01) },
                        contextID: "perp", at: 0, referenceTime: 1001, isActive: true)

        let layers = timeline.layers(at: 0, reduceMotion: true)
        XCTAssertEqual(layers.map(\.id), ["1", "2", "3", "4", "5"])
        XCTAssertEqual(layers.map(\.y), [0, 26, 52, 78, 104])
        XCTAssertTrue(layers.allSatisfy { $0.opacity == 1 && $0.scale == 1 })
        XCTAssertEqual(timeline.layers(at: 4.4, reduceMotion: true), layers)
        timeline.prune(at: 4.6)
        XCTAssertFalse(timeline.hasEntries)
    }
    func testStaticEntriesScheduleEachExpiryWithoutAnimationTicks() {
        var timeline = RealtimeTradeFlurryTimeline(showsRecentSnapshot: true)
        timeline.ingest([event("first")], contextID: "market", at: 0,
                        referenceTime: 1000, isActive: true)
        timeline.ingest([event("second", time: 1001)], contextID: "market", at: 1,
                        referenceTime: 1001, isActive: true)
        XCTAssertEqual(timeline.remaining(at: 1), 1.4, accuracy: 0.000001)
        let revision = timeline.revision

        timeline.prune(at: 2.42)

        XCTAssertGreaterThan(timeline.revision, revision)
        XCTAssertEqual(timeline.layers(at: 2.42, reduceMotion: true).map(\.id), ["second"])
        XCTAssertEqual(timeline.remaining(at: 2.42), 0.98, accuracy: 0.000001)
        timeline.prune(at: 3.42)
        XCTAssertFalse(timeline.hasEntries)
    }
    func testPerpetualStackShowsActualFirstTradeAndShiftsFiveRowsUpInOrder() {
        var timeline = RealtimeTradeFlurryTimeline(style: .stacked)
        timeline.ingest([event("0")], contextID: "perp", at: 0, referenceTime: 1000, isActive: true)
        XCTAssertEqual(timeline.layers(at: 0.3).map(\.id), ["0"])
        let firstY = timeline.layers(at: 0.3)[0].y
        for index in 1...5 {
            timeline.ingest([event(String(index), time: 1000 + Double(index) * 0.1)], contextID: "perp",
                            at: Double(index) * 0.1, referenceTime: 1000 + Double(index) * 0.1, isActive: true)
        }
        let layers = timeline.layers(at: 0.8)
        XCTAssertEqual(layers.map(\.id), ["1", "2", "3", "4", "5"])
        XCTAssertLessThan(layers[0].y, firstY)
        XCTAssertTrue(layers.allSatisfy { $0.scale == 1 })
        XCTAssertTrue(zip(layers, layers.dropFirst()).allSatisfy { $0.0.y < $0.1.y })
        timeline.prune(at: 6)
        XCTAssertFalse(timeline.hasEntries)
    }

    func testStackedInitialSnapshotDisplaysOldestAboveNewest() {
        var timeline = RealtimeTradeFlurryTimeline(style: .stacked)
        timeline.ingest([
            event("newest", time: 1003, amount: 58),
            event("older-2", time: 1002, amount: 5),
            event("older-1", time: 1001, amount: 5),
            event("oldest", time: 1000, amount: 3)
        ], contextID: "spot", at: 0, referenceTime: 1003, isActive: true)

        let layers = timeline.layers(at: 0.3)
        XCTAssertEqual(layers.map(\.id), ["oldest", "older-1", "older-2", "newest"])
        XCTAssertTrue(zip(layers, layers.dropFirst()).allSatisfy { $0.y < $1.y })
        XCTAssertEqual(layers.last?.event.amountUSD, 58)
    }

    func testStackInterruptRetainsCurrentYAndDepartingTopRowFadesBeforeRemoval() throws {
        var timeline = RealtimeTradeFlurryTimeline(style: .stacked)
        let firstFive = (0..<5).map { event(String($0), time: 1000 + Double($0) * 0.01) }
        timeline.ingest(firstFive, contextID: "perp", at: 0, referenceTime: 1001, isActive: true)
        let settled = timeline.layers(at: 0.3)
        XCTAssertEqual(settled.map(\.id), ["0", "1", "2", "3", "4"])
        timeline.ingest([event("5", time: 1001)], contextID: "perp", at: 0.3, referenceTime: 1001, isActive: true)
        let entering = timeline.layers(at: 0.34)
        let departing = try XCTUnwrap(entering.first { $0.id == "0" })
        XCTAssertLessThan(departing.y, 0)
        XCTAssertGreaterThan(departing.opacity, 0)
        XCTAssertLessThan(departing.opacity, 1)
        timeline.ingest([event("6", time: 1001.1)], contextID: "perp", at: 0.34, referenceTime: 1001.1, isActive: true)
        let interrupted = timeline.layers(at: 0.34)
        for before in entering {
            let after = try XCTUnwrap(interrupted.first { $0.id == before.id })
            XCTAssertEqual(after.y, before.y, accuracy: 0.000001)
            XCTAssertEqual(after.opacity, before.opacity, accuracy: 0.000001)
        }
        let afterExit = timeline.layers(at: 0.8)
        XCTAssertEqual(afterExit.map(\.id), ["2", "3", "4", "5", "6"])
        XCTAssertTrue(zip(afterExit, afterExit.dropFirst()).allSatisfy { abs($0.1.y - $0.0.y - 26) < 0.000001 })
    }

    private func textBatch(_ count: Int) -> [RealtimeTradeFlurryEvent] {
        (0..<count).map { event("fill-\($0)", time: 1000 + Double($0) * 0.001, amount: 5) }
    }

    func testTextTenEqualAmountsKeepNewestSevenAndNeverReplayTrimmedIDs() {
        let trades = textBatch(10)
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        timeline.ingest(trades.reversed(), contextID: "spot", at: 0, referenceTime: 1001, isActive: true)
        var starts: [String] = []
        var time = 0.0
        while timeline.hasEntries && time < 10 {
            timeline.prune(at: time)
            if let latest = timeline.layers(at: time, reduceMotion: true).last, starts.last != latest.id {
                XCTAssertEqual(latest.event.amountUSD, 5)
                starts.append(latest.id)
            }
            timeline.ingest(trades, contextID: "spot", at: time, referenceTime: 1001 + time, isActive: true)
            guard timeline.hasEntries else { break }
            let remaining = timeline.remaining(at: time)
            XCTAssertGreaterThan(remaining, 0)
            time += max(remaining, 0.001) + 0.000001
        }
        XCTAssertEqual(starts, trades.suffix(7).map(\.id))
        XCTAssertFalse(timeline.hasEntries)
    }

    func testTextFirstSnapshotAndPausedQueueFollowMarketIdentity() {
        let trades = textBatch(10)
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        timeline.ingest([], contextID: "a", at: 0, referenceTime: 1000, isActive: true)
        timeline.ingest(trades, contextID: "a", at: 0, referenceTime: 1000, isActive: false)
        XCTAssertFalse(timeline.hasEntries)
        let invalid = [event("expired", time: 980), event("future", time: 1010), event("invalid", amount: 0)]
        timeline.ingest(invalid + trades, contextID: "a", at: 0.1, referenceTime: 1000, isActive: true)
        XCTAssertEqual(timeline.layers(at: 0.1, reduceMotion: true).map(\.id), ["fill-3"])
        timeline.ingest(trades, contextID: "a", at: 0.2, referenceTime: 1001, isActive: false)
        XCTAssertFalse(timeline.hasEntries)
        timeline.ingest(trades, contextID: "a", at: 0.3, referenceTime: 1001, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
        timeline.ingest(trades, contextID: "b", at: 0.4, referenceTime: 1001, isActive: true)
        timeline.ingest([event("new-window")], contextID: "c", at: 0.5, referenceTime: 1001, isActive: true)
        timeline.prune(at: 1)
        XCTAssertEqual(timeline.layers(at: 1).map(\.id), ["new-window"])

        var baseline = RealtimeTradeFlurryTimeline(style: .text)
        baseline.ingest(trades, contextID: "a", at: 0, referenceTime: 1001, isActive: true)
        XCTAssertFalse(baseline.hasEntries)
        baseline.ingest(trades + invalid + [event("new")], contextID: "a", at: 1, referenceTime: 1001, isActive: true)
        baseline.prune(at: 2)
        XCTAssertEqual(baseline.layers(at: 2).map(\.id), ["new"])
    }

    func testTextPushStartsAtPresentationAndRanksUseCurrentCount() throws {
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true, textRowSpacing: 26)
        timeline.ingest(textBatch(2), contextID: "spot", at: 0, referenceTime: 1001, isActive: true)
        let entering = try XCTUnwrap(timeline.layers(at: 0).first)
        XCTAssertEqual(entering.y, 24)
        XCTAssertEqual(entering.opacity, 0)
        XCTAssertEqual(entering.scale, 0.5)
        XCTAssertTrue((-4...4).contains(entering.rotationDegrees))
        let before = try XCTUnwrap(timeline.layers(at: 0.15).first)
        timeline.prune(at: 0.15)
        let after = try XCTUnwrap(timeline.layers(at: 0.15).first)
        XCTAssertEqual(after.y, before.y, accuracy: 0.000001)
        XCTAssertEqual(after.opacity, before.opacity, accuracy: 0.000001)
        XCTAssertEqual(after.scale, before.scale, accuracy: 0.000001)
        let push = try XCTUnwrap(after.textTransition)
        XCTAssertEqual(push.kind, .insertion)
        XCTAssertEqual(push.startedAt, 0.15)
        XCTAssertEqual(push.targetY, -26)
        XCTAssertEqual(push.targetOpacity, 0.25)
        XCTAssertEqual(push.targetScale, 1)
        XCTAssertEqual(timeline.layers(at: 0.15).count, 2)
        let settled = timeline.layers(at: 0.46)
        XCTAssertEqual(settled.map(\.y), [-26, 0])
        XCTAssertEqual(settled.map(\.opacity), [0.25, 1])
        XCTAssertEqual(settled.map(\.scale), [1, 1])
        XCTAssertEqual(settled.first?.rotationDegrees, entering.rotationDegrees)
    }

    func testTextSeventhFillKeepsDepartingRowAndSixActiveRanks() throws {
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true, textRowSpacing: 26)
        timeline.ingest(textBatch(7), contextID: "spot", at: 0, referenceTime: 1001, isActive: true)
        timeline.prune(at: 0.91)
        let departing = try XCTUnwrap(timeline.layers(at: 0.91).first)
        XCTAssertEqual(departing.id, "fill-0")
        XCTAssertEqual(departing.textTransition?.kind, .removal)
        XCTAssertEqual(timeline.layers(at: 0.91).count, 7)
        let ranks = timeline.layers(at: 0.91, reduceMotion: true)
        XCTAssertEqual(ranks.map(\.id), (1...6).map { "fill-\($0)" })
        XCTAssertEqual(ranks.map(\.y), [-130, -104, -78, -52, -26, 0])
        XCTAssertEqual(ranks.first?.opacity, 0.25)
        XCTAssertEqual(ranks.last?.opacity, 1)
        let fading = try XCTUnwrap(timeline.layers(at: 1.13).first)
        XCTAssertEqual(fading.id, departing.id)
        XCTAssertLessThan(fading.y, departing.y)
        XCTAssertLessThan(fading.opacity, departing.opacity)
        XCTAssertLessThan(fading.scale, departing.scale)
        timeline.prune(at: 1.16)
        XCTAssertEqual(timeline.layers(at: 1.16).map(\.id), ranks.map(\.id))
    }

    func testTextLateFrameMatchesSteppedClockAndSilentExpiry() {
        var stepped = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        stepped.ingest(textBatch(10), contextID: "spot", at: 100, referenceTime: 1001, isActive: true)
        var late = stepped
        for i in 1...153 { stepped.prune(at: 100 + Double(i) / 100) }
        late.prune(at: 101.53)
        XCTAssertEqual(late.layers(at: 101.53), stepped.layers(at: 101.53))
        XCTAssertEqual(late.layers(at: 101.53).last?.id, "fill-9")
        late.prune(at: 111)
        XCTAssertTrue(late.layers(at: 111).isEmpty)
        XCTAssertFalse(late.hasEntries)
        XCTAssertEqual(late.remaining(at: 111), 0)
    }

    func testTextReducedMotionWakesForQueuedFillAndEachExpiryWithoutFrames() throws {
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true, textRowSpacing: 22)
        timeline.ingest(textBatch(2), contextID: "spot", at: 0, referenceTime: 1001, isActive: true)
        let initial = try XCTUnwrap(timeline.layers(at: 0, reduceMotion: true).first)
        XCTAssertEqual(initial.y, 0)
        XCTAssertEqual(initial.scale, 1)
        XCTAssertEqual(initial.opacity, 1)
        XCTAssertEqual(timeline.layers(at: 0.14, reduceMotion: true), [initial])
        XCTAssertEqual(timeline.remaining(at: 0), 0.15, accuracy: 0.000001)
        timeline.prune(at: 0.15)
        let pair = timeline.layers(at: 0.15, reduceMotion: true)
        XCTAssertEqual(pair.map(\.y), [-22, 0])
        XCTAssertEqual(timeline.layers(at: 2.99, reduceMotion: true), pair)
        XCTAssertEqual(timeline.remaining(at: 0.15), 2.85, accuracy: 0.000001)
        timeline.prune(at: 3.001)
        XCTAssertEqual(timeline.layers(at: 3.001, reduceMotion: true).map(\.id), ["fill-1"])
        XCTAssertEqual(timeline.remaining(at: 3.001), 0.149, accuracy: 0.000001)
        timeline.prune(at: 3.16)
        XCTAssertTrue(timeline.layers(at: 3.16, reduceMotion: true).isEmpty)
        timeline.prune(at: 3.41)
        XCTAssertFalse(timeline.hasEntries)
    }

    func testTextRemovalImmediatelyReordersSurvivorsWhileOldLabelIsStillAttached() throws {
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        for (index, fill) in textBatch(3).enumerated() {
            timeline.ingest([fill], contextID: "other", at: 90 + Double(index), referenceTime: 1001, isActive: true)
        }
        timeline.prune(at: 93)
        let layers = timeline.layers(at: 93)
        XCTAssertEqual(layers.map(\.id), ["fill-0", "fill-1", "fill-2"])
        XCTAssertEqual(layers.first?.textTransition?.kind, .removal)
        let middle = try XCTUnwrap(layers.first { $0.id == "fill-1" })
        let transition = try XCTUnwrap(middle.textTransition)
        XCTAssertEqual(middle.id, "fill-1")
        XCTAssertEqual(transition.kind, .reorder)
        XCTAssertEqual(transition.startedAt, 93, accuracy: 0.000001)
        XCTAssertEqual(transition.targetOpacity, 0.25)
        XCTAssertEqual(middle.opacity, 0.625, accuracy: 0.000001)
        timeline.prune(at: 93.25)
        let survivors = timeline.layers(at: 93.25)
        XCTAssertEqual(survivors.map(\.id), ["fill-1", "fill-2"])
        XCTAssertEqual(survivors.first?.textTransition, transition)
    }

    func testTextMeasuredSpacingSurvivesPauseAndMarketChange() {
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true, textRowSpacing: 23.5)
        let trades = textBatch(4)
        for (offset, context) in ["a", "b"].enumerated() {
            let start = Double(offset) * 10
            timeline.ingest(Array(trades.prefix(2)), contextID: context, at: start, referenceTime: 1001, isActive: true)
            timeline.ingest([], contextID: context, at: start + 0.1, referenceTime: 1001, isActive: false)
            timeline.ingest(trades, contextID: context, at: start + 1, referenceTime: 1001, isActive: true)
            timeline.prune(at: start + 1.2)
            XCTAssertEqual(timeline.layers(at: start + 1.2, reduceMotion: true).map(\.y), [-23.5, 0])
        }
    }

    func testTextTrimsNewBatchBeforeProcessingDueWaitingFill() {
        let trades = textBatch(12)
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        timeline.ingest(Array(trades.prefix(2)), contextID: "spot", at: 0, referenceTime: 1001, isActive: true)
        timeline.ingest(trades, contextID: "spot", at: 0.15, referenceTime: 1001, isActive: true)
        XCTAssertEqual(timeline.layers(at: 0.15, reduceMotion: true).map(\.id), ["fill-0", "fill-5"])
        timeline.prune(at: 1.06)
        XCTAssertEqual(timeline.layers(at: 1.06, reduceMotion: true).map(\.id), trades.suffix(6).map(\.id))
    }

    func testTextTransitionIdentityIsStableAcrossFrameSamplesAndClockAdvances() throws {
        let uptime = 1_234_567.123456
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        timeline.ingest(textBatch(2), contextID: "spot", at: uptime, referenceTime: 1001, isActive: true)
        timeline.prune(at: uptime + 0.16)
        let first = try XCTUnwrap(timeline.layers(at: uptime + 0.16).first)
        let transition = try XCTUnwrap(first.textTransition)
        XCTAssertEqual(transition.startedAt, uptime + 0.15)
        for frame in 1...90 {
            let time = uptime + 0.16 + Double(frame) / 120
            timeline.prune(at: time)
            let layer = try XCTUnwrap(timeline.layers(at: time).first)
            XCTAssertEqual(layer.textTransition, transition)
            XCTAssertEqual(layer.rotationDegrees, first.rotationDegrees)
        }
    }

}
