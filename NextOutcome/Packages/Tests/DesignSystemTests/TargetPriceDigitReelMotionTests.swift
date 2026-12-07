import XCTest
@testable import DesignSystem

final class TargetPriceDigitReelMotionTests: XCTestCase {
    func testPitchRoundsHalfAwayAndFortyRowsRepeatInOrder() {
        let motion = TargetPriceDigitReelMotion(digitHeight: 35)
        XCTAssertEqual(motion.tileSpacing, 11)
        XCTAssertEqual(motion.pitch, 46)
        XCTAssertEqual(TargetPriceDigitReelMotion(digitHeight: 25).tileSpacing, 8)
        let digits = (0..<TargetPriceDigitReelMotion.tileCount).map(TargetPriceDigitReelMotion.digit)
        XCTAssertEqual(digits, Array(repeating: Array(0...9), count: 4).flatMap { $0 })
        for digit in 0...9 {
            let index = Int(-motion.restingPosition(for: digit) / motion.pitch)
            XCTAssertEqual(digits[index], digit)
        }
    }

    func testSignedNormalizationAndSpecialZeroRestingRow() {
        let motion = TargetPriceDigitReelMotion(digitHeight: 40)
        for (input, digit) in [(0, 0), (10, 0), (-10, 0), (1, 1), (-1, 9),
                               (-11, 9), (Int.min, 2), (Int.max, 7)] {
            XCTAssertEqual(TargetPriceDigitReelMotion.digit(input), digit)
            XCTAssertEqual(motion.restingPosition(for: input), Double(digit == 0 ? -30 : -20 - digit) * 52)
        }
        XCTAssertEqual(motion.restingPosition(for: 0), -1560)
        XCTAssertEqual(motion.restingPosition(for: 1), -1092)
        XCTAssertEqual(motion.restingPosition(for: 9), -1508)
    }

    func testSpinHasPositiveTenPitchTravelAndFixedPointVelocity() {
        for height in [16.0, 25, 35, 40, 56] {
            let motion = TargetPriceDigitReelMotion(digitHeight: height)
            XCTAssertEqual(motion.spinDistance, 10 * motion.pitch)
            XCTAssertGreaterThan(motion.spinDistance, 0)
            XCTAssertEqual(motion.spinDistance / motion.spinDuration, 700, accuracy: 0.000001)
        }
    }

    func testSettleHasRecoveredOvershootTimingAndZeroDestination() {
        let motion = TargetPriceDigitReelMotion(digitHeight: 40)
        let start = motion.restingPosition(for: 0)
        let positions = motion.settlePositions(for: 0, from: start)
        XCTAssertEqual(positions[0], -1560)
        XCTAssertEqual(positions[1], -1040 + 5.6, accuracy: 0.000001)
        XCTAssertEqual(positions[2], -1040)
        XCTAssertEqual(TargetPriceDigitReelMotion.settleDuration, 0.4)
        XCTAssertEqual(TargetPriceDigitReelMotion.settleKeyTimes, [0, 0.82, 1])
        XCTAssertEqual(motion.restingPosition(for: 0), positions[2] - motion.spinDistance)
    }

    func testSettleThresholdIncludesEqualityAndAdvancesWhenJustBelowIt() {
        let motion = TargetPriceDigitReelMotion(digitHeight: 40)
        let base = motion.restingPosition(for: 7)
        let start = base - 0.5 * motion.pitch
        XCTAssertEqual(motion.settlePositions(for: 7, from: start)[2], base)
        XCTAssertEqual(motion.settlePositions(for: 7, from: start + 0.001)[2], base + motion.spinDistance)
        for digit in 0...9 {
            for row in stride(from: -30.0, through: -10.0, by: 0.25) {
                let position = row * motion.pitch
                let destination = motion.settlePositions(for: digit, from: position)[2]
                XCTAssertGreaterThanOrEqual(destination, position + 0.5 * motion.pitch)
                XCTAssertLessThan(destination, position + 10.5 * motion.pitch)
            }
        }
    }

    func testInterruptedMotionRebasesToAnEquivalentSafeStripPhase() {
        let motion = TargetPriceDigitReelMotion(digitHeight: 40)
        for row in [-80.75, -30, -27.25, -20, -10.5, 0, 11.125, 80] {
            let position = row * motion.pitch
            let rebased = motion.rebasedPosition(position)
            XCTAssertGreaterThanOrEqual(rebased, -30 * motion.pitch)
            XCTAssertLessThan(rebased, -20 * motion.pitch)
            let revolutions = (position - rebased) / motion.spinDistance
            XCTAssertEqual(revolutions, revolutions.rounded(), accuracy: 0.000001)
            XCTAssertEqual(motion.rebasedPosition(rebased), rebased, accuracy: 0.000001)
        }
    }

    func testPreparationScheduleCountsLiteralBundlesAsWellAsDigits() {
        XCTAssertEqual(TargetPriceDigitReelMotion.preparationDelay(bundleCount: 0), 0.05)
        XCTAssertEqual(TargetPriceDigitReelMotion.preparationDelay(bundleCount: 1), 0.05)
        XCTAssertEqual(TargetPriceDigitReelMotion.preparationDelay(bundleCount: 2), 0.05)
        let count = TargetPriceSlot.parse("$64,000.00").count
        XCTAssertEqual(TargetPriceDigitReelMotion.preparationDelay(bundleCount: count), 0.45)
    }

    func testSlotMatchingSurvivesCarryGroupingAndPrecisionChanges() throws {
        let old = TargetPriceSlot.parse("$999.00")
        let next = TargetPriceSlot.parse("$1,000.0000")
        XCTAssertEqual(next.map(\.glyph).joined(), "$1,000.0000")
        XCTAssertEqual(Set(next.map(\.id)).count, next.count)
        for place in ["integer:0", "integer:1", "integer:2", "fraction:0", "fraction:1"] {
            XCTAssertNotNil(old.first { $0.id == place })
            XCTAssertNotNil(next.first { $0.id == place })
        }
        XCTAssertEqual(try XCTUnwrap(next.first { $0.id == "integer:3" }).digit, 1)
        XCTAssertEqual(try XCTUnwrap(next.first { $0.id == "group:3" }).glyph, ",")
        XCTAssertTrue(TargetPriceSlot.parse("—").allSatisfy { $0.digit == nil })
    }

    func testEqualityGateRetargetingAndStaleWorkRejection() {
        var sequence = TargetPriceSlotSequence()
        XCTAssertEqual(sequence.update("$1.00", animated: false), .immediate)
        XCTAssertEqual(sequence.update("$2.00", animated: true), .prepare)
        let prepared = sequence.generation
        XCTAssertEqual(sequence.update("$2.00", animated: true), .unchanged)
        XCTAssertEqual(sequence.generation, prepared)
        XCTAssertEqual(sequence.phase, .preparing)
        XCTAssertEqual(sequence.update("$3.00", animated: true), .settle)
        let retargeted = sequence.generation
        XCTAssertFalse(sequence.beginSettlement(generation: prepared))
        sequence.complete(generation: prepared)
        XCTAssertEqual(sequence.phase, .settling)
        XCTAssertTrue(sequence.beginSettlement(generation: retargeted))
        sequence.complete(generation: retargeted)
        XCTAssertEqual(sequence.phase, .idle)
    }

    func testCancellationRejectsPendingAndCompletionWorkAndResumesFromIdle() {
        var sequence = TargetPriceSlotSequence()
        _ = sequence.update("$1.00", animated: true)
        let interrupted = sequence.generation
        sequence.cancel()
        XCTAssertEqual(sequence.phase, .idle)
        XCTAssertFalse(sequence.beginSettlement(generation: interrupted))
        sequence.complete(generation: interrupted)
        XCTAssertEqual(sequence.phase, .idle)
        XCTAssertEqual(sequence.update("$1.00", animated: true), .unchanged)
        XCTAssertEqual(sequence.update("$2.00", animated: true), .prepare)
        XCTAssertEqual(sequence.update("$3.00", animated: false), .immediate)
        XCTAssertEqual(sequence.phase, .idle)
    }
}
