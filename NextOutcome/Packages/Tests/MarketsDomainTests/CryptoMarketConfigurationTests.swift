import XCTest
import MarketsDomain

final class CryptoMarketConfigurationTests: XCTestCase {
    func testDurationUsesExplicitWireUnits() {
        XCTAssertEqual(CryptoMarketConfiguration.seconds(for: "5m"), 300)
        XCTAssertEqual(CryptoMarketConfiguration.seconds(for: "15m"), 900)
        XCTAssertEqual(CryptoMarketConfiguration.seconds(for: "4h"), 14400)
        XCTAssertEqual(CryptoMarketConfiguration.seconds(for: "hourly"), 3600)
        XCTAssertEqual(CryptoMarketConfiguration.seconds(for: "86400"), 86400)
    }

    func testInvalidDurationDoesNotGuessFiveMinutes() {
        for value in [nil, "", "unknown", "0m", "-5m", "NaN", "infinity"] as [String?] {
            XCTAssertNil(CryptoMarketConfiguration.seconds(for: value))
        }
    }
}
