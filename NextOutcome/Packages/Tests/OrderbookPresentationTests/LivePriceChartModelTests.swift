import XCTest
import OrderbookDomain
@testable import OrderbookPresentation

final class LivePriceChartModelTests: XCTestCase {
    func testRollingRangeAndWholeRoundUseDifferentDomains() {
        let start = Date(timeIntervalSince1970: 0), end = Date(timeIntervalSince1970: 300), latest = Date(timeIntervalSince1970: 250)
        let live = LivePriceTimeDomain.range(start: start, end: end, latest: latest, liveDuration: 60)
        let round = LivePriceTimeDomain.range(start: start, end: end, latest: latest, liveDuration: nil)
        XCTAssertEqual(live.lowerBound.timeIntervalSince1970, 190)
        XCTAssertEqual(live.upperBound.timeIntervalSince1970, 250)
        XCTAssertEqual(round, start...end)
        XCTAssertFalse(CryptoChartRange.window.isHistory)
        XCTAssertTrue(CryptoChartRange.oneHour.isHistory)
    }
    func testAxisExpandsImmediatelyButWaitsBeforeShrinking() {
        var scale = LivePriceChartScale()
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(scale.absorb(prices: [100, 120], target: 110, now: now))
        let initial = scale.domain
        XCTAssertFalse(scale.absorb(prices: [109, 111], target: 110, now: now))
        XCTAssertFalse(scale.absorb(prices: [109, 111], target: 110, now: now.addingTimeInterval(1)))
        XCTAssertEqual(scale.domain, initial)
        XCTAssertTrue(scale.absorb(prices: [109, 111], target: 110, now: now.addingTimeInterval(3)))
        XCTAssertTrue(scale.domain!.contains(109))
        XCTAssertTrue(scale.domain!.contains(111))
        XCTAssertTrue(scale.absorb(prices: [130], target: 110, now: now.addingTimeInterval(4)))
        XCTAssertTrue(scale.domain!.contains(130))
    }
    func testEmptyOrInvalidPricesDoNotCreateAFakeAxis() {
        var scale = LivePriceChartScale()
        XCTAssertFalse(scale.absorb(prices: [.nan, .infinity, -1, 0], target: nil, now: Date()))
        XCTAssertNil(scale.domain)
    }
    func testSamplingPreservesActualExtremeAndEndpointSamples() {
        let points = (0..<2000).map { index in
            CryptoSpotPricePoint(date: Date(timeIntervalSince1970: Double(index)), price: index == 777 ? 10000 : index == 123 ? 1 : 100)
        }
        let reduced = LivePriceSampleReducer.samples(points)
        XCTAssertTrue(reduced.contains(points[777]))
        XCTAssertTrue(reduced.contains(points[123]))
        XCTAssertEqual(reduced.first, points.first)
        XCTAssertEqual(reduced.last, points.last)
        XCTAssertLessThanOrEqual(reduced.count, 362)
        XCTAssertTrue(reduced.allSatisfy { points.contains($0) })
    }
}
