import XCTest
import DesignSystem
@testable import OrderbookPresentation

final class NativeAssetPriceChartPresentationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1000)

    private func configuration(duration: TimeInterval = 300, liveDuration: TimeInterval? = 60) -> RealtimeChartConfiguration {
        NativeAssetPriceChartPresentation.configuration(
            start: start, end: start.addingTimeInterval(duration), liveDuration: liveDuration,
            isLive: true, baseline: 61_314.89, baselineLabel: "Target")
    }

    func testFiveMinuteLiveCanvasKeepsItsNativeRealtimeContract() {
        let configuration = configuration()
        XCTAssertFalse(configuration.showsTimeLabels)
        XCTAssertFalse(configuration.showsInspectionReadout)
        XCTAssertEqual(configuration.verticalPadding, 34)
        XCTAssertEqual(configuration.axis, .spotPriceUSD)
        XCTAssertEqual(configuration.window, .rolling(duration: 60))
        XCTAssertEqual(configuration.lineStyle, .spotPriceSpline)
        XCTAssertEqual(configuration.plotWidthFraction, 0.8)
        XCTAssertTrue(configuration.showsEndpointEffects)
        XCTAssertTrue(configuration.continuousLiveUpdates)
        XCTAssertTrue(configuration.allowsInspection)
    }

    func testWholeFiveMinuteRoundUsesTheSameCanvasWithoutChangingItsWindow() {
        let configuration = configuration(liveDuration: nil)
        XCTAssertFalse(configuration.showsTimeLabels)
        XCTAssertFalse(configuration.showsInspectionReadout)
        XCTAssertEqual(configuration.verticalPadding, 34)
        XCTAssertEqual(configuration.window, .since(start: 1000))
        XCTAssertEqual(configuration.lineStyle, .smooth)
        XCTAssertEqual(configuration.liveEnd, 1300)
    }

    func testLongerRoundsRetainTheirExistingPresentation() {
        let original = CryptoRealtimeChartProjection.priceConfiguration(
            start: start, end: start.addingTimeInterval(900), liveDuration: 60,
            isLive: true, baseline: 61_314.89, baselineLabel: "Target")
        XCTAssertEqual(configuration(duration: 900), original)
    }

    func testCanvasRetainsAdaptiveUsdTicksAndTheRealTailAtTheRightPlotEdge() throws {
        let configuration = configuration()
        let samples: [RealtimeChartSample] = [
            .init(timestamp: 957, value: 61_307),
            .init(timestamp: 976, value: 61_291),
            .init(timestamp: 1016, value: 61_284.92)
        ]
        let model = RealtimeLineChartModel(configuration: configuration)
        let width = 402 * (try XCTUnwrap(configuration.plotWidthFraction))
        model.layout(width: width, height: 300)
        model.update(series: [.init(id: "btc", name: "USD", samples: samples)],
                     configuration: configuration, contextID: "btc-five-minute",
                     time: 1016, monotonicTime: 0)
        let frame = model.frame(at: 0)
        let tail = try XCTUnwrap(frame.series.first?.visualTail)
        XCTAssertEqual(frame.series.first?.rawLatest, samples.last)
        XCTAssertEqual(tail.value, 61_284.92)
        XCTAssertEqual(frame.mapping.project(tail).x, width, accuracy: 0.000001)
        XCTAssertGreaterThan(frame.mapping.axis.lower, 0)
        XCTAssertLessThanOrEqual(frame.mapping.axis.lower, 61_284.92)
        XCTAssertGreaterThanOrEqual(frame.mapping.axis.upper, 61_307)
        XCTAssertLessThan(frame.mapping.axis.upper, 61_314.89)
        XCTAssertGreaterThanOrEqual(frame.ticks.count, 3)
        XCTAssertEqual(Set(frame.ticks.map(\.value)).count, frame.ticks.count)
        XCTAssertTrue(frame.ticks.allSatisfy { $0.precision == 0 })
    }

    func testNewQuoteKeepsTheLiveEndpointPinnedWhileItsPriceEases() throws {
        let configuration = configuration()
        var samples: [RealtimeChartSample] = [
            .init(timestamp: 1000, value: 61_307),
            .init(timestamp: 1016, value: 61_284.92)
        ]
        let model = RealtimeLineChartModel(configuration: configuration)
        model.layout(width: 320, height: 300)
        model.update(series: [.init(id: "btc", name: "USD", samples: samples)],
                     configuration: configuration, contextID: "btc-five-minute",
                     time: 1016, monotonicTime: 0)
        _ = model.frame(at: 0)
        samples.append(.init(timestamp: 1016.1, value: 61_290))
        model.update(series: [.init(id: "btc", name: "USD", samples: samples)],
                     configuration: configuration, contextID: "btc-five-minute",
                     time: 1016.1, monotonicTime: 0.1)
        let frame = model.frame(at: 0.16)
        let tail = try XCTUnwrap(frame.series.first?.visualTail)
        let endpoint = try XCTUnwrap(frame.series.first?.head.last)
        XCTAssertEqual(frame.series.first?.rawLatest, samples.last)
        XCTAssertGreaterThan(tail.value, 61_284.92)
        XCTAssertLessThan(tail.value, 61_290)
        XCTAssertEqual(endpoint.x, 320, accuracy: 0.000001)
    }
}
