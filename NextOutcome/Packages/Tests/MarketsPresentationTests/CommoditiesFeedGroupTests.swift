import XCTest
@testable import MarketsPresentation
import MarketsDomain

final class CommoditiesFeedGroupTests: XCTestCase {
    func test_groupsUseEventTagSlugs() {
        XCTAssertTrue(CommoditiesFeedGroup.metals.contains(event(tag: "gold")))
        XCTAssertTrue(CommoditiesFeedGroup.metals.contains(event(tag: "silver")))
        XCTAssertTrue(CommoditiesFeedGroup.oilAndGas.contains(event(tag: "oil")))
        XCTAssertTrue(CommoditiesFeedGroup.oilAndGas.contains(event(tag: "natural-gas")))
        XCTAssertTrue(CommoditiesFeedGroup.oilAndGas.contains(event(tag: "gas")))
        XCTAssertTrue(CommoditiesFeedGroup.fuel.contains(event(tag: "diesel")))
    }

    func test_groupsExcludeEventsWithoutAMatchingTag() {
        let event = event(tag: "commodities")

        XCTAssertFalse(CommoditiesFeedGroup.metals.contains(event))
        XCTAssertFalse(CommoditiesFeedGroup.oilAndGas.contains(event))
        XCTAssertFalse(CommoditiesFeedGroup.fuel.contains(event))
    }

    private func event(tag slug: String) -> Event {
        Event(
            id: slug,
            title: "Market",
            slug: slug,
            markets: [],
            volume: 0,
            imageURL: nil,
            tags: [Tag(id: "tag-\(slug)", label: slug, slug: slug)]
        )
    }
}
