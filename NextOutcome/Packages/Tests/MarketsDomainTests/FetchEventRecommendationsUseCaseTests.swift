import XCTest
@testable import MarketsDomain

final class FetchEventRecommendationsUseCaseTests: XCTestCase {
    func testNBARecommendationsPreferTheMatchingLeagueTag() {
        let source = event("source", slug: "nba-det-orl-2026-11-24", tags: [
            Tag(id: "64", label: "Sports", slug: "sports"),
            Tag(id: "100639", label: "Games", slug: "games"),
            Tag(id: "745", label: "NBA", slug: "nba")
        ])
        XCTAssertEqual(FetchEventRecommendationsUseCase.relatedTag(for: source)?.id, "745")
    }

    func testRecommendationsExcludeTheSourceDuplicatesClosedAndUnavailableEvents() {
        let source = event("source")
        let candidate = event("candidate")
        let selected = FetchEventRecommendationsUseCase.selected([
            source,
            event("alias", slug: source.slug),
            event("closed", closed: true),
            event("resolved", resolved: true),
            event("inactive", active: false),
            candidate, candidate, event("second"), event("third")
        ], excluding: source, limit: 2)
        XCTAssertEqual(selected.map(\.id), ["candidate", "second"])
    }

    func testAnEventWithoutTagsDoesNotAcquireAnUnrelatedCategory() {
        XCTAssertNil(FetchEventRecommendationsUseCase.relatedTag(for: event("untagged")))
    }

    private func event(_ id: String, slug: String? = nil, tags: [Tag] = [], closed: Bool = false,
                       resolved: Bool = false, active: Bool = true) -> Event {
        let market = Market(id: "\(id)-market", question: "\(id) question", slug: "\(id)-market",
                            outcomes: [Outcome(id: "\(id)-yes", title: "Yes", price: 0.6),
                                       Outcome(id: "\(id)-no", title: "No", price: 0.4)],
                            volume: 100, liquidity: 50, endDate: nil, isResolved: resolved,
                            isActive: active, imageURL: nil)
        return Event(id: id, title: "\(id) title", slug: slug ?? id, markets: [market],
                     volume: 100, imageURL: nil, tags: tags, closed: closed)
    }
}
