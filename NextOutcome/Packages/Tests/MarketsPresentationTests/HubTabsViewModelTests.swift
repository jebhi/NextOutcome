// NextOutcome/Packages/Tests/MarketsPresentationTests/HubTabsViewModelTests.swift
import XCTest
import Foundation
import SharedDomain
@testable import MarketsPresentation
import MarketsDomain
import DesignSystem

@MainActor
final class HubTabsViewModelTests: XCTestCase {
    /// The shape of the live `top-navbar` row, trimmed to what these tests need.
    ///
    /// `all` really does come back with `activeEventsCount: 0` — it is a pseudo-tag that
    /// nothing is tagged with. Fixtures here once gave it a non-zero count, which hid the fact
    /// that the dead-tag filter was eating the chip in production; keep it at 0.
    private func navRow() -> [Tag] {
        [
            Tag(id: "100215", label: "All", slug: "all", activeEventsCount: 0),
            Tag(id: "2", label: "Politics", slug: "politics", activeEventsCount: 1556),
            Tag(id: "21", label: "Crypto", slug: "crypto", activeEventsCount: 3515),
        ]
    }

    func test_init_seedsWithFallbackRail() {
        let vm = HubTabsViewModel(fetchRelatedTags: FetchRelatedTagsUseCase(repository: SpyMarketRepository()))
        XCTAssertEqual(vm.tabs, HubTab.fallbackNav)
    }

    func testCombinesBothRailsWithRealTagFilters() async {
        let repo = SpyMarketRepository(rowsBySlug: ["top-navbar": navRow()])
        let vm = HubTabsViewModel(fetchRelatedTags: FetchRelatedTagsUseCase(repository: repo))
        await vm.loadDynamicTabsIfNeeded()

        XCTAssertEqual(vm.tabs.map(\.id), HubTab.fallbackNav.map(\.id))
        XCTAssertEqual(vm.tabs.first, .all)
        let tabs = Dictionary(uniqueKeysWithValues: vm.tabs.map { ($0.id, $0) })
        XCTAssertNil(tabs["all"]?.tagID)
        XCTAssertEqual(tabs["commodities"]?.tagID, "101031")
        XCTAssertEqual(tabs["compute"]?.tagID, "104967")
        XCTAssertEqual(tabs["art"]?.tagID, "1422")
        XCTAssertEqual(tabs["esports"]?.tagID, "64")
        XCTAssertNil(tabs["spain-elections"])
        XCTAssertNil(tabs["new"])
    }

    func testLiveRankingSurvivesAliasesAndDuplicates() async {
        let tags = [Tag(id: "64", label: "Esports & Gaming", slug: "esports", activeEventsCount: 7),
                    Tag(id: "21", label: "Crypto", slug: "crypto", activeEventsCount: 12),
                    Tag(id: "99", label: "New Topic", slug: "new-topic"),
                    Tag(id: "2", label: "Econ", slug: "econ", activeEventsCount: 8),
                    Tag(id: "100328", label: "Economy", slug: "economy", activeEventsCount: 8),
                    Tag(id: "999", label: "Expired", slug: "expired", activeEventsCount: 0),
                    Tag(id: "100215", label: "Trending", slug: "trending", activeEventsCount: 1)]
        let vm = HubTabsViewModel(fetchRelatedTags: FetchRelatedTagsUseCase(repository: SpyMarketRepository(rowsBySlug: ["top-navbar": tags])))
        await vm.loadDynamicTabsIfNeeded()

        let ids = vm.tabs.map(\.id)
        XCTAssertEqual(ids.filter { ["esports", "crypto", "new-topic", "economy"].contains($0) },
                       ["esports", "crypto", "new-topic", "economy"])
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(vm.tabs.first?.id, "all")
        XCTAssertFalse(ids.contains("expired"))
        XCTAssertFalse(ids.contains("trending"))
        XCTAssertEqual(vm.tabs.first { $0.id == "esports" }?.title, "Esports & Gaming")
        XCTAssertEqual(vm.tabs.first { $0.id == "economy" }?.tagID, "100328")
        XCTAssertTrue(Set(HubTab.fallbackNav.map(\.id)).isSubset(of: Set(ids)))
    }

    func test_load_keepsFallbackWhenFetchFails() async {
        let repo = SpyMarketRepository(failingSlugs: ["top-navbar"])
        let vm = HubTabsViewModel(fetchRelatedTags: FetchRelatedTagsUseCase(repository: repo))

        await vm.loadDynamicTabsIfNeeded()

        XCTAssertEqual(vm.tabs, HubTab.fallbackNav)
    }

    func test_load_keepsFallbackWhenRowIsEmpty() async {
        // An empty nav row would blank the rail entirely — never take it.
        let repo = SpyMarketRepository(rowsBySlug: ["top-navbar": []])
        let vm = HubTabsViewModel(fetchRelatedTags: FetchRelatedTagsUseCase(repository: repo))

        await vm.loadDynamicTabsIfNeeded()

        XCTAssertEqual(vm.tabs, HubTab.fallbackNav)
    }

    func test_load_isIdempotent() async {
        let repo = SpyMarketRepository(rowsBySlug: ["top-navbar": navRow()])
        let vm = HubTabsViewModel(fetchRelatedTags: FetchRelatedTagsUseCase(repository: repo))

        await vm.loadDynamicTabsIfNeeded()
        await vm.loadDynamicTabsIfNeeded()

        // One request for the whole rail, replacing the old 11-request slug fan-out.
        let calls = await repo.requestedSlugs
        XCTAssertEqual(calls, ["top-navbar"])
    }
}

private actor SpyMarketRepository: MarketRepository {
    private let rowsBySlug: [String: [Tag]]
    private let failingSlugs: Set<String>
    private(set) var requestedSlugs: [String] = []

    init(rowsBySlug: [String: [Tag]] = [:], failingSlugs: Set<String> = []) {
        self.rowsBySlug = rowsBySlug
        self.failingSlugs = failingSlugs
    }

    func fetchEvents(cursor: String?, tagID: String?, sort: EventSort, status: EventStatus, period: EventPeriod) async throws -> Page<Event> { Page(items: [], nextCursor: nil) }
    func fetchEvents(seriesID: String, status: EventStatus) async throws -> [Event] { [] }
    func fetchGameResults(eventIDs: [String]) async throws -> [String: GameResult] { [:] }
    func fetchMarkets(cursor: String?) async throws -> Page<Market> { Page(items: [], nextCursor: nil) }
    func fetchEvent(slug: String) async throws -> Event { fatalError("unused") }
    func searchMarkets(query: String) async throws -> [Market] { [] }
    func fetchTags() async throws -> [Tag] { [] }
    func holders(conditionId: String) async throws -> [Holder] { [] }
    func comments(eventID: String, sort: CommentSort, holdersOnly: Bool) async throws -> [Comment] { [] }
    func trades(conditionId: String) async throws -> [ActivityTrade] { [] }

    func fetchRelatedTags(slug: String) async throws -> [Tag] {
        requestedSlugs.append(slug)
        if failingSlugs.contains(slug) { throw URLError(.unknown) }
        return rowsBySlug[slug] ?? []
    }
}
