import XCTest
import MarketsDomain
@testable import MarketsPresentation

final class HomeFeedSectionsTests: XCTestCase {
    private func event(_ id: String, volume: Decimal = 0, live: Bool = false, ended: Bool = false,
                       tags: [Tag] = []) -> Event {
        let market = Market(id: id, question: id, slug: id, outcomes: [], volume: volume,
                            liquidity: 0, endDate: nil, isResolved: false, isActive: true, imageURL: nil)
        return Event(id: id, title: id, slug: id, markets: [market], volume: volume, imageURL: nil,
                     tags: tags, volume24hr: volume, ended: ended, live: live)
    }

    func testSectionsKeepEveryFilteredEventExactlyOnce() {
        let events = [event("unranked"), event("live", volume: 100, live: true)]
            + (1...8).map { event("rank-\($0)", volume: Decimal($0)) }
        let sections = HomeFeedSections(events: events, showsPopular: true)
        XCTAssertEqual(sections.popular.map(\.id), ["rank-8", "rank-7", "rank-6", "rank-5", "rank-4", "rank-3"])
        XCTAssertEqual(sections.live.map(\.id), ["live"])
        XCTAssertEqual(sections.all.map(\.id), ["unranked", "rank-1", "rank-2"])
        let ids = (sections.popular + sections.live + sections.all).map(\.id)
        XCTAssertEqual(Set(ids), Set(events.map(\.id)))
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testOtherSortsRetainNonLiveOrderAndEndedGamesAreNotLive() {
        let sections = HomeFeedSections(events: [event("first", volume: 1),
            event("ended", volume: 100, live: true, ended: true), event("last", volume: 10)], showsPopular: false)
        XCTAssertTrue(sections.popular.isEmpty)
        XCTAssertTrue(sections.live.isEmpty)
        XCTAssertEqual(sections.all.map(\.id), ["first", "ended", "last"])
    }

    func testSportsShortcutsUseDistinctRealTagIDsAndIgnoreUnrelatedTopics() {
        let nba = Tag(id: "real-nba-id", label: "NBA", slug: "nba")
        let football = Tag(id: "real-football-id", label: "Football", slug: "football")
        let politics = Tag(id: "real-politics-id", label: "Politics", slug: "politics")
        let tags = HomeFeedSections.sportsTags(in: [event("a", tags: [nba, politics]),
                                                   event("b", tags: [nba, football])])
        XCTAssertEqual(tags.map(\.id), [nba.id, football.id])
        XCTAssertTrue(HomeFeedSections.sportsTags(in: []).isEmpty)
    }

    func testEmptyDataDoesNotCreateModules() {
        let sections = HomeFeedSections(events: [], showsPopular: true)
        XCTAssertTrue(sections.popular.isEmpty)
        XCTAssertTrue(sections.live.isEmpty)
        XCTAssertTrue(sections.all.isEmpty)
    }

    func testOverlappingPagesKeepOneLatestEventInItsSection() {
        let earlier = event("repeat", volume: 1)
        let latest = Event(id: earlier.id, title: "Updated", slug: earlier.slug,
                           markets: earlier.markets, volume: earlier.volume, imageURL: earlier.imageURL,
                           volume24hr: 1)
        let sections = HomeFeedSections(events: [earlier, event("other"), latest], showsPopular: false)

        XCTAssertEqual(sections.all.map(\.id), ["repeat", "other"])
        XCTAssertEqual(sections.all.first?.title, "Updated")
    }
}
