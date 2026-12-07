import XCTest
import MarketsDomain
@testable import MarketsData

final class MarketMetadataDecodingTests: XCTestCase {
    func testSportsLineSurvivesRepricingAndNavigationContext() throws {
        let json = #"{"id":"test-line","question":"Spread -3.5","line":-3.5,"groupItemThreshold":"1","sportsMarketType":"first_half_spreads"}"#.data(using: .utf8)!
        let dto = try JSONDecoder().decode(MarketDTO.self, from: json)
        let market = MarketMapper.market(from: dto).contextualized(eventSlug: "test-event").repriced([:])
        XCTAssertEqual(market.line, Decimal(string: "-3.5"))
        XCTAssertEqual(market.groupItemThreshold, "1")
        XCTAssertEqual(market.sportsMarketType, "first_half_spreads")
        XCTAssertEqual(market.eventSlug, "test-event")
    }

    func testFiveMinuteOracleConfigurationAndExactStart() throws {
        let json = #"{"id":"test-round","eventStartTime":"2026-11-22T10:15:00Z","endDate":"2026-11-22T10:20:00Z","cryptoMarketConfig":{"asset":"btc","duration":"5m","twapEnabled":true,"twapLookbackSeconds":60}}"#.data(using: .utf8)!
        let market = MarketMapper.market(from: try JSONDecoder().decode(MarketDTO.self, from: json))
        XCTAssertEqual(market.cryptoMarketConfig?.duration, 300)
        XCTAssertEqual(market.cryptoMarketConfig?.twapEnabled, true)
        XCTAssertEqual(market.cryptoMarketConfig?.twapLookbackSeconds, 60)
        XCTAssertEqual(market.endDate?.timeIntervalSince(market.eventStartTime!), 300)
    }

    func testUnknownLineIsNotTurnedIntoZero() throws {
        for raw in ["null", "\"bad\"", "\"NaN\""] {
            let json = "{\"id\":\"test\",\"line\":\(raw)}".data(using: .utf8)!
            let dto = try JSONDecoder().decode(MarketDTO.self, from: json)
            XCTAssertNil(MarketMapper.market(from: dto).line)
        }
    }

    func testNumericSeriesIDIsRetainedForSharedDiscussion() throws {
        let json = #"{"id":"test-event","slug":"test","series":[{"id":99,"slug":"test-series","title":"Test"}]}"#.data(using: .utf8)!
        let event = MarketMapper.event(from: try JSONDecoder().decode(EventDTO.self, from: json))
        XCTAssertEqual(event.seriesID, "99")
    }
}
