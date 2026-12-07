import XCTest
import Foundation
import MarketsDomain
import DesignSystem
@testable import MarketsPresentation

final class PerpetualPreviewSeriesTests: XCTestCase {
    private func point(_ time: TimeInterval, _ price: Double) -> PerpetualMarkPoint {
        .init(date: Date(timeIntervalSince1970: time), price: price)
    }

    func testHourlyRealHistoryAndOnlyOneLatestEndpointDoNotAccumulateDayTicks() {
        let history = (0...24).map { point(Double($0) * 3600, 100 + Double($0)) }
        var preview = PerpetualPreviewSeries()
        preview.setHistory(history)
        for index in 1...10_000 {
            preview.setEndpoint(price: Decimal(200 + index), timestamp: Date(timeIntervalSince1970: 86400 + Double(index)))
        }
        XCTAssertEqual(preview.history, history)
        XCTAssertEqual(preview.samples.count, 26)
        XCTAssertEqual(preview.samples.dropLast().map(\.value), history.map(\.price))
        XCTAssertEqual(preview.samples.last, RealtimeChartSample(timestamp: 96400, value: 10200))
        XCTAssertEqual(preview.endpoint, point(96400, 10200))
    }

    func testDenseRecoveryHistoryKeepsOnlyGenuineHourlyObservationsAndFirstBaseline() {
        let dense = (0...1440).map { point(Double($0) * 60, 100 + Double($0) / 10) }
        var preview = PerpetualPreviewSeries()
        preview.setHistory(dense)
        XCTAssertEqual(preview.history.count, 25)
        XCTAssertEqual(preview.history.first, dense.first)
        XCTAssertTrue(preview.history.allSatisfy { dense.contains($0) })
        XCTAssertEqual(preview.configuration(fillsArea: true).baseline, dense.first?.price)
    }

    func testSameTimestampCorrectionOlderMarksAndInvalidInputsNeverCreateFakePoints() {
        var preview = PerpetualPreviewSeries()
        preview.setHistory([point(0, 100), point(3600, 110), point(7200, 105)])
        preview.setEndpoint(price: 108, timestamp: Date(timeIntervalSince1970: 7200))
        XCTAssertEqual(preview.samples.count, 3)
        XCTAssertEqual(preview.samples.last?.value, 108)
        let before = preview
        preview.setEndpoint(price: 500, timestamp: Date(timeIntervalSince1970: 7000))
        preview.setEndpoint(price: 0, timestamp: Date(timeIntervalSince1970: 8000))
        preview.setEndpoint(price: nil, timestamp: Date(timeIntervalSince1970: 8000))
        preview.setEndpoint(price: 500, timestamp: nil)
        preview.setEndpoint(price: .nan, timestamp: Date(timeIntervalSince1970: 8000))
        XCTAssertEqual(preview, before)
        preview.setEndpoint(price: 112, timestamp: Date(timeIntervalSince1970: 8000))
        XCTAssertEqual(preview.history.last?.price, 105)
        XCTAssertEqual(preview.samples.dropLast().last?.value, 105)
        XCTAssertEqual(preview.samples.last?.value, 112)
    }

    func testUnchangedHistoryRetainsVersionAndFutureHistoryRejectsOlderEndpoint() {
        var preview = PerpetualPreviewSeries()
        let history = [point(3600, 100), point(7200, 110)]
        preview.setHistory(history)
        let version = preview.version
        preview.setHistory(history)
        XCTAssertEqual(preview.version, version)
        preview.setEndpoint(price: 90, timestamp: Date(timeIntervalSince1970: 7000))
        XCTAssertNil(preview.endpoint)
        XCTAssertEqual(preview.samples.last?.value, 110)
        XCTAssertEqual(preview.version, version)
    }

    func testProductionPreviewConfigurationUsesSharedKernelWithNoDriverOrTimeAdvance() {
        var preview = PerpetualPreviewSeries()
        preview.setHistory([point(1000, 100), point(4600, 110), point(8200, 105)])
        preview.setEndpoint(price: 107, timestamp: Date(timeIntervalSince1970: 8300))
        let config = preview.configuration(fillsArea: true)
        XCTAssertFalse(config.isLive)
        XCTAssertEqual(config.window, .fixed(start: 8300 - 86400, end: 8300))
        XCTAssertEqual(config.baseline, 100)
        XCTAssertEqual(config.lineWidth, 2)
        XCTAssertTrue(config.showsArea)
        XCTAssertFalse(config.allowsInspection)
        XCTAssertFalse(config.showsAxes)
        XCTAssertFalse(config.showsEndpointLabels)
        XCTAssertEqual(config.tailTransitionDuration, 0)
        XCTAssertEqual(config.axisTransitionDuration, 0)
        XCTAssertEqual(config.viewportTransitionDuration, 0)
        let model = RealtimeLineChartModel(configuration: config)
        model.layout(width: 222, height: 60)
        model.update(series: [.init(id: "perps", name: "USD", samples: preview.samples, pointsVersion: preview.version)],
            configuration: config, contextID: "perps", time: preview.time, monotonicTime: 0,
            isActive: true, reduceMotion: false)
        let first = model.frame(at: 0), later = model.frame(at: 600)
        XCTAssertEqual(first.driverMode, .stopped)
        XCTAssertEqual(later.driverMode, .stopped)
        XCTAssertEqual(first.mapping.time, later.mapping.time)
        XCTAssertEqual(first.series.first?.bodyVersion, later.series.first?.bodyVersion)
        XCTAssertEqual(first.series.first?.rawLatest, preview.samples.last)
        XCTAssertTrue(first.series.first?.head.isEmpty ?? false)
        XCTAssertFalse(model.clock.isActive)
        XCTAssertEqual(model.clock.displayTime, preview.time)
    }
}
