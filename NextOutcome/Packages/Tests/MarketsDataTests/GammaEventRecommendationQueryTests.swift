import XCTest
@testable import MarketsData

final class GammaEventRecommendationQueryTests: XCTestCase {
    func testSeriesRecommendationsAreBoundedAndKeepOpenInPlayEvents() {
        let query = GammaEventQuery.recommendationParams(seriesID: "10345", tagID: "745", limit: 100)
        XCTAssertEqual(query["series_id"], "10345")
        XCTAssertNil(query["tag_id"])
        XCTAssertEqual(query["limit"], "13")
        XCTAssertEqual(query["closed"], "false")
        XCTAssertNil(query["active"])
        XCTAssertEqual(query["order"], "volume24hr")
        XCTAssertEqual(query["ascending"], "false")
    }

    func testTagRecommendationsUseTheCurrentEventsTag() {
        let query = GammaEventQuery.recommendationParams(seriesID: nil, tagID: "745", limit: 9)
        XCTAssertEqual(query["tag_id"], "745")
        XCTAssertNil(query["series_id"])
        XCTAssertEqual(query["limit"], "9")
    }
}
