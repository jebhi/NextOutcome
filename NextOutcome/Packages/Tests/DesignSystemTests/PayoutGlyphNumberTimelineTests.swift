import XCTest
@testable import DesignSystem

final class PayoutGlyphNumberTimelineTests: XCTestCase {
    private let metrics = GlyphNumberMetrics(digitWidth: 14.9, lineHeight: 28.8)
    private func timeline(_ value: Double) -> InterpolatedGlyphNumberTimeline {
        .init(value: value, role: .payout, metrics: metrics, format: .currency)
    }
    private func visible(_ frame: GlyphNumberFrame) -> String {
        frame.layers.filter { $0.opacity > 0.99 }.sorted { $0.x < $1.x }.map(\.glyph).joined()
    }

    func testAssetPriceUsesTheConfirmedSpringAndRetainsFixedPrecision() {
        XCTAssertEqual(GlyphNumberFormat.assetPrice.string(64000), "$64,000.00")
        XCTAssertEqual(GlyphNumberFormat.assetPrice.string(1.25), "$1.2500")
        XCTAssertEqual(GlyphNumberFormat.assetPrice.string(0.125), "$0.125000")
        XCTAssertEqual(GlyphNumberFormat.assetPrice.string(64008.12001), "$64,008.12")
        var price = InterpolatedGlyphNumberTimeline(value: 64000, role: .assetPrice, metrics: metrics, format: .assetPrice)
        price.retarget(64008.12, at: 1)
        XCTAssertGreaterThan(price.endTime, 1.5)
        XCTAssertTrue(price.frame(at: 1.1).layers.contains { abs($0.y) > 0.01 })
        let during = price.frame(at: 1.1)
        let deadline = price.endTime
        price.retarget(64008.12001, at: 1.1)
        XCTAssertEqual(price.endTime, deadline)
        let retained = price.frame(at: 1.1).layers
        XCTAssertEqual(retained.map(\.id), during.layers.map(\.id))
        XCTAssertEqual(retained.map(\.glyph), during.layers.map(\.glyph))
        XCTAssertEqual(retained.map(\.x), during.layers.map(\.x))
        XCTAssertEqual(retained.map(\.y), during.layers.map(\.y))
        XCTAssertEqual(retained.map(\.opacity), during.layers.map(\.opacity))
        price.retarget(63999, at: 1.2, reduceMotion: true)
        XCTAssertEqual(visible(price.frame(at: 1.2)), "$63,999.00")
    }

    func testConfirmedSpringConfigurationIsNotAFixedTwoHundredMillisecondAnimation() {
        let config = GlyphSpringConfiguration.payout
        XCTAssertEqual(config.mass, 1); XCTAssertEqual(config.stiffness, 350); XCTAssertEqual(config.damping, 30)
        XCTAssertEqual(config.initialVelocity, 0); XCTAssertEqual(config.stagger, 0.015); XCTAssertEqual(config.fadeDuration, 0.15)
        let spring = PayoutSpringMotion(from: 0, to: 1, at: 1)
        XCTAssertEqual(spring.value(at: 1), 0)
        XCTAssertEqual(spring.velocity(at: 1), 0, accuracy: 0.000001)
        XCTAssertGreaterThan(spring.endTime, 1.5)
        XCTAssertNotEqual(spring.value(at: 1.2), 1)
        XCTAssertEqual(spring.value(at: spring.endTime), 1)
    }

    func testAnalyticSampleSatisfiesTheMassStiffnessDampingEquation() {
        let spring = PayoutSpringMotion(from: 2, to: 8, at: 1, velocity: -3)
        let epsilon = 0.000001
        for time in [1.02, 1.10, 1.23, 1.36, 1.50] {
            let acceleration = (spring.velocity(at: time + epsilon) - spring.velocity(at: time - epsilon)) / (2 * epsilon)
            XCTAssertEqual(acceleration + 30 * spring.velocity(at: time) + 350 * (spring.value(at: time) - 8), 0, accuracy: 0.00001)
        }
    }

    func testEveryFrameReportsLatestLogicalTargetWhileOnlyGlyphsSpring() {
        for (from, to) in [(2063.0, 278.78), (54.12, 82.63), (82.63, 54.12)] {
            var motion = timeline(from); motion.retarget(to, at: 1)
            for step in 0...150 {
                let frame = motion.frame(at: 1 + Double(step) / 120)
                XCTAssertEqual(frame.value, to)
                XCTAssertEqual(frame.text, GlyphNumberFormat.currency.string(to))
            }
            XCTAssertNotEqual(visible(motion.frame(at: 1.10)), GlyphNumberFormat.currency.string(to))
        }
    }

    func testPhysicalSpringOvershootsAndReturnsInBothDirections() {
        for (from, to) in [(0.0, 3.0), (3.0, 0.0)] {
            let spring = PayoutSpringMotion(from: from, to: to, at: 1)
            let peak = 1 + Double.pi / sqrt(125)
            let overshoot = spring.value(at: peak) - to
            XCTAssertGreaterThan(abs(overshoot), 0.01)
            XCTAssertEqual(overshoot.sign, to > from ? .plus : .minus)
            XCTAssertLessThan(abs(spring.value(at: peak + 0.1) - to), abs(overshoot))
            XCTAssertEqual(spring.velocity(at: peak), 0, accuracy: 0.000001)
        }
    }

    func testDigitsStartInLeadingOrderWithFifteenMillisecondStagger() throws {
        var motion = timeline(54.12); motion.retarget(82.63, at: 1)
        let early = motion.frame(at: 1.010)
        let leading = try XCTUnwrap(early.layers.first { $0.slot == "integer:1" && $0.glyph == "5" })
        XCTAssertLessThan(leading.y, 0)
        for (slot, glyph) in [("integer:0", "4"), ("fraction:0", "1"), ("fraction:1", "2")] {
            XCTAssertEqual(try XCTUnwrap(early.layers.first { $0.slot == slot && $0.glyph == glyph }).y, 0)
        }
        let next = motion.frame(at: 1.020)
        XCTAssertLessThan(try XCTUnwrap(next.layers.first { $0.slot == "integer:0" && $0.glyph == "4" }).y, 0)
        XCTAssertEqual(try XCTUnwrap(next.layers.first { $0.slot == "fraction:0" && $0.glyph == "1" }).y, 0)
    }

    func testPayoutWheelUsesRoundedLineHeightAndTwoPointSpacing() {
        for (lineHeight, expectedStride) in [(16.0, 18.0), (28.8, 31.0), (31.25, 34.0)] {
            let measurements = GlyphNumberMetrics(digitWidth: 14.9, lineHeight: lineHeight)
            var motion = InterpolatedGlyphNumberTimeline(value: 4, role: .payout,
                metrics: measurements, format: .currency)
            motion.retarget(8, at: 1)
            let cells = motion.frame(at: 1.05).layers.filter { $0.slot == "integer:0" }
            XCTAssertEqual(cells.count, 2)
            if cells.count == 2 {
                XCTAssertEqual(abs(cells[0].y - cells[1].y), expectedStride, accuracy: 0.000001)
            }
            XCTAssertEqual(measurements.lineHeight, lineHeight)
            XCTAssertTrue(motion.frame(at: motion.endTime).layers.allSatisfy { $0.y == 0 })
        }
    }

    func testSameFormattedPayoutPreservesActiveLayoutAndDeadlineWhileUpdatingValue() {
        var motion = timeline(9)
        motion.retarget(10.001, at: 1)
        let original = motion
        for (index, value) in [10.002, 10.003, 10.004].enumerated() {
            let at = 1.02 + Double(index) * 0.03
            motion.retarget(value, at: at)
            XCTAssertEqual(motion.endTime, original.endTime)
            for sample in [at, at + 0.03, original.endTime] {
                let actual = motion.frame(at: sample), expected = original.frame(at: sample)
                XCTAssertEqual(actual.value, value)
                XCTAssertEqual(actual.text, "$10")
                XCTAssertEqual(actual.width, expected.width)
                XCTAssertEqual(actual.layers.map(\.id), expected.layers.map(\.id))
                XCTAssertEqual(actual.layers.map(\.x), expected.layers.map(\.x))
                XCTAssertEqual(actual.layers.map(\.y), expected.layers.map(\.y))
                XCTAssertEqual(actual.layers.map(\.opacity), expected.layers.map(\.opacity))
            }
        }
        motion.retarget(10.003, at: original.endTime + 1)
        XCTAssertEqual(motion.endTime, original.endTime)
        XCTAssertEqual(motion.frame(at: original.endTime + 1).value, 10.003)
    }

    func testUnchangedDigitDoesNotRestartDuringAnActiveReturn() {
        var motion = timeline(54.12); motion.retarget(82.63, at: 1)
        let before = motion.frame(at: 1.37)
        motion.retarget(83.63, at: 1.35)
        let after = motion.frame(at: 1.37)
        XCTAssertEqual(after.layers.filter { $0.slot == "fraction:0" }.map(\.y), before.layers.filter { $0.slot == "fraction:0" }.map(\.y))
    }

    func testOnlyTwoNeighboringOpaqueDigitCellsAtDifferentRefreshRates() {
        for rate in [30, 60, 120, 240] {
            var motion = timeline(54.12); motion.retarget(82.63, at: 1)
            for step in 0...rate {
                let digits = motion.frame(at: 1 + Double(step) / Double(rate)).layers.filter { Int($0.glyph) != nil }
                for group in Dictionary(grouping: digits, by: \.slot).values {
                    XCTAssertLessThanOrEqual(group.count, 2)
                    XCTAssertTrue(group.allSatisfy { $0.opacity == 1 })
                    if group.count == 2 { XCTAssertEqual(abs(group[0].y - group[1].y), metrics.rollingDigitStride, accuracy: 0.000001) }
                }
            }
        }
    }

    func testRapidReverseUpdatesPreservePresentationPositionAndSignedTangent() {
        var motion = timeline(54.12); motion.retarget(82.63, at: 1)
        for (at, target) in [(1.073, 10.12), (1.11, 96.19), (1.16, 55.55), (1.21, 127.76), (1.24, 9.99)] {
            assertContinuous(&motion, at: at, target: target)
        }
        XCTAssertEqual(visible(motion.frame(at: motion.endTime + 0.01)), "$9.99")
    }

    func testRetargetWhilePhysicallyReturningPreservesNegativeTangent() {
        for target in [96.19, 10.12] {
            var motion = timeline(54.12); motion.retarget(82.63, at: 1)
            assertContinuous(&motion, at: 1.37, target: target)
        }
    }

    private func assertContinuous(_ motion: inout InterpolatedGlyphNumberTimeline, at: Double, target: Double,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let epsilon = 0.000001
        let before = motion.frame(at: at), preceding = motion.frame(at: at - epsilon)
        motion.retarget(target, at: at)
        let after = motion.frame(at: at), following = motion.frame(at: at + epsilon)
        XCTAssertEqual(after.value, target, file: file, line: line)
        for layer in before.layers {
            guard let current = after.layers.first(where: { $0.id == layer.id }) else {
                XCTFail("visible glyph lost at retarget", file: file, line: line); continue
            }
            XCTAssertEqual(current.x, layer.x, accuracy: 0.000001, file: file, line: line)
            XCTAssertEqual(current.y, layer.y, accuracy: 0.000001, file: file, line: line)
            XCTAssertEqual(current.opacity, layer.opacity, accuracy: 0.000001, file: file, line: line)
            if let prev = preceding.layers.first(where: { $0.id == layer.id }), let next = following.layers.first(where: { $0.id == layer.id }) {
                XCTAssertEqual((current.y - prev.y) / epsilon, (next.y - current.y) / epsilon, accuracy: 0.3, file: file, line: line)
                XCTAssertEqual((current.x - prev.x) / epsilon, (next.x - current.x) / epsilon, accuracy: 0.3, file: file, line: line)
            }
        }
    }

    func testSpringRetargetCarriesSignedVelocityThroughItsStagger() {
        let first = PayoutSpringMotion(from: 2, to: 8, at: 1)
        for time in [1.073, 1.37] {
            let x = first.value(at: time), v = first.velocity(at: time)
            let next = PayoutSpringMotion(from: x, to: 1, at: time, velocity: v, delay: 0.015)
            XCTAssertEqual(next.value(at: time), x)
            XCTAssertEqual(next.velocity(at: time), v)
            XCTAssertEqual(next.value(at: time + 0.01), x + v * 0.01, accuracy: 0.000001)
            XCTAssertEqual(next.velocity(at: time + 0.015), v, accuracy: 0.000001)
        }
    }

    func testTargetChangesSettleExactlyWithMeasuredTransitionBounds() {
        var motion = timeline(2063)
        for (index, target) in [278.78, 54.12, 82.63, 96.19, 127.76, 100, 9].enumerated() {
            let at = Double(index * 2 + 1); motion.retarget(target, at: at)
            for step in 0...150 {
                let frame = motion.frame(at: at + Double(step) / 120)
                let width = frame.intrinsicWidth()
                for layer in frame.layers { XCTAssertLessThanOrEqual(abs(layer.x) + layer.advance / 2, width / 2 + 0.000001) }
            }
            let final = motion.frame(at: motion.endTime + 0.01)
            XCTAssertEqual(visible(final), GlyphNumberFormat.currency.string(target))
            XCTAssertEqual(final.value, target)
            XCTAssertTrue(final.layers.allSatisfy { $0.y == 0 && $0.opacity == 1 && $0.kind == .stable })
            XCTAssertEqual(final.intrinsicWidth(), final.layers.reduce(0) { $0 + $1.advance }, accuracy: 0.000001)
        }
    }

    func testRemovingZeroColumnsFadesWithoutLosingVisibleCellsAtRetarget() {
        var motion = timeline(100)
        let before = motion.frame(at: 0)
        motion.retarget(9, at: 1)
        for old in before.layers { XCTAssertNotNil(motion.frame(at: 1).layers.first { $0.id == old.id }) }
        XCTAssertTrue(motion.frame(at: 1.075).layers.contains { $0.slot == "integer:2" && $0.opacity > 0 && $0.opacity < 1 })
        XCTAssertFalse(motion.frame(at: 1.15).layers.contains { $0.slot == "integer:2" })
    }

    func testReducedMotionClearsSameTargetActiveSpringImmediately() {
        var motion = timeline(54.12); motion.retarget(82.63, at: 1)
        motion.retarget(82.63, at: 1.37, reduceMotion: true)
        let frame = motion.frame(at: 1.37)
        XCTAssertEqual(visible(frame), "$82.63"); XCTAssertEqual(frame.value, 82.63)
        XCTAssertEqual(motion.endTime, 1.37)
        XCTAssertTrue(frame.layers.allSatisfy { $0.y == 0 && $0.opacity == 1 && $0.kind == .stable })
    }

    func testNullableInitialMissingValueNeverInventsZero() {
        let motion = NullableGlyphNumberTimeline(value: nil, metrics: metrics)
        let frame = motion.frame(at: 0)
        XCTAssertEqual(frame.text, "—"); XCTAssertNil(frame.value)
        XCTAssertEqual(visible(frame), "—")
    }

    func testNullableRecoveryKeepsItsFadeWhenNewValuesHaveTheSameText() {
        var motion = NullableGlyphNumberTimeline(value: nil, metrics: metrics)
        motion.retarget(10.001, at: 1)
        let original = motion
        for (index, value) in [10.002, 10.003, 10.004].enumerated() {
            let at = 1.03 + Double(index) * 0.04
            motion.retarget(value, at: at)
            let actual = motion.frame(at: at + 0.01), expected = original.frame(at: at + 0.01)
            XCTAssertEqual(actual.value, value)
            XCTAssertEqual(actual.text, "$10")
            XCTAssertEqual(actual.width, expected.width)
            XCTAssertEqual(actual.layers.map(\.id), expected.layers.map(\.id))
            XCTAssertEqual(actual.layers.map(\.opacity), expected.layers.map(\.opacity))
            XCTAssertEqual(motion.endTime, original.endTime)
        }
        let settled = motion.frame(at: original.endTime)
        XCTAssertEqual(visible(settled), "$10")
        XCTAssertEqual(settled.value, 10.004)
        XCTAssertTrue(settled.layers.allSatisfy { $0.opacity == 1 })
    }

    func testNullableValidUnavailableValidKeepsWheelsAndLatestLogicalTruth() {
        var motion = NullableGlyphNumberTimeline(value: 54.12, metrics: metrics)
        motion.retarget(82.63, at: 1)
        let before = motion.frame(at: 1.08)
        motion.retarget(nil, at: 1.08)
        let missing = motion.frame(at: 1.08)
        XCTAssertNil(missing.value); XCTAssertEqual(missing.text, "—")
        for old in before.layers { XCTAssertEqual(missing.layers.first { $0.id == old.id }?.y, old.y) }
        XCTAssertEqual(visible(motion.frame(at: 1.25)), "—")
        motion.retarget(96.19, at: 1.12)
        XCTAssertEqual(motion.frame(at: 1.12).value, 96.19)
        XCTAssertEqual(motion.frame(at: 1.12).text, "$96.19")
        XCTAssertEqual(visible(motion.frame(at: motion.endTime + 0.01)), "$96.19")
        motion.retarget(nil, at: 3, reduceMotion: true)
        XCTAssertEqual(visible(motion.frame(at: 3)), "—")
        XCTAssertNil(motion.frame(at: 3).value)
    }
}
