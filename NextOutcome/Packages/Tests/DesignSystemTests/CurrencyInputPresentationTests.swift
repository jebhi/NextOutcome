import XCTest
import DesignSystem

final class CurrencyInputPresentationTests: XCTestCase {
    private let us = CurrencyInputFormatting(locale: Locale(identifier: "en_US_POSIX"))
    private let metrics = GlyphNumberMetrics(digitWidth: 40, lineHeight: 80, advances: ["$": 30, ".": 15, ",": 15])

    func testPlaceholderIsDistinctFromAnEnteredZeroAndActiveState() {
        let placeholder = us.presentation(input: "", prefix: "$", isActive: false)
        XCTAssertEqual(placeholder.text, "$0"); XCTAssertTrue(placeholder.isPlaceholder); XCTAssertFalse(placeholder.isActive)
        XCTAssertEqual(placeholder.characters.map(\.kind), [.prefix, .placeholder])
        let entered = us.presentation(input: "0", prefix: "$", isActive: true)
        XCTAssertEqual(entered.text, "$0"); XCTAssertFalse(entered.isPlaceholder); XCTAssertTrue(entered.isActive)
        XCTAssertEqual(entered.characters.map(\.kind), [.prefix, .digit])
    }

    func testEditingStateDoesNotSynthesizeOrDiscardFractionDigits() {
        for (input, expected) in [("15", "$15"), ("15.", "$15."), ("15.5", "$15.5"), ("15.50", "$15.50"), ("0.", "$0.")] {
            XCTAssertEqual(us.presentation(input: input, prefix: "$").text, expected)
        }
        XCTAssertEqual(us.presentation(input: "12345.678", prefix: "$", maxDecimals: 2).text, "$12,345.67")
        XCTAssertEqual(us.presentation(input: "12345.678", prefix: "", maxDecimals: 6).text, "12,345.678")
        XCTAssertEqual(us.presentation(input: "12345.678", prefix: "", maxDecimals: 0).text, "12,345")
    }

    func testLocaleSeparatorsAndCharacterKindsArePresentationOnly() {
        let de = CurrencyInputFormatting(locale: Locale(identifier: "de_DE"))
        let result = de.presentation(input: "12345.50", prefix: "$", maxDecimals: 2)
        XCTAssertEqual(result.text, "$12.345,50")
        XCTAssertEqual(result.characters.filter { $0.kind == .decimalSeparator }.map(\.glyph), [","])
        XCTAssertEqual(result.characters.filter { $0.kind == .groupingSeparator }.map(\.glyph), ["."])
        let fr = CurrencyInputFormatting(locale: Locale(identifier: "fr_FR"))
        XCTAssertEqual(fr.presentation(input: "12345.50", prefix: "").text, "12" + fr.groupingSeparator + "345" + fr.decimalSeparator + "50")
    }

    func testLocaleAwareGlyphTimelinePreservesLeadingDigitAndFractionIdentity() throws {
        let de = CurrencyInputFormatting(locale: Locale(identifier: "de_DE"))
        var timeline = GlyphNumberTimeline(text: "$1.234,50", role: .amount, metrics: metrics,
                                          decimalSeparator: de.decimalSeparator, groupingSeparator: de.groupingSeparator)
        let original = timeline.frame(at: 0)
        XCTAssertEqual(try XCTUnwrap(original.layers.first { $0.slot == "fraction:0" }).glyph, "5")
        timeline.retarget("$123,50", at: 1)
        let frame = timeline.frame(at: 1.08)
        for slot in ["integer:0", "integer:1", "integer:2", "fraction:0", "fraction:1"] {
            let old = try XCTUnwrap(original.layers.first { $0.slot == slot })
            XCTAssertNotNil(frame.layers.first { $0.id == old.id })
        }
        XCTAssertEqual(frame.layers.first { $0.kind == .deletion }?.glyph, "4")
    }

    func testInputScalingIncludesPrefixTransitionBoundsAndCursorWithoutChangingDigits() {
        var timeline = GlyphNumberTimeline(text: "$99", role: .amount, metrics: metrics)
        timeline.retarget("$100,000.00", at: 1)
        for time in [1.01, 1.08, 1.2, 1.3] {
            let frame = timeline.frame(at: time)
            let layout = CurrencyInputLayout.resolve(textWidth: frame.intrinsicWidth(), availableWidth: 180, showsCursor: true)
            XCTAssertGreaterThan(layout.scale, 0); XCTAssertLessThanOrEqual(layout.scale, 1)
            XCTAssertLessThanOrEqual(layout.width, 180)
            XCTAssertLessThanOrEqual(layout.cursorX + layout.scale, 180 + 0.000001)
            XCTAssertEqual(frame.text, "$100,000.00")
        }
    }

    func testMainAndSliderFitTheSameInputAtLargeTextRatherThanReserveEightyPoints() {
        let input = us.presentation(input: "100000.50", prefix: "$").text
        let width = input.map { metrics.width(String($0)) }.reduce(0, +)
        let main = CurrencyInputLayout.resolve(textWidth: width, availableWidth: 280, showsCursor: true)
        let slider = CurrencyInputLayout.resolve(textWidth: width, availableWidth: 70, showsCursor: false)
        XCTAssertEqual(main.width, 280, accuracy: 0.000001)
        XCTAssertEqual(slider.width, 70, accuracy: 0.000001)
        XCTAssertLessThan(slider.scale, main.scale)
        XCTAssertEqual(CurrencyInputLayout.resolve(textWidth: 20, availableWidth: 70, showsCursor: false).width, 20)
        XCTAssertEqual(CurrencyInputLayout.resolve(textWidth: width, availableWidth: 0, showsCursor: true).scale, 0)
    }

    func testRapidInsertDeleteAndReduceMotionRetainTheCanonicalTarget() {
        var timeline = GlyphNumberTimeline(text: "$15.", role: .amount, metrics: metrics)
        timeline.retarget("$15.5", at: 1)
        let before = timeline.frame(at: 1.06)
        timeline.retarget("$15.50", at: 1.06)
        let after = timeline.frame(at: 1.06)
        for old in before.layers {
            XCTAssertEqual(after.layers.first { $0.id == old.id }?.x, old.x)
            XCTAssertEqual(after.layers.first { $0.id == old.id }?.y, old.y)
        }
        timeline.retarget("$15.", at: 1.09, reduceMotion: true)
        XCTAssertEqual(timeline.frame(at: 1.09).text, "$15.")
        XCTAssertTrue(timeline.frame(at: 1.09).layers.allSatisfy { $0.y == 0 && $0.opacity == 1 })
    }
}
