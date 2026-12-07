import XCTest
import Foundation
import MarketsDomain
@testable import MarketsData

final class PoliticalPortraitMappingTests: XCTestCase {
    func testGammaIconIsIndependentFromImageAndSurvivesRepricing() throws {
        let input = Data(#"""
        {"id":"candidate","groupItemTitle":"Candidate Name","outcomes":"[\"Yes\",\"No\"]","outcomePrices":"[\"0.6\",\"0.4\"]","clobTokenIds":"[\"yes\",\"no\"]","icon":"https://example.com/person.png","image":"https://example.com/banner.png"}
        """#.utf8)
        let market = MarketMapper.market(from: try JSONDecoder().decode(MarketDTO.self, from: input))
        XCTAssertEqual(market.iconURL?.absoluteString, "https://example.com/person.png")
        XCTAssertEqual(market.imageURL?.absoluteString, "https://example.com/banner.png")
        XCTAssertEqual(market.repriced(["yes": 0.7]).iconURL, market.iconURL)
        XCTAssertEqual(market.contextualized(eventSlug: "election").iconURL, market.iconURL)
    }
    func testAbsentIconPreservesExistingPayloadSupport() throws {
        let market = MarketMapper.market(from: try JSONDecoder().decode(MarketDTO.self, from: Data("{\"id\":\"old\",\"image\":\"https://example.com/banner.png\"}".utf8)))
        XCTAssertNil(market.iconURL)
        XCTAssertNotNil(market.imageURL)
    }
}
