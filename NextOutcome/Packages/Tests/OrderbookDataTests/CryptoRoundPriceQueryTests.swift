import XCTest
@testable import OrderbookData

final class CryptoRoundPriceQueryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func query(_ duration: Double, twap: Int? = nil, variant: String? = nil, history: Bool = false) throws -> [String: String] {
        let items = try CryptoRoundPriceQuery.items(symbol: "BTC", start: start, end: start.addingTimeInterval(duration), twap: twap, variant: variant, isHistory: history)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
    func testWireVariantMatchesTheWindowRatherThanAlwaysFiveMinutes() throws {
        XCTAssertEqual(try query(300)["variant"], "fiveminute")
        XCTAssertEqual(try query(900)["variant"], "fifteen")
        XCTAssertEqual(try query(3600)["variant"], "onehour")
        XCTAssertEqual(try query(86400)["variant"], "oneday")
        XCTAssertEqual(try query(3600, variant: "hourly")["variant"], "hourly")
    }
    func testTwapHistoryUsesTheCorrectOracleParametersWithoutViewerGatedFlags() throws {
        let values = try query(300, twap: 60, history: true)
        XCTAssertEqual(values["twapEnabled"], "true")
        XCTAssertEqual(values["twapLookbackSeconds"], "60")
        XCTAssertTrue(values["eventStartTime"]!.contains(".000Z"))
        XCTAssertNil(values["historySeed"])
        XCTAssertNil(values["wallet"])
    }
    func testInvalidBoundsAndUnsupportedOracleAreNotGuessed() {
        XCTAssertThrowsError(try query(0))
        XCTAssertThrowsError(try query(-1))
        XCTAssertThrowsError(try query(.infinity))
        XCTAssertThrowsError(try query(300, twap: 10))
        XCTAssertThrowsError(try query(600))
    }
}
