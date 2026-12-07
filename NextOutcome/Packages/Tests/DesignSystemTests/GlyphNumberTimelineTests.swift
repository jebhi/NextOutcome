import XCTest
import DesignSystem

final class GlyphNumberTimelineTests: XCTestCase {
    private let metrics = GlyphNumberMetrics(digitWidth: 40, lineHeight: 80)
    private func visible(_ frame: GlyphNumberFrame) -> String {
        frame.layers.filter { $0.opacity > 0.99 }.sorted { $0.x < $1.x }.map(\.glyph).joined()
    }

    func testBackspaceKeepsSurvivingDigitIdentityAndLetsDeletedDigitCrossThePayoutRow() {
        var timeline = GlyphNumberTimeline(text: "$1,962", role: .amount, metrics: metrics)
        let original = timeline.frame(at: 0)
        timeline.retarget("$196", at: 1)
        let during = timeline.frame(at: 1.08)
        let deletion = during.layers.first { $0.kind == .deletion }!
        XCTAssertEqual(deletion.glyph, "2")
        XCTAssertGreaterThan(deletion.y, metrics.lineHeight)
        XCTAssertLessThan(deletion.opacity, 1)
        for slot in ["integer:0", "integer:1", "integer:2", "literal:$:0"] {
            let before = original.layers.first { $0.slot == slot }!
            let survivor = during.layers.first { $0.id == before.id }!
            XCTAssertEqual(survivor.y, 0, accuracy: 0.0001)
            XCTAssertEqual(survivor.opacity, 1, accuracy: 0.0001)
        }
        let comma = during.layers.first { $0.glyph == "," }!
        XCTAssertEqual(comma.y, 0)
        XCTAssertLessThan(comma.opacity, 1)
        XCTAssertEqual(visible(timeline.frame(at: 1.3)), "$196")
        timeline.retarget("$19", at: 2)
        let second = timeline.frame(at: 2.08)
        XCTAssertEqual(second.layers.first { $0.kind == .deletion }?.glyph, "6")
        XCTAssertEqual(second.layers.first { $0.glyph == "9" }?.id, original.layers.first { $0.glyph == "9" }?.id)
    }

    func testOnlyChangedTensRollsUpWhileDollarAndUnitsRemainStill() {
        var timeline = GlyphNumberTimeline(text: "$19", role: .amount, metrics: metrics)
        let original = timeline.frame(at: 0)
        timeline.retarget("$29", at: 1)
        let frame = timeline.frame(at: 1.06)
        XCTAssertLessThan(frame.layers.first { $0.glyph == "1" }!.y, 0)
        XCTAssertGreaterThan(frame.layers.first { $0.glyph == "2" }!.y, 0)
        for glyph in ["$", "9"] {
            let layer = frame.layers.first { $0.glyph == glyph }!
            XCTAssertEqual(layer.id, original.layers.first { $0.glyph == glyph }!.id)
            XCTAssertEqual(layer.y, 0)
            XCTAssertEqual(layer.x, original.layers.first { $0.glyph == glyph }!.x)
        }
    }

    func testAllChangedDigitsShareTheSameUpwardClockEvenWhenADigitDecreases() {
        var timeline = GlyphNumberTimeline(text: "$29", role: .amount, metrics: metrics)
        timeline.retarget("$34", at: 1)
        let frame = timeline.frame(at: 1.07)
        let old = frame.layers.filter { ["2", "9"].contains($0.glyph) }
        let new = frame.layers.filter { ["3", "4"].contains($0.glyph) }
        XCTAssertEqual(old.count, 2); XCTAssertEqual(new.count, 2)
        XCTAssertEqual(old[0].y, old[1].y, accuracy: 0.0001)
        XCTAssertEqual(new[0].y, new[1].y, accuracy: 0.0001)
        XCTAssertTrue(old.allSatisfy { $0.y < 0 })
        XCTAssertTrue(new.allSatisfy { $0.y > 0 })
        timeline.retarget("$59", at: 2)
        XCTAssertEqual(visible(timeline.frame(at: 2.3)), "$59")
    }

    func testRapidRetargetStartsEveryVisibleLayerAtItsCurrentPresentation() {
        var timeline = GlyphNumberTimeline(text: "$19", role: .amount, metrics: metrics)
        timeline.retarget("$29", at: 1)
        let before = timeline.frame(at: 1.06)
        timeline.retarget("$34", at: 1.06)
        let after = timeline.frame(at: 1.06)
        for layer in before.layers {
            let continuing = after.layers.first { $0.id == layer.id }!
            XCTAssertEqual(continuing.x, layer.x, accuracy: 0.0001)
            XCTAssertEqual(continuing.y, layer.y, accuracy: 0.0001)
            XCTAssertEqual(continuing.opacity, layer.opacity, accuracy: 0.0001)
        }
    }

    func testReflowFinishesExactlyCenteredWithoutChangingMetrics() {
        var timeline = GlyphNumberTimeline(text: "$1,962", role: .amount, metrics: metrics)
        timeline.retarget("$19", at: 1)
        let frame = timeline.frame(at: 1.3)
        let left = frame.layers.map { $0.x - $0.advance / 2 }.min()!
        let right = frame.layers.map { $0.x + $0.advance / 2 }.max()!
        XCTAssertEqual(left + right, 0, accuracy: 0.0001)
        XCTAssertEqual(right - left, frame.width, accuracy: 0.0001)
        XCTAssertEqual(timeline.metrics, metrics)
    }

    func testPayoutActuallyInterpolatesAndEndsWithoutOldLayersOrPunctuation() {
        var timeline = InterpolatedGlyphNumberTimeline(value: 2063, role: .counter, metrics: metrics, format: .currency)
        timeline.retarget(278.78, at: 1)
        let middle = timeline.frame(at: 1.12)
        XCTAssertGreaterThan(middle.value!, 278.78)
        XCTAssertLessThan(middle.value!, 2063)
        XCTAssertTrue(middle.layers.contains { $0.kind == .roll && $0.y > 0 })
        XCTAssertTrue(middle.layers.contains { $0.kind == .roll && $0.y < 0 })
        let final = timeline.frame(at: 1.4)
        XCTAssertEqual(final.value!, 278.78, accuracy: 0.0001)
        XCTAssertEqual(visible(final), "$278.78")
        XCTAssertTrue(final.layers.allSatisfy { abs($0.y) < 0.0001 && abs($0.opacity - 1) < 0.0001 })
    }

    func testCounterRetargetUsesInterpolatedValueRatherThanPreviousTarget() {
        var timeline = InterpolatedGlyphNumberTimeline(value: 54.12, role: .counter, metrics: metrics, format: .currency)
        timeline.retarget(82.63, at: 1)
        let current = timeline.value(at: 1.1)
        XCTAssertLessThan(current, 82.63)
        timeline.retarget(96.19, at: 1.1)
        XCTAssertEqual(timeline.value(at: 1.1), current, accuracy: 0.0001)
        XCTAssertEqual(visible(timeline.frame(at: 1.5)), "$96.19")
    }

    func testInterpolatingCounterKeepsAtMostTwoReadableLayersPerDigitSlot() {
        var timeline = InterpolatedGlyphNumberTimeline(value: 2063, role: .counter, metrics: metrics, format: .currency)
        timeline.retarget(278.78, at: 1)
        for step in 0...58 {
            let frame = timeline.frame(at: 1 + Double(step) * 0.005)
            let groups = Dictionary(grouping: frame.layers, by: \.slot)
            XCTAssertTrue(groups.values.allSatisfy { $0.count <= 2 }, "counter history must not accumulate visible glyphs")
        }
    }

    func testOddsSamplesWheelPhaseWithoutInventingIntermediateQuoteValues() {
        var timeline = InterpolatedGlyphNumberTimeline(value: 95, role: .odds, metrics: metrics, format: .integer)
        timeline.retarget(33, at: 1)
        XCTAssertEqual(timeline.frame(at: 1.008).text, "33")
        XCTAssertEqual(timeline.frame(at: 1.017).value, 33)
        XCTAssertTrue(timeline.frame(at: 1.017).layers.contains { $0.kind == .roll && $0.y != 0 })
        let end = timeline.endTime
        timeline.retarget(33, at: 2)
        XCTAssertEqual(timeline.endTime, end)
        XCTAssertEqual(visible(timeline.frame(at: 2)), "33")
    }

    func testButtonAmountStarts55MillisecondsAfterTheSameMainValue() {
        var main = GlyphNumberTimeline(text: "$1,962", role: .amount, metrics: metrics)
        var button = GlyphNumberTimeline(text: "$1,962", role: .buttonAmount, metrics: metrics)
        main.retarget("$196", at: 1); button.retarget("$196", at: 1)
        XCTAssertGreaterThan(main.frame(at: 1.04).layers.first { $0.kind == .deletion }!.y, 0)
        XCTAssertEqual(button.frame(at: 1.04).layers.first { $0.kind == .deletion }!.y, 0)
        XCTAssertGreaterThan(button.frame(at: 1.08).layers.first { $0.kind == .deletion }!.y, 0)
        XCTAssertEqual(visible(button.frame(at: 1.3)), "$196")
    }

    func testReduceMotionSnapsBothTextAndActualValueWithoutPhantomLayers() {
        var amount = GlyphNumberTimeline(text: "$1,962", role: .amount, metrics: metrics)
        amount.retarget("$19", at: 1, reduceMotion: true)
        XCTAssertEqual(visible(amount.frame(at: 1)), "$19")
        var payout = InterpolatedGlyphNumberTimeline(value: 2063, role: .counter, metrics: metrics, format: .currency)
        payout.retarget(54.12, at: 1, reduceMotion: true)
        XCTAssertEqual(payout.frame(at: 1).value, 54.12)
        XCTAssertEqual(visible(payout.frame(at: 1)), "$54.12")
    }
}
