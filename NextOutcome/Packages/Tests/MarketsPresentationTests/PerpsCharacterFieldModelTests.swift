import XCTest
@testable import MarketsPresentation

final class PerpsCharacterFieldModelTests: XCTestCase {
    private typealias Model = PerpsCharacterFieldModel

    private func makeModel(seed: UInt32 = 42, width: Double = 460) -> Model {
        let model = Model(seed: seed)
        model.resize(width: width, advance: 7.8)
        return model
    }

    private func candidate(_ id: Int = 1, ticker: String = "BTC", mark: Double? = 100,
                           rate: Double? = 0.123, live: Bool = true) -> Model.QuoteCandidate? {
        .init(instrumentID: id, ticker: ticker, markPrice: mark, changeRate: rate, isLive: live)
    }

    private func run(_ model: Model, frames: Int, startingAt timestamp: Double = 0) {
        model.setPlaybackActive(true)
        model.tick(at: timestamp)
        guard frames > 0 else { return }
        for frame in 1...frames { model.tick(at: timestamp + Double(frame) / 30) }
    }

    func testFirstFrameHasSourceGeometryStaggerAndStaticVisibleGlyphs() {
        let model = makeModel()
        XCTAssertEqual(model.grid.rows, 16)
        XCTAssertEqual(model.grid.columns, 60)
        XCTAssertEqual(model.grid.slotsPerRow, 8)
        XCTAssertEqual(model.cells.count, 960)
        XCTAssertEqual(model.elapsed, 0)
        XCTAssertFalse(model.isPlaying)
        for cell in model.cells {
            let expected = Model.Metrics.word[(cell.column + 3 * cell.row) % 11]
            XCTAssertEqual(cell.glyph, expected)
            XCTAssertEqual(cell.shade, expected == " " ? 64 : 0)
        }
        XCTAssertEqual(Model.Metrics.fontSize, 10)
        XCTAssertEqual(Model.Metrics.letterSpacing, 1.8)
        XCTAssertEqual(Model.Metrics.rowHeight, 13)
        XCTAssertEqual(Model.Metrics.originX, -3)
        XCTAssertEqual(Model.Metrics.originY, -5)
        XCTAssertEqual(Model.Metrics.maskOpacity, [1, 0.98, 0.94, 0.87, 0.79, 0.68, 0.57, 0.45, 0.31, 0.16, 0])
    }

    func testAreaSeedsMatchSourceMulberry32FixtureAndClampCount() throws {
        let seeds = Model.makeSeeds(width: 460, height: 200)
        XCTAssertEqual(seeds.count, 14)
        // Fixed 99715.j fixture: count=14, RNG seed=7919*14.
        let first = try XCTUnwrap(seeds.first)
        XCTAssertEqual(first.baseX, 10.659930737156953, accuracy: 1e-10)
        XCTAssertEqual(first.baseY, 46.59130536019802, accuracy: 1e-10)
        XCTAssertEqual(first.rangeX, 12.62862718567651, accuracy: 1e-10)
        XCTAssertEqual(first.rangeY, 96.9213395495899, accuracy: 1e-10)
        XCTAssertEqual(seeds, Model.makeSeeds(width: 460, height: 200))
        XCTAssertEqual(Model.makeSeeds(width: 1, height: 1).count, 4)
        XCTAssertEqual(Model.makeSeeds(width: 4000, height: 1000).count, 26)
        XCTAssertTrue(Model.makeSeeds(width: .nan, height: 200).isEmpty)
    }

    func testNearestAndSecondNearestBrightnessSuppressesSeedBoundaries() {
        let seeds: [Model.SeedFrame] = [
            .init(point: .init(x: 0, y: 0), light: 0.8),
            .init(point: .init(x: 20, y: 0), light: 0.2)
        ]
        XCTAssertEqual(Model.nearestLight(seeds, at: .init(x: 0, y: 0)), 0.8, accuracy: 1e-12)
        XCTAssertEqual(Model.nearestLight(seeds, at: .init(x: 10, y: 0)), 0, accuracy: 1e-12)
        XCTAssertEqual(Model.nearestLight(seeds, at: .init(x: 7.5, y: 0)), 0.4, accuracy: 1e-12)
        XCTAssertEqual(Model.nearestLight(seeds, at: .init(x: 20, y: 0)), 0.2, accuracy: 1e-12)
        XCTAssertEqual(Model.nearestLight([], at: .init(x: 0, y: 0)), 0)
    }

    func testFixedSeedAndQuoteOrderProduceIdenticalWholeTimeline() throws {
        let a = makeModel(seed: 1234), b = makeModel(seed: 1234)
        let quotes = [try XCTUnwrap(candidate()), try XCTUnwrap(candidate(2, ticker: "ETH", rate: -0.03))]
        a.setCandidates(quotes)
        b.setCandidates(Array(quotes.reversed()))
        run(a, frames: 360)
        run(b, frames: 360)
        XCTAssertEqual(a.checkpoint, b.checkpoint)
        XCTAssertEqual(a.cells, b.cells)
        XCTAssertFalse(a.reservations.isEmpty)
        XCTAssertTrue(a.cells.allSatisfy { (0...64).contains($0.shade) })
    }

    func testIndependentTransitionSeedChangesScrambleNotQuoteData() throws {
        let a = makeModel(seed: 1), b = makeModel(seed: 2)
        let quote = try XCTUnwrap(candidate())
        a.setCandidates([quote]); b.setCandidates([quote])
        XCTAssertTrue(a.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 10))
        XCTAssertTrue(b.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 10))
        run(a, frames: 3); run(b, frames: 3)
        XCTAssertNotEqual(a.checkpoint, b.checkpoint)
        XCTAssertNotEqual(a.cells, b.cells)
        XCTAssertEqual(a.candidates, b.candidates)
    }

    func testPausePreservesElapsedRNGPendingBurstsTransitionsAndReservations() {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("LONGTICKER +12.3%", row: 2, column: 5, holdDuration: 20))
        run(model, frames: 6)
        let state = model.checkpoint, cells = model.cells
        model.setPlaybackActive(false)
        for timestamp in [0.3, 2, 50, 1000] { XCTAssertFalse(model.tick(at: timestamp)) }
        XCTAssertEqual(model.checkpoint, state)
        XCTAssertEqual(model.cells, cells)
        model.setPlaybackActive(false)
        XCTAssertEqual(model.checkpoint, state)
    }

    func testResumeOnlyResetsFrameTimestampAndDoesNotAgeByWallClock() {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 10))
        run(model, frames: 6)
        let state = model.checkpoint
        model.setPlaybackActive(false)
        model.setPlaybackActive(true)
        XCTAssertFalse(model.tick(at: 1000))
        XCTAssertEqual(model.checkpoint, state)
        XCTAssertTrue(model.tick(at: 1000 + 1.0 / 30))
        XCTAssertEqual(model.elapsed, state.elapsed + 1.0 / 30, accuracy: 1e-10)
        for (key, slot) in state.slots {
            XCTAssertEqual(model.checkpoint.slots[key]?.holdUntil, slot.holdUntil)
            XCTAssertEqual(model.checkpoint.slots[key]?.reservationID, slot.reservationID)
        }
    }

    func testClockCapsFrameRateAndLargeDeltaAndRejectsInvalidTime() {
        let model = makeModel()
        model.setPlaybackActive(true)
        XCTAssertFalse(model.tick(at: 0))
        XCTAssertFalse(model.tick(at: 1.0 / 60))
        XCTAssertTrue(model.tick(at: 1.0 / 30))
        XCTAssertEqual(model.elapsed, 1.0 / 30, accuracy: 1e-12)
        XCTAssertTrue(model.tick(at: 20))
        XCTAssertEqual(model.elapsed, 3.0 / 30, accuracy: 1e-12)
        let state = model.checkpoint
        XCTAssertFalse(model.tick(at: .nan))
        XCTAssertFalse(model.tick(at: .infinity))
        XCTAssertFalse(model.tick(at: 19))
        XCTAssertEqual(model.checkpoint, state)
        XCTAssertTrue(model.tick(at: 19 + 1.0 / 30))
        XCTAssertEqual(model.elapsed, 4.0 / 30, accuracy: 1e-10)
    }

    func testResizeKeepsStableWordKeysTimeRNGAndReservedLabels() {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("LONGTICKER +12.3%", row: 2, column: 5, holdDuration: 20))
        run(model, frames: 6)
        let state = model.checkpoint, reservations = model.reservations
        model.resize(width: 200, advance: 7.8)
        XCTAssertEqual(model.checkpoint, state)
        XCTAssertEqual(model.reservations, reservations)
        model.resize(width: 900, advance: 8.5)
        XCTAssertEqual(model.elapsed, state.elapsed)
        XCTAssertEqual(model.checkpoint.randomState, state.randomState)
        XCTAssertEqual(model.checkpoint.pendingBursts, state.pendingBursts)
        XCTAssertEqual(model.checkpoint.frameSerial, state.frameSerial)
        for (key, slot) in state.slots { XCTAssertEqual(model.checkpoint.slots[key], slot) }
        XCTAssertEqual(model.reservations, reservations)
        model.resize(width: 460, advance: 7.8)
        XCTAssertEqual(model.reservations, reservations)
        let grid = model.grid, after = model.checkpoint
        model.resize(width: .nan, advance: 7.8)
        model.resize(width: 0, advance: 7.8)
        model.resize(width: 200, advance: 0)
        XCTAssertEqual(model.grid, grid)
        XCTAssertEqual(model.checkpoint, after)
    }

    func testRepeatedLayoutNeverConsumesRNGOrMutatesScrambleFrame() {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 10))
        run(model, frames: 3)
        let state = model.checkpoint, cells = model.cells
        model.resize(width: 460, advance: 7.8)
        model.resize(width: 460, advance: 7.8)
        XCTAssertEqual(model.checkpoint, state)
        XCTAssertEqual(model.cells, cells)
    }

    func testLabelReservesContiguousSlotsWithSharedHoldAndStagger() throws {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("LONGTICKER +12.3%", row: 2, column: 5, holdDuration: 20))
        let keys = model.reservations.keys.sorted()
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys.map(\.row), [2, 2])
        XCTAssertEqual(keys.map(\.ordinal), [1, 2])
        let first = try XCTUnwrap(model.reservations[keys[0]])
        let second = try XCTUnwrap(model.reservations[keys[1]])
        XCTAssertEqual(first.reservationID, second.reservationID)
        XCTAssertEqual(first.labelShownAt, second.labelShownAt)
        XCTAssertEqual(first.holdUntil, second.holdUntil)
        XCTAssertEqual(second.start - first.start, 0.06, accuracy: 1e-12)
        XCTAssertEqual(first.holdUntil - first.labelShownAt, 20, accuracy: 1e-12)
        XCTAssertTrue((0.2...0.42).contains(first.end - first.start))
        XCTAssertTrue((0.2...0.42).contains(second.end - second.start))
        XCTAssertEqual(String(first.label + second.label).trimmingCharacters(in: .whitespacesAndNewlines), "LONGTICKER +12.3%")
    }

    func testReservationRejectsOverlapEdgesOversizeAndInvalidHold() {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("LONGTICKER +12.3%", row: 2, column: 5, holdDuration: 10))
        let state = model.checkpoint
        XCTAssertFalse(model.reserveLabel("BTC +1.2%", row: 2, column: 10, holdDuration: 10))
        XCTAssertFalse(model.reserveLabel("BTC", row: 1, column: 0, holdDuration: 10)) // Partial shifted slot.
        XCTAssertFalse(model.reserveLabel("BTC", row: 0, column: 59, holdDuration: 10))
        XCTAssertFalse(model.reserveLabel("BTC", row: -1, column: 0, holdDuration: 10))
        XCTAssertFalse(model.reserveLabel("BTC", row: 16, column: 0, holdDuration: 10))
        XCTAssertFalse(model.reserveLabel(String(repeating: "X", count: 22), row: 0, column: 0, holdDuration: 10))
        XCTAssertFalse(model.reserveLabel("", row: 0, column: 0, holdDuration: 10))
        XCTAssertFalse(model.reserveLabel("BTC", row: 0, column: 0, holdDuration: .nan))
        XCTAssertFalse(model.reserveLabel("BTC", row: 0, column: 0, holdDuration: -1))
        XCTAssertEqual(model.checkpoint, state)
        XCTAssertTrue(model.reserveLabel("BTC +1.2%", row: 2, column: 27, holdDuration: 10))
    }

    func testPointerStartsOnlyNearSlotScramblesAndReservationsRejectTransition() {
        let model = makeModel()
        model.setPointer(.init(x: 80, y: 30))
        run(model, frames: 1)
        let slots = model.checkpoint.slots
        XCTAssertGreaterThan(slots[.init(row: 0, ordinal: 0)]?.end ?? 0, 0)
        XCTAssertEqual(slots[.init(row: 15, ordinal: 4)]?.end, 0)
        XCTAssertFalse(model.reserveLabel("BTC +1.2%", row: 0, column: 0, holdDuration: 10))
        let state = model.checkpoint
        model.setPlaybackActive(false)
        model.setPointer(.init(x: 150, y: 80))
        XCTAssertFalse(model.tick(at: 100))
        XCTAssertEqual(model.checkpoint, state)
    }

    func testPerCharacterStartAndEndStaggerAndPadRendering() throws {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 5))
        let slot = try XCTUnwrap(model.reservations[.init(row: 0, ordinal: 0)])
        run(model, frames: 1)
        XCTAssertEqual(model.cells.first { $0.row == 0 && $0.column == 0 }?.kind, .scramble)
        XCTAssertEqual(model.cells.first { $0.row == 0 && $0.column == 4 }?.kind, .hidden)
        var frame = 1
        while model.elapsed < slot.end + 0.05 {
            frame += 1; model.tick(at: Double(frame) / 30)
        }
        XCTAssertEqual(model.cells.first { $0.row == 0 && $0.column == 0 }?.kind, .label)
        XCTAssertEqual(model.cells.first { $0.row == 0 && $0.column == 0 }?.shade, 41)
        XCTAssertEqual(model.cells.first { $0.row == 0 && $0.column == 10 }?.kind, .scramble)
        while model.elapsed < slot.end + 0.24 {
            frame += 1; model.tick(at: Double(frame) / 30)
        }
        XCTAssertEqual(model.cells.first { $0.row == 0 && $0.column == 10 }?.kind, .pad)
        XCTAssertEqual(model.cells.first { $0.row == 0 && $0.column == 10 }?.shade, 0)
    }

    func testReservationRemainsBlockedThroughoutOutgoingTransitionThenReleases() throws {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 2))
        let until = try XCTUnwrap(model.reservations.values.first).holdUntil
        model.setPlaybackActive(true); model.tick(at: 0)
        var frame = 0
        while model.elapsed < until + 0.1 {
            frame += 1; model.tick(at: Double(frame) / 30)
        }
        let outgoing = try XCTUnwrap(model.reservations[.init(row: 0, ordinal: 0)])
        XCTAssertEqual(outgoing.word, .label)
        XCTAssertEqual(outgoing.target, .original)
        XCTAssertGreaterThan(outgoing.end, 0)
        XCTAssertFalse(model.reserveLabel("ETH +1.0%", row: 0, column: 0, holdDuration: 10))
        while model.elapsed < until + 1 {
            frame += 1; model.tick(at: Double(frame) / 30)
        }
        XCTAssertTrue(model.reservations.isEmpty)
    }

    func testHighlightHasSourcePlateauAndFourSecondSmoothDecay() {
        XCTAssertEqual(Model.labelHighlight(age: -1), 0.65, accuracy: 1e-12)
        XCTAssertEqual(Model.labelHighlight(age: 0), 0.65, accuracy: 1e-12)
        XCTAssertEqual(Model.labelHighlight(age: 1.5), 0.65, accuracy: 1e-12)
        XCTAssertEqual(Model.labelHighlight(age: 3.5), 0.325, accuracy: 1e-12)
        XCTAssertEqual(Model.labelHighlight(age: 5.5), 0)
        XCTAssertEqual(Model.labelHighlight(age: 50), 0)
    }

    func testRealCandidateFilterUsesPointZeroFivePercentagePointsNotFivePercent() throws {
        XCTAssertNil(candidate(rate: 0.000499))
        XCTAssertNil(candidate(rate: -0.000499))
        XCTAssertEqual(try XCTUnwrap(candidate(rate: 0.0005)).changePercent, 0.05, accuracy: 1e-12)
        XCTAssertNotNil(candidate(rate: -0.0005))
        XCTAssertEqual(try XCTUnwrap(candidate(rate: 0.02)).label(), "BTC +2.0%")
        XCTAssertEqual(try XCTUnwrap(candidate(rate: -0.02)).label(), "BTC -2.0%")
    }

    func testCandidatesRequireGenuineFinitePositiveMarkAndValidRate() {
        for mark: Double? in [nil, .nan, .infinity, -.infinity, 0, -1] { XCTAssertNil(candidate(mark: mark)) }
        for rate: Double? in [nil, .nan, .infinity, -.infinity, -1, -2, .greatestFiniteMagnitude] {
            XCTAssertNil(candidate(rate: rate))
        }
        XCTAssertNil(candidate(live: false))
        XCTAssertNil(candidate(ticker: "  "))
        XCTAssertNotNil(candidate(mark: 0.000001))
    }

    func testLabelsKeepTickerAndTryOneDecimalThenZeroWithinSlotLimit() throws {
        XCTAssertEqual(try XCTUnwrap(candidate(ticker: " BTC ")).label(), "BTC +12.3%")
        XCTAssertEqual(try XCTUnwrap(candidate(ticker: "ABCDEFGHIJKLMNO")).label(), "ABCDEFGHIJKLMNO +12%")
        XCTAssertNil(try XCTUnwrap(candidate(ticker: "ABCDEFGHIJKLMNOPQ")).label())
        XCTAssertEqual(Model.Metrics.maximumLabelLength, 21)
    }

    func testCandidateRefreshDoesNotRewriteReservedLabelsConsumeRNGOrAdvanceTime() throws {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 20))
        run(model, frames: 6)
        let state = model.checkpoint, cells = model.cells
        model.setCandidates([try XCTUnwrap(candidate(rate: -0.12))])
        XCTAssertEqual(model.checkpoint, state)
        XCTAssertEqual(model.cells, cells)
        XCTAssertEqual(model.candidates.first?.label(), "BTC -12.0%")
    }

    func testOccupancyStartsAfterDelayRampsToQuarterAndNeverOverlaps() throws {
        let model = makeModel(seed: 1234)
        model.setCandidates([try XCTUnwrap(candidate())])
        model.setPlaybackActive(true); model.tick(at: 0)
        for frame in 1...195 {
            model.tick(at: Double(frame) / 30)
            XCTAssertLessThanOrEqual(model.occupiedVisibleSlots, model.targetOccupiedSlots)
            if frame <= 45 { XCTAssertTrue(model.reservations.isEmpty) }
        }
        XCTAssertEqual(model.targetOccupiedSlots, 24)
        XCTAssertGreaterThan(model.occupiedVisibleSlots, 0)
        for slot in model.reservations.values {
            XCTAssertGreaterThanOrEqual(slot.holdUntil - slot.labelShownAt, 4)
            XCTAssertLessThanOrEqual(slot.holdUntil - slot.labelShownAt, 50)
        }
        let groups = Dictionary(grouping: model.reservations.keys) { model.reservations[$0]?.reservationID }
        for keys in groups.values {
            let sorted = keys.sorted()
            XCTAssertEqual(Set(sorted.map(\.row)).count, 1)
            for pair in zip(sorted, sorted.dropFirst()) { XCTAssertEqual(pair.1.ordinal, pair.0.ordinal + 1) }
        }
    }

    func testBrightnessRampsForOnePointSixSecondsWithPointOneEightCeiling() {
        let model = makeModel()
        run(model, frames: 24)
        XCTAssertEqual(model.elapsed, 0.8, accuracy: 1e-10)
        XCTAssertTrue(model.cells.allSatisfy { $0.shade == 64 || $0.shade <= 6 })
        XCTAssertTrue(model.cells.contains { $0.shade > 0 && $0.shade < 64 })
        for frame in 25...48 { model.tick(at: Double(frame) / 30) }
        XCTAssertEqual(model.elapsed, 1.6, accuracy: 1e-10)
        XCTAssertTrue(model.cells.allSatisfy { $0.shade == 64 || $0.shade <= 11 })
        XCTAssertTrue(model.cells.allSatisfy { $0.kind == .word || $0.kind == .hidden })
        XCTAssertEqual(model.checkpoint.randomState, 42) // Brightness never consumes swap RNG.
    }

    func testBurstDivisorUsesActualGridAreaNotSyntheticQuoteChanges() {
        let model = makeModel()
        run(model, frames: 74)
        XCTAssertEqual(model.checkpoint.pendingBursts, 74.0 / 75, accuracy: 1e-10)
        XCTAssertEqual(model.checkpoint.randomState, 42)
        model.tick(at: 75.0 / 30); model.tick(at: 76.0 / 30)
        XCTAssertNotEqual(model.checkpoint.randomState, 42)
        XCTAssertTrue(model.checkpoint.slots.values.contains { $0.end > 0 })
        XCTAssertTrue(model.candidates.isEmpty)
        XCTAssertTrue(model.reservations.isEmpty)
    }

    func testPositionedShadeBatchesExactlyReproduceEveryVisibleCell() throws {
        let model = makeModel(seed: 1234)
        model.setCandidates([try XCTUnwrap(candidate())])
        run(model, frames: 240)
        let drawn = model.drawBatches.flatMap(\.glyphs).sorted {
            $0.cell.row == $1.cell.row ? $0.cell.column < $1.cell.column : $0.cell.row < $1.cell.row
        }
        XCTAssertEqual(drawn.map(\.cell), model.cells.filter { $0.shade < 64 })
        XCTAssertLessThanOrEqual(model.drawBatches.filter { !$0.glyphs.isEmpty }.count, 128)
        XCTAssertLessThan(model.drawBatches.filter { !$0.glyphs.isEmpty }.count, drawn.count)
        for batch in model.drawBatches {
            for placement in batch.glyphs {
                XCTAssertEqual(placement.cell.shade, batch.shade)
                XCTAssertEqual(placement.cell.kind == .pad, batch.isPad)
                XCTAssertEqual(batch.alpha, batch.isPad ? 0.35 : 1)
                XCTAssertEqual(placement.origin.x, Model.Metrics.originX + Double(placement.cell.column) * model.grid.advance)
                XCTAssertEqual(placement.origin.y, Model.Metrics.originY + Double(placement.cell.row) * Model.Metrics.rowHeight)
            }
        }
    }

    func testBatchesPreservePauseResizeAndFirstResumeFrameWithoutConsumingRNG() {
        let model = makeModel()
        XCTAssertTrue(model.reserveLabel("BTC +12.3%", row: 0, column: 0, holdDuration: 20))
        run(model, frames: 6)
        let batches = model.drawBatches, checkpoint = model.checkpoint
        model.setPlaybackActive(false)
        XCTAssertFalse(model.tick(at: 500))
        model.resize(width: 460, advance: 7.8)
        XCTAssertEqual(model.drawBatches, batches)
        XCTAssertEqual(model.checkpoint, checkpoint)
        model.setPlaybackActive(true)
        XCTAssertFalse(model.tick(at: 1000))
        XCTAssertEqual(model.drawBatches, batches)
        XCTAssertEqual(model.checkpoint, checkpoint)
    }

    func testStaticFrameIsOneBatchAndExpandedCoverageKeepsSourceFontAndPitch() {
        let model = makeModel()
        XCTAssertEqual(model.drawBatches.filter { !$0.glyphs.isEmpty }.count, 1)
        XCTAssertEqual(model.drawBatches[0].glyphs.count, model.cells.filter { $0.shade < 64 }.count)
        model.resize(width: 460, height: Model.Metrics.expandedHeight, advance: 7.8)
        XCTAssertEqual(Model.Metrics.height, 200)
        XCTAssertEqual(Model.Metrics.expandedHeight, 220)
        XCTAssertEqual(model.grid.rows, 18)
        XCTAssertEqual(model.grid.height, 220)
        XCTAssertEqual(Model.Metrics.fontSize, 10)
        XCTAssertEqual(Model.Metrics.letterSpacing, 1.8)
        XCTAssertEqual(Model.Metrics.rowHeight, 13)
    }

    func testEveryEligibilityGateStopsAnimationIndependently() {
        let visibility: [WritableKeyPath<Model.Eligibility, Bool>] = [
            \.sceneActive, \.selectedRoot, \.discover, \.queryIsEmpty, \.pageVisible, \.fieldVisible, \.uncovered
        ]
        XCTAssertTrue(Model.Eligibility().shouldAnimate)
        for key in visibility {
            var state = Model.Eligibility()
            state[keyPath: key] = false
            XCTAssertFalse(state.shouldAnimate)
        }
        for key: WritableKeyPath<Model.Eligibility, Bool> in [\.reduceMotion, \.voiceOver] {
            var state = Model.Eligibility()
            state[keyPath: key] = true
            XCTAssertFalse(state.shouldAnimate)
            let model = makeModel()
            let before = model.checkpoint
            model.setPlaybackActive(state.shouldAnimate)
            XCTAssertFalse(model.tick(at: 1))
            XCTAssertEqual(model.checkpoint, before)
        }
    }
}
