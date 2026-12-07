import Foundation
import XCTest
import DesignSystem

final class PredictionProbabilityQuoteTests: XCTestCase {
    func testMultiplierAlwaysUsesTwoFractionDigits() {
        XCTAssertEqual(GlyphNumberFormat.multiplier.string(1), "1.00\u{00D7}")
        XCTAssertEqual(GlyphNumberFormat.multiplier.string(2.5), "2.50\u{00D7}")
        XCTAssertEqual(GlyphNumberFormat.multiplier.string(2.567), "2.57\u{00D7}")
    }
    func testReturnMultiplierIncludesTheOriginalStake() {
        let even = PredictionProbabilityQuote(0.5)
        XCTAssertEqual(even.totalPayoutMultiplier, 2)
        XCTAssertEqual(even.multiplierText, "2.00×")
        XCTAssertEqual(even.percentText, "50%")
        let third = PredictionProbabilityQuote(0.33)
        XCTAssertEqual(third.totalPayoutMultiplier ?? 0, 3.030303, accuracy: 0.000001)
        XCTAssertEqual(third.multiplierText, "3.03×")
        XCTAssertEqual(third.percentText, "33%")
    }

    func testZeroAndCertainProbabilityKeepTheirCorrectEndpoints() {
        let zero = PredictionProbabilityQuote(0)
        XCTAssertEqual(zero.percentText, "0%")
        XCTAssertNil(zero.totalPayoutMultiplier)
        XCTAssertEqual(zero.multiplierText, "—")
        let certain = PredictionProbabilityQuote(1)
        XCTAssertEqual(certain.percentText, "100%")
        XCTAssertEqual(certain.multiplierText, "1.00×")
    }

    func testInvalidQuotesStayUnavailableForDisplayAndAccessibility() {
        let invalid: [Double?] = [nil, Double.nan, Double.infinity, -Double.infinity, -0.01, 1.01]
        for value in invalid {
            let quote = PredictionProbabilityQuote(value)
            XCTAssertNil(quote.probability)
            XCTAssertNil(quote.totalPayoutMultiplier)
            XCTAssertEqual(quote.percentText, "—")
            XCTAssertEqual(quote.multiplierText, "—")
            XCTAssertFalse(quote.accessibilityValue.contains("NaN"))
            XCTAssertFalse(quote.accessibilityValue.contains("∞"))
        }
    }

    func testDecimalQuotesDistinguishAnUnknownPriceFromZero() {
        XCTAssertEqual(PredictionProbabilityQuote(price: Decimal(string: "0.5")).multiplierText, "2.00×")
        XCTAssertEqual(PredictionProbabilityQuote(price: 0).percentText, "0%")
        XCTAssertEqual(PredictionProbabilityQuote(price: nil).percentText, "—")
        XCTAssertEqual(PredictionProbabilityQuote(price: Decimal.nan).percentText, "—")
    }

    func testWholePercentDisplayPreservesRawQuotePrecision() {
        for (price, expected) in [(0.004, "1%"), (0.996, "99%"), (0.123456, "12%"), (0.1234, "12%"), (0.126, "13%"), (0.69, "69%"), (0.01, "1%"), (0.99, "99%"), (0.00006, "1%"), (0.99994, "99%")] {
            let quote = PredictionProbabilityQuote(price)
            XCTAssertEqual(quote.probability, price)
            XCTAssertEqual(quote.percentText, expected)
            XCTAssertTrue(quote.accessibilityValue.contains(expected + " probability"))
            XCTAssertEqual(GlyphNumberFormat.probability.string(price), expected)
        }
    }

    func testPercentageFormatterUsesWholeNumbersForSignedAndUnsignedValues() {
        XCTAssertEqual(GlyphNumberFormat.percentage.string(12.35), "12%")
        XCTAssertEqual(GlyphNumberFormat.percentage.string(12.6), "13%")
        XCTAssertEqual(GlyphNumberFormat.percentage.string(-12.35), "-12%")
    }

    func testRoundedTinyAndNearOneValuesCannotImpersonateExactEndpoints() {
        for price in [Double.leastNonzeroMagnitude, 0.000000001, 0.000049] {
            XCTAssertEqual(PredictionProbabilityQuote(price).percentText, "1%")
        }
        for price in [Double(1).nextDown, 0.999999999, 0.99996] {
            XCTAssertEqual(PredictionProbabilityQuote(price).percentText, "99%")
        }
        XCTAssertEqual(PredictionProbabilityQuote(0).percentText, "0%")
        XCTAssertEqual(PredictionProbabilityQuote(1).percentText, "100%")
        XCTAssertEqual(PredictionProbabilityQuote(0.004).totalPayoutMultiplier, 250)
        XCTAssertEqual(PredictionProbabilityQuote(0.996).totalPayoutMultiplier!, 1 / 0.996, accuracy: 0.000000001)
    }

    func testProbabilityGlyphTargetsAndMeasuredBoundsMatchVisibleAndAccessibleFormatter() {
        let metrics = GlyphNumberMetrics(digitWidth: 8, lineHeight: 16)
        var timeline = InterpolatedGlyphNumberTimeline(value: 0.004, role: .odds, metrics: metrics, format: .probability)
        let narrow = timeline.frame(at: 0)
        XCTAssertLessThan(narrow.width, GlyphNumberFormat.probability.string(1).map { metrics.width(String($0)) }.reduce(0, +))
        for (index, price) in [0.996, 0.999999999, 1, 0.000000001, 0, 0.12345].enumerated() {
            let time = Double(index + 1)
            timeline.retarget(price, at: time)
            let frame = timeline.frame(at: time + 0.1)
            XCTAssertEqual(frame.value, price)
            XCTAssertEqual(frame.text, PredictionProbabilityQuote(price).percentText)
            for layer in frame.layers { XCTAssertLessThanOrEqual(abs(layer.x) + layer.advance / 2, frame.intrinsicWidth() / 2 + 0.000001) }
            let end = timeline.frame(at: timeline.endTime + 0.000001)
            XCTAssertEqual(end.layers.sorted { $0.x < $1.x }.map(\.glyph).joined(), PredictionProbabilityQuote(price).percentText)
        }
    }

    func testReciprocalOverflowDoesNotInventAFiniteReturn() {
        let quote = PredictionProbabilityQuote(Double.leastNonzeroMagnitude)
        XCTAssertNotNil(quote.probability)
        XCTAssertNil(quote.totalPayoutMultiplier)
        XCTAssertEqual(quote.multiplierText, "—")
        XCTAssertFalse(quote.accessibilityValue.contains("∞"))
    }

    func testMultiplierRetargetsItsWheelWithoutInterpolatingTheQuotedReturn() {
        let metrics = GlyphNumberMetrics(digitWidth: 8, lineHeight: 16)
        var timeline = InterpolatedGlyphNumberTimeline(value: 2, role: .odds, metrics: metrics, format: .multiplier)
        timeline.retarget(3.03, at: 1)
        let middle = timeline.frame(at: 1.08)
        XCTAssertEqual(middle.value, 3.03)
        XCTAssertEqual(middle.text, "3.03×")
        XCTAssertTrue(middle.layers.contains { $0.kind == .roll && abs($0.y) > 0 })
        XCTAssertTrue(middle.layers.filter { $0.glyph == "×" }.allSatisfy { $0.y == 0 })
        timeline.retarget(5, at: 1.08)
        XCTAssertEqual(timeline.value(at: 1.08), 5)
        let final = timeline.frame(at: 1.4)
        XCTAssertEqual(final.value, 5)
        let visible = final.layers.filter { $0.opacity > 0.99 }.sorted { $0.x < $1.x }.map(\.glyph).joined()
        XCTAssertEqual(visible, "5.00×")
        XCTAssertTrue(final.layers.allSatisfy { abs($0.y) < 0.0001 && abs($0.opacity - 1) < 0.0001 })
    }
}
