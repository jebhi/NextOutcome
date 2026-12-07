#if canImport(UIKit) && canImport(SwiftUI)
import XCTest
import SwiftUI
import UIKit
@testable import DesignSystem

/// No network, launch arguments or simulator requirement to author these fixtures.
/// They execute the real SwiftUI renderer on an iOS test host, not a width-only mock.
@MainActor
final class QuoteLayoutFixtureTests: XCTestCase {
    func testMultiplierFirstDrawHasInkAndActualIntrinsicWidthIncludingTimesAndDecimal() throws {
        for value in [1.0, 3.03, 278.78, 999.99, 1e12] {
            let text = GlyphNumberFormat.multiplier.string(value)
            let image = try render(GlyphMotionNumber(number: value, pointSize: 16, role: .odds, format: .multiplier)
                .foregroundStyle(.black).padding(4).background(.white))
            let font = UIFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
            let expected = text.map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.reduce(0, +)
            XCTAssertEqual(image.size.width, expected + 8, accuracy: 1)
            XCTAssertGreaterThan(try darkInkCount(image), 20, "valid multiplier must actually paint on its first draw")
        }
    }

    func testPercentageFirstDrawIsIndependentlyVisibleAtBothEndpointsAndCarryBoundaries() throws {
        for value in [0.0, 9, 10, 99, 100] {
            let image = try render(GlyphMotionNumber(number: value, pointSize: 16, role: .odds, format: .percentage)
                .foregroundStyle(.black).padding(4).background(.white))
            let expected = GlyphMotionNumber.measuredWidth(text: "\(Int(value))%", pointSize: 16)
            XCTAssertEqual(image.size.width, expected + 8, accuracy: 1)
            XCTAssertGreaterThan(try darkInkCount(image), 20, "percentage has its own paint/layout assertion")
        }
    }

    func testExplicitAmountWidthAndReadOnlyVersusPurchaseSurfaceArePreserved() throws {
        let amount = try render(GlyphMotionNumber(number: 278.78, pointSize: 20, role: .payout, width: 150)
            .foregroundStyle(.black).background(.white))
        XCTAssertEqual(amount.size.width, 150, accuracy: 1)
        let readOnly = try render(ProbabilityButton(0.33).padding(4).background(.white))
        let key = try render(ProbabilityButton(0.33, action: {}).padding(4).background(.white))
        XCTAssertEqual(key.size.width, readOnly.size.width, accuracy: 1)
        XCTAssertEqual(key.size.height, readOnly.size.height, accuracy: 1)
        XCTAssertEqual(key.size.width, ProbabilityKeyGeometry.multiplierWidth + ProbabilityKeyGeometry.quoteSpacing + ProbabilityKeyGeometry.minimumWidth + 8, accuracy: 1)
    }

    func testRawProbabilityPrecisionHasActualIntrinsicWidthIncludingEndpointGuardGlyphs() throws {
        for probability in [0.004, 0.996, 0.123456, 0.000000001, 0.999999999] {
            let text = PredictionProbabilityQuote(probability).percentText
            let image = try render(GlyphMotionNumber(number: probability, pointSize: 16, weight: .bold,
                role: .odds, format: .probability).foregroundStyle(.black).padding(4).background(.white))
            let expected = GlyphMotionNumber.measuredWidth(text: text, pointSize: 16, weight: .bold)
            XCTAssertEqual(image.size.width, expected + 8, accuracy: 1)
            XCTAssertGreaterThan(try darkInkCount(image), 20)
        }
    }

    func testNullablePayoutMissingAndLongValidValuesHaveMeasuredInkWithoutFixedWidth() throws {
        let values: [Decimal?] = [nil, 54.12, 2063, Decimal(string: "100000.50")]
        for value in values {
            let text = value.map { GlyphNumberFormat.currency.string(NSDecimalNumber(decimal: $0).doubleValue) } ?? "—"
            let image = try render(GlyphMotionNumber(value: value, pointSize: 32, alignment: .leading)
                .foregroundStyle(.black).padding(4).background(.white))
            XCTAssertEqual(image.size.width, GlyphMotionNumber.measuredWidth(text: text, pointSize: 32) + 8, accuracy: 1)
            XCTAssertGreaterThan(try darkInkCount(image), 10)
        }
    }

    func testCurrencyInputAndSliderCopyFitNarrowContainersAtLargePointSizes() throws {
        for width in [CGFloat(180), 280] {
            for input in ["", "15.", "15.5", "15.50", "100000.50"] {
                let main = try render(CurrencyInputNumber(input: input, pointSize: 110, expands: true)
                    .frame(width: width).padding(4).background(.white))
                XCTAssertEqual(main.size.width, width + 8, accuracy: 1)
                XCTAssertGreaterThan(try darkInkCount(main), 10)
                let copy = try render(CurrencyInputNumber(input: input, pointSize: 26, showsCursor: false,
                    maximumWidth: 70, role: .buttonAmount).padding(4).background(.white))
                XCTAssertLessThanOrEqual(copy.size.width, 78)
                XCTAssertGreaterThan(try darkInkCount(copy), 10)
            }
        }
    }

    func testQuoteFixturesRemainReadableInLightDarkAndLargeType() throws {
        for scheme in [ColorScheme.light, .dark] {
            for type in [DynamicTypeSize.small, .large, .accessibility1] {
                let fixture = VStack(alignment: .leading, spacing: 12) {
                    ProbabilityQuoteColumns(price: 0.09, onSelect: {})
                    ProbabilityQuoteColumns(price: 0.10, onSelect: {})
                    ProbabilityQuoteColumns(price: 0.99, onSelect: {})
                    ProbabilityQuoteColumns(price: 1)
                    ProbabilityQuoteColumns(price: 0)
                    ProbabilityQuoteColumns(price: nil)
                    ProbabilityQuoteColumns(price: Decimal.nan)
                    ProbabilityQuoteColumns(price: Decimal(string: "0.000000001"))
                    PreviewProbabilityBar(fraction: 0.33).frame(width: 220)
                    PreviewProbabilityBar(fraction: nil).frame(width: 220)
                }
                .padding(16).background(DSColor.background)
                .environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, type)
                let image = try render(fixture)
                XCTAssertGreaterThan(image.size.width, 220)
                XCTAssertGreaterThan(image.size.height, 250)
                let attachment = XCTAttachment(image: image)
                attachment.name = "quotes-\(scheme)-\(type)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    func testQuoteColumnWidthsStayAlignedAcrossProbabilityAndMultiplierChanges() throws {
        let values: [Double?] = [nil, 0, 0.004, 0.09, 0.1, 0.99, 0.996, 1]
        let expected = ProbabilityKeyGeometry.multiplierWidth + ProbabilityKeyGeometry.quoteSpacing + ProbabilityKeyGeometry.minimumWidth
        for value in values {
            let image = try render(ProbabilityButton(value).background(.white))
            XCTAssertEqual(image.size.width, expected, accuracy: 1)
        }
    }

    func testExplicitSolidQuoteHasSaturatedFaceWhiteTextAndDarkerLip() throws {
        let image = try render(ProbabilityButton(0.5, solidColor: .red, showsMultiplier: false))
        XCTAssertEqual(image.size.width, ProbabilityKeyGeometry.minimumWidth, accuracy: 1)
        XCTAssertEqual(image.size.height, ProbabilityKeyGeometry.minimumHeight + ProbabilityKeyGeometry.lip, accuracy: 1)
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: cgImage.width, height: cgImage.height,
                bitsPerComponent: 8, bytesPerRow: cgImage.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
        }
        let saturatedPixels = stride(from: 0, to: pixels.count, by: 4).filter {
            pixels[$0] > 200 && pixels[$0 + 1] < 60 && pixels[$0 + 2] < 60 && pixels[$0 + 3] > 240
        }.count
        let whiteTextPixels = stride(from: 0, to: pixels.count, by: 4).filter {
            pixels[$0] > 240 && pixels[$0 + 1] > 240 && pixels[$0 + 2] > 240 && pixels[$0 + 3] > 240
        }.count
        let darkerLipPixels = stride(from: 0, to: pixels.count, by: 4).filter {
            pixels[$0] > 100 && pixels[$0] < 240 && pixels[$0 + 1] < 60 && pixels[$0 + 2] < 60 && pixels[$0 + 3] > 240
        }.count
        XCTAssertGreaterThan(saturatedPixels, 1000)
        XCTAssertGreaterThan(whiteTextPixels, 20)
        XCTAssertGreaterThan(darkerLipPixels, 80)
    }

    private func render<Content: View>(_ content: Content) throws -> UIImage {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        return try XCTUnwrap(renderer.uiImage)
    }

    private func darkInkCount(_ image: UIImage) throws -> Int {
        let image = try XCTUnwrap(image.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        }
        return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] < 180 && pixels[$0 + 1] < 180 && pixels[$0 + 2] < 180 }.count
    }
}
#endif
