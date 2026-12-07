import XCTest
@testable import MarketsData

final class EsportsMapFeedIDTests: XCTestCase {
    func testMapGameIDAcceptsNumericAndStringGammaFields() throws {
        for value in ["240706", "\"240706\""] {
            let data = Data("{\"id\":\"map1\",\"gameId\":\(value),\"sportsMarketType\":\"child_moneyline\"}".utf8)
            let dto = try JSONDecoder().decode(MarketDTO.self, from: data)
            let market = MarketMapper.market(from: dto)
            XCTAssertEqual(market.gameID, "240706")
            XCTAssertEqual(market.contextualized(eventSlug: "match").gameID, "240706")
            XCTAssertEqual(market.repriced([:]).gameID, "240706")
        }
    }
}
