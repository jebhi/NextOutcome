import XCTest
@testable import DesignSystem

final class QuoteGlyphNumberTimelineTests: XCTestCase {
    private let metrics = GlyphNumberMetrics(digitWidth: 8, lineHeight: 16,
        advances: [".": 3, ",": 3, "×": 9, "%": 6, "$": 7, "e": 5, "+": 6, "—": 10])
    private func timeline(_ value: Double, format: GlyphNumberFormat = .multiplier) -> InterpolatedGlyphNumberTimeline {
        .init(value: value, role: .odds, metrics: metrics, format: format)
    }
    private func settledText(_ frame: GlyphNumberFrame) -> String {
        frame.layers.sorted { $0.x < $1.x }.map(\.glyph).joined()
    }

    func testFirstFrameHasMeasuredMultiplierAndLiteralWidthRatherThanZero() {
        let frame = timeline(3.03).frame(at: 0)
        XCTAssertEqual(frame.width, 36)
        XCTAssertEqual(frame.intrinsicWidth(), 36)
        XCTAssertEqual(frame.resolvedWidth(explicit: nil), 36)
        XCTAssertEqual(frame.resolvedWidth(explicit: 150), 150)
        XCTAssertEqual(frame.resolvedWidth(explicit: 12), 12, "explicit clipping/layout remains caller-owned")
        for value in [1.0, 5.25, 999.99, 1_000_000, 1e12] {
            let frame = timeline(value).frame(at: 0)
            XCTAssertEqual(settledText(frame), GlyphNumberFormat.multiplier.string(value))
            XCTAssertEqual(frame.intrinsicWidth(), frame.layers.reduce(0) { $0 + $1.advance }, accuracy: 0.000001)
        }
    }

    func testMeasuredTransitionBoundsIncludeInsertedDeletedDecimalsAndSuffixes() {
        for (from, to) in [(2.0, 278.78), (999.99, 1.0), (1.0, 1e12), (1e12, 3.03)] {
            var motion = timeline(from)
            motion.retarget(to, at: 1)
            for step in 0...80 {
                let frame = motion.frame(at: 1 + Double(step) / 400)
                let reserved = frame.resolvedWidth(explicit: nil)
                XCTAssertGreaterThan(reserved, 0)
                for layer in frame.layers {
                    XCTAssertGreaterThanOrEqual(layer.x - layer.advance / 2, -reserved / 2 - 0.000001)
                    XCTAssertLessThanOrEqual(layer.x + layer.advance / 2, reserved / 2 + 0.000001)
                }
            }
            let end = motion.frame(at: 1.3)
            XCTAssertEqual(settledText(end), GlyphNumberFormat.multiplier.string(to))
            XCTAssertEqual(end.intrinsicWidth(), end.width, accuracy: 0.000001)
        }
    }

    func testAmountDeletionStillOverflowsVerticallyWithoutForcingItsOldWidth() {
        var motion = GlyphNumberTimeline(text: "$1,962", role: .amount, metrics: metrics)
        motion.retarget("$19", at: 1)
        let frame = motion.frame(at: 1.08)
        XCTAssertTrue(frame.layers.contains { $0.kind == .deletion && $0.y > metrics.lineHeight })
        XCTAssertLessThan(frame.intrinsicWidth(allowsAmountDeletionOverflow: true), frame.intrinsicWidth())
        XCTAssertEqual(frame.resolvedWidth(explicit: 150, allowsAmountDeletionOverflow: true), 150)
    }

    func testCarryBorrowIntegerInsertionAndDeletionSettleExactly() {
        for (from, to) in [(9.0, 10.0), (99, 100), (100, 99), (10, 9), (0, 100), (100, 0)] {
            var motion = timeline(from, format: .percentage)
            motion.retarget(to, at: 1)
            let mid = motion.frame(at: 1.01)
            XCTAssertEqual(mid.value, to, "the source quote is not an interpolated sample")
            XCTAssertEqual(mid.text, "\(Int(to))%")
            XCTAssertTrue(mid.layers.contains { $0.kind == .roll })
            XCTAssertTrue(mid.layers.filter { $0.glyph == "%" }.allSatisfy { $0.y == 0 && $0.opacity == 1 })
            let end = motion.frame(at: 1.3)
            XCTAssertEqual(settledText(end), "\(Int(to))%")
            XCTAssertTrue(end.layers.allSatisfy { $0.kind == .stable && $0.y == 0 && $0.opacity == 1 })
        }
    }

    func testFractionBorrowAndStablePrefixSuffixKeepTheirIdentityAndNeverRoll() {
        for format in [GlyphNumberFormat.multiplier, .currency] {
            var motion = timeline(10.01, format: format)
            let original = motion.frame(at: 0)
            motion.retarget(9.99, at: 1)
            let middle = motion.frame(at: 1.05)
            for literal in original.layers.filter({ ["$", "×", "."].contains($0.glyph) }) {
                let layer = middle.layers.first { $0.id == literal.id }!
                XCTAssertEqual(layer.y, 0)
                XCTAssertEqual(layer.opacity, 1)
                XCTAssertEqual(layer.kind, .stable)
            }
            XCTAssertEqual(settledText(motion.frame(at: 1.3)), format.string(9.99))
        }
    }

    func testPercentageAndReciprocalRollInOppositeDirectionsOnOneConfiguredClock() throws {
        var percentage = timeline(20, format: .percentage)
        var reciprocal = timeline(5)
        percentage.retarget(40, at: 1)
        reciprocal.retarget(2.5, at: 1)
        XCTAssertEqual(percentage.endTime, reciprocal.endTime, accuracy: 0.000001)
        XCTAssertEqual(percentage.endTime, 1 + GlyphWheelConfiguration.quote.duration, accuracy: 0.000001)
        let up = try XCTUnwrap(percentage.frame(at: 1.025).layers.first { $0.slot == "integer:1" && $0.glyph == "2" })
        let down = try XCTUnwrap(reciprocal.frame(at: 1.025).layers.first { $0.slot == "integer:0" && $0.glyph == "5" })
        XCTAssertLessThan(up.y, 0)
        XCTAssertGreaterThan(down.y, 0)
    }

    func testFrequentReverseRetargetsPreserveVisiblePhaseAndSignedVelocity() {
        var motion = timeline(54.12)
        motion.retarget(82.63, at: 1)
        for (at, target) in [(1.073, 10.12), (1.110, 96.19), (1.155, 55.55), (1.180, 127.76), (1.212, 9.99)] {
            assertContinuous(&motion, at: at, target: target)
        }
        let end = motion.frame(at: motion.endTime + 0.01)
        XCTAssertEqual(settledText(end), "9.99×")
        XCTAssertTrue(end.layers.allSatisfy { $0.kind == .stable && $0.y == 0 && $0.opacity == 1 })
    }

    func testRetargetWhileReboundingCarriesTheNegativeTangentIntoANewUpwardRoll() {
        var motion = timeline(54.12)
        motion.retarget(82.63, at: 1)
        assertContinuous(&motion, at: 1.173, target: 96.19)
        XCTAssertEqual(settledText(motion.frame(at: 1.5)), "96.19×")
    }

    private func assertContinuous(_ motion: inout InterpolatedGlyphNumberTimeline, at: Double, target: Double,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let epsilon = 0.000001
        let before = motion.frame(at: at)
        let preceding = motion.frame(at: at - epsilon)
        motion.retarget(target, at: at)
        let after = motion.frame(at: at)
        let following = motion.frame(at: at + epsilon)
        for layer in before.layers {
            guard let current = after.layers.first(where: { $0.id == layer.id }) else {
                XCTFail("a visible cell disappeared at retarget", file: file, line: line); continue
            }
            XCTAssertEqual(current.x, layer.x, accuracy: 0.000001, file: file, line: line)
            XCTAssertEqual(current.y, layer.y, accuracy: 0.000001, file: file, line: line)
            XCTAssertEqual(current.opacity, layer.opacity, accuracy: 0.000001, file: file, line: line)
            if let prev = preceding.layers.first(where: { $0.id == layer.id }),
               let next = following.layers.first(where: { $0.id == layer.id }) {
                XCTAssertEqual((current.y - prev.y) / epsilon, (next.y - current.y) / epsilon, accuracy: 0.3, file: file, line: line)
                XCTAssertEqual((current.x - prev.x) / epsilon, (next.x - current.x) / epsilon, accuracy: 0.3, file: file, line: line)
            }
        }
    }

    func testInsertedNumericColumnsHaveFullSpacingAndDecimalRunIsBeforeTimesSuffix() {
        var carry = timeline(9)
        carry.retarget(10, at: 1)
        for milliseconds in [10, 40, 80, 140, 180] {
            let frame = carry.frame(at: 1 + Double(milliseconds) / 1000)
            let units = frame.layers.first { $0.slot == "integer:0" }!
            let tens = frame.layers.first { $0.slot == "integer:1" }!
            XCTAssertEqual(units.x - tens.x, metrics.digitWidth, accuracy: 0.000001)
        }
        var decimal = timeline(2)
        decimal.retarget(3.03, at: 1)
        decimal.retarget(3.04, at: 1.10)
        let frame = decimal.frame(at: 1.18)
        let units = frame.layers.first { $0.slot == "integer:0" }!
        let point = frame.layers.first { $0.glyph == "." }!
        let fraction = frame.layers.first { $0.slot == "fraction:0" }!
        let suffix = frame.layers.first { $0.glyph == "×" }!
        XCTAssertEqual(point.x - units.x, (metrics.digitWidth + metrics.width(".")) / 2, accuracy: 0.000001)
        XCTAssertEqual(fraction.x - point.x, (metrics.digitWidth + metrics.width(".")) / 2, accuracy: 0.000001)
        XCTAssertLessThan(fraction.x, suffix.x)
        XCTAssertGreaterThan(point.opacity, 0, "frequent retargeting cannot perpetually defer inserted decimals")
    }

    func testOnlyNeighboringDigitCellsAreVisibleWithoutPerFrameRetargeting() {
        for rate in [30, 60, 120, 240] {
            var motion = timeline(95.01)
            motion.retarget(33.99, at: 1)
            for step in 0...rate {
                let frame = motion.frame(at: 1 + Double(step) / Double(rate))
                let groups = Dictionary(grouping: frame.layers, by: \.slot)
                XCTAssertTrue(groups.values.allSatisfy { $0.count <= 2 })
                for group in groups.values where group.count == 2 && group[0].kind == .roll {
                    XCTAssertEqual(abs(group[0].y - group[1].y), metrics.lineHeight, accuracy: 0.000001)
                }
            }
        }
    }

    func testLargeProbabilityChangesRollThroughFullDigitTurns() {
        for format in [GlyphNumberFormat.percentage, .probability] {
            let scale = format == .probability ? 100.0 : 1.0
            var motion = timeline(86 / scale, format: format)
            motion.retarget(65 / scale, at: 1)
            var seenUnits = Set<String>()
            for step in 0...240 {
                let frame = motion.frame(at: 1 + Double(step) / 1200)
                seenUnits.formUnion(frame.layers.filter { $0.slot == "integer:0" }.map(\.glyph))
                XCTAssertTrue(frame.layers.filter { $0.glyph == "%" }.allSatisfy { $0.y == 0 })
            }
            XCTAssertEqual(seenUnits.count, 10)
            XCTAssertEqual(settledText(motion.frame(at: motion.endTime)), "65%")
        }
        var motion = timeline(20, format: .percentage)
        motion.retarget(40, at: 1)
        XCTAssertTrue(motion.frame(at: 1.04).layers.contains { $0.slot == "integer:0" && $0.kind == .roll })
    }

    func testReduceMotionCleansActiveWheelsEvenWhenTheTargetHasNotChanged() {
        var motion = timeline(99.99)
        motion.retarget(1, at: 1)
        XCTAssertTrue(motion.frame(at: 1.05).layers.contains { $0.kind == .roll })
        motion.retarget(1, at: 1.05, reduceMotion: true)
        let frame = motion.frame(at: 1.05)
        XCTAssertEqual(settledText(frame), "1.00×")
        XCTAssertEqual(frame.value, 1)
        XCTAssertEqual(motion.endTime, 1.05)
        XCTAssertTrue(frame.layers.allSatisfy { $0.kind == .stable && $0.y == 0 && $0.opacity == 1 })
    }

    func testSameFormattedQuotePreservesMotionAndLatestRawValue() {
        let cases: [(GlyphNumberFormat, Double, [Double], String)] = [
            (.multiplier, 9.99, [10.001, 10.002, 10.003], "10.00×"),
            (.probability, 0.09, [0.101, 0.102, 0.103], "10%")
        ]
        for (format, initial, values, text) in cases {
            var motion = timeline(initial, format: format)
            motion.retarget(values[0], at: 1)
            let original = motion
            for (index, value) in values.dropFirst().enumerated() {
                let at = 1.03 + Double(index) * 0.04
                motion.retarget(value, at: at)
                XCTAssertEqual(motion.endTime, original.endTime)
                for sample in [at, at + 0.03, original.endTime] {
                    let actual = motion.frame(at: sample), expected = original.frame(at: sample)
                    XCTAssertEqual(actual.value, value)
                    XCTAssertEqual(actual.text, text)
                    XCTAssertEqual(actual.width, expected.width)
                    XCTAssertEqual(actual.layers.map(\.id), expected.layers.map(\.id))
                    XCTAssertEqual(actual.layers.map(\.x), expected.layers.map(\.x))
                    XCTAssertEqual(actual.layers.map(\.y), expected.layers.map(\.y))
                    XCTAssertEqual(actual.layers.map(\.opacity), expected.layers.map(\.opacity))
                }
            }
            motion.retarget(values[0], at: original.endTime + 1)
            XCTAssertEqual(motion.endTime, original.endTime)
            XCTAssertEqual(motion.frame(at: original.endTime + 1).value, values[0])
        }
    }

    func testReduceMotionSettlesDifferentRawQuoteWithUnchangedText() {
        var motion = timeline(9.99)
        motion.retarget(10.001, at: 1)
        motion.retarget(10.002, at: 1.05, reduceMotion: true)
        let frame = motion.frame(at: 1.05)
        XCTAssertEqual(frame.value, 10.002)
        XCTAssertEqual(frame.text, "10.00×")
        XCTAssertEqual(motion.endTime, 1.05)
        XCTAssertTrue(frame.layers.allSatisfy { $0.kind == .stable && $0.y == 0 && $0.opacity == 1 })
    }

    func testProbabilitySpringRetargetPreservesVisiblePositionsAndSettlesWithoutFade() {
        var motion = timeline(0.86, format: .probability)
        motion.retarget(0.65, at: 1)
        let before = motion.frame(at: 1.07)
        motion.retarget(0.93, at: 1.07)
        let after = motion.frame(at: 1.07)
        for layer in before.layers where layer.slot.hasPrefix("integer:") {
            let retained = after.layers.first { $0.id == layer.id }
            XCTAssertNotNil(retained)
            XCTAssertEqual(retained?.y ?? .nan, layer.y, accuracy: 0.000001)
        }
        XCTAssertTrue(after.layers.allSatisfy { $0.opacity == 1 })
        let settled = motion.frame(at: motion.endTime)
        XCTAssertEqual(settledText(settled), "93%")
        XCTAssertTrue(settled.layers.allSatisfy { $0.y == 0 && $0.opacity == 1 })
        motion.retarget(0.2, at: motion.endTime + 1, reduceMotion: true)
        XCTAssertEqual(settledText(motion.frame(at: motion.endTime)), "20%")
    }

    func testSharedQuoteSamplerWaitsForPhysicalProbabilitySpringAndIgnoresOldEpochs() {
        var probability = timeline(0.86, format: .probability)
        var multiplier = timeline(1 / 0.86)
        probability.retarget(0.65, at: 1)
        multiplier.retarget(1 / 0.65, at: 1)
        XCTAssertGreaterThan(probability.endTime, 1 + GlyphWheelConfiguration.quote.duration)
        var deadline = GlyphNumberSamplingDeadline(epoch: 1, endTime: multiplier.endTime)
        deadline.include(.init(epoch: 1, endTime: probability.endTime))
        XCTAssertEqual(deadline.endTime, probability.endTime)
        let settled = probability.frame(at: deadline.endTime)
        XCTAssertTrue(settled.layers.allSatisfy { $0.y == 0 })
        XCTAssertEqual(settledText(settled), "65%")
        probability.retarget(0.91, at: 1.08)
        deadline.include(.init(epoch: 1.08, endTime: probability.endTime))
        let current = deadline
        deadline.include(.init(epoch: 1, endTime: 99))
        XCTAssertEqual(deadline, current)
        deadline.include(.init(epoch: 1.08, endTime: 1.28))
        XCTAssertEqual(deadline, current)
    }

    func testNullableProbabilitySuppliesDeadlineAcrossQuoteGapsAndRestoration() {
        var motion = NullableGlyphNumberTimeline(value: 0.86, role: .odds, metrics: metrics, format: .probability)
        motion.retarget(0.65, at: 1)
        motion.retarget(nil, at: 1.08)
        let missingDeadline = GlyphNumberSamplingDeadline(epoch: 1.08, endTime: motion.endTime)
        XCTAssertGreaterThanOrEqual(missingDeadline.endTime, missingDeadline.epoch)
        let missing = motion.frame(at: missingDeadline.endTime)
        XCTAssertEqual(missing.text, "\u{2014}")
        XCTAssertEqual(settledText(missing), "\u{2014}")
        motion.retarget(0.93, at: missingDeadline.endTime + 1)
        let restored = motion.frame(at: motion.endTime)
        XCTAssertEqual(restored.text, "93%")
        XCTAssertEqual(settledText(restored), "93%")
        XCTAssertTrue(restored.layers.allSatisfy { $0.y == 0 && $0.opacity == 1 })
    }

}
