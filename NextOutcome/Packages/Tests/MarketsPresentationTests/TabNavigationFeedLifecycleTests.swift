import XCTest
import DesignSystem
import MarketsDomain
import SharedDomain
@testable import MarketsPresentation

@MainActor
final class TabNavigationFeedLifecycleTests: XCTestCase {
    func testReturningToLoadedHomeDoesNotReloadFeedFeaturedOrCategoryChips() async {
        let repository = TabNavigationFeedRepository()
        let model = makeModel(repository: repository)
        await model.apply(category: .all)
        let originalIDs = model.visibleEvents.map(\.id)
        XCTAssertEqual(originalIDs, ["home"])

        // Reappearing task execution is safe even if the native tab host replays it.
        for _ in 0..<3 { await model.apply(category: .all) }

        let counts = await repository.requestCounts()
        XCTAssertEqual(counts.feed, 1)
        XCTAssertEqual(counts.featured, 1)
        XCTAssertEqual(counts.relatedTags, 1)
        XCTAssertEqual(model.visibleEvents.map(\.id), originalIDs)
    }

    func testReturningToEmptyHomeDoesNotReloadItsCompletedRequest() async {
        let repository = TabNavigationFeedRepository(events: [])
        let model = makeModel(repository: repository)
        await model.apply(category: .all)

        for _ in 0..<3 { await model.apply(category: .all) }

        let counts = await repository.requestCounts()
        XCTAssertEqual(counts.feed, 1)
        XCTAssertEqual(counts.featured, 1)
        XCTAssertEqual(counts.relatedTags, 1)
        guard case .empty = model.state else {
            return XCTFail("A completed empty Home feed should retain its state")
        }
    }

    private func makeModel(repository: TabNavigationFeedRepository) -> EventListViewModel {
        EventListViewModel(
            fetchEvents: FetchEventsUseCase(repository: repository),
            fetchRelatedTags: FetchRelatedTagsUseCase(repository: repository),
            fetchFeaturedEvents: FetchFeaturedEventsUseCase(repository: repository)
        )
    }
}

private actor TabNavigationFeedRepository: MarketRepository {
    private let events: [Event]
    private var feedCount = 0
    private var featuredCount = 0
    private var relatedTagsCount = 0

    init(events: [Event] = [Event(id: "home", title: "Home event", slug: "home",
                                 markets: [.fixture()], volume: 0, imageURL: nil)]) {
        self.events = events
    }

    func requestCounts() -> (feed: Int, featured: Int, relatedTags: Int) {
        (feedCount, featuredCount, relatedTagsCount)
    }

    func fetchEvents(cursor: String?, tagID: String?, sort: EventSort, status: EventStatus,
                     period: EventPeriod) async throws -> Page<Event> {
        feedCount += 1
        return Page(items: events, nextCursor: nil)
    }

    func fetchFeaturedEvents(limit: Int) async throws -> [Event] {
        featuredCount += 1
        return []
    }

    func fetchRelatedTags(slug: String) async throws -> [Tag] {
        relatedTagsCount += 1
        return []
    }

    func fetchEvents(seriesID: String, status: EventStatus) async throws -> [Event] { [] }
    func fetchGameResults(eventIDs: [String]) async throws -> [String: GameResult] { [:] }
    func fetchMarkets(cursor: String?) async throws -> Page<Market> { Page(items: [], nextCursor: nil) }
    func fetchEvent(slug: String) async throws -> Event { throw CancellationError() }
    func searchMarkets(query: String) async throws -> [Market] { [] }
    func fetchTags() async throws -> [Tag] { [] }
    func holders(conditionId: String) async throws -> [Holder] { [] }
    func comments(eventID: String, sort: CommentSort, holdersOnly: Bool) async throws -> [Comment] { [] }
    func trades(conditionId: String) async throws -> [ActivityTrade] { [] }
}
