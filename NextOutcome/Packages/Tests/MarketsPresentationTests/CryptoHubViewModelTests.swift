import XCTest
import Foundation
@testable import MarketsPresentation
import MarketsDomain
import SharedDomain

@MainActor
final class CryptoHubViewModelTests: XCTestCase {
    private func event(
        id: String, title: String, volume: Decimal = 0, markets: [Market] = [], recurrence: String? = nil,
        volume24hr: Decimal = 0, liquidity: Decimal = 0, competitive: Double? = nil,
        creationDate: Date? = nil, tags: [Tag] = [], endDate: Date? = nil
    ) -> Event {
        let windowEnd = endDate ?? RecurrenceCadence(seriesSlug: recurrence).map { Date().addingTimeInterval($0.windowSeconds / 2) }
        return Event(
            id: id, title: title, slug: id, markets: markets, volume: volume, imageURL: nil,
            tags: tags, recurrence: recurrence, volume24hr: volume24hr, liquidity: liquidity,
            competitive: competitive, creationDate: creationDate, endDate: windowEnd
        )
    }

    private func upDownMarket(id: String, endDate: Date? = nil, isResolved: Bool = false) -> Market {
        Market(
            id: id, question: "Q", slug: id,
            outcomes: [
                Outcome(id: "\(id)-up", title: "Up", price: Decimal(0.5)),
                Outcome(id: "\(id)-down", title: "Down", price: Decimal(0.5)),
            ],
            volume: 0, liquidity: 0, endDate: endDate, isResolved: isResolved, imageURL: nil
        )
    }

    private func aboveBelowMarket(id: String, groupItemTitle: String, isResolved: Bool = false) -> Market {
        Market(
            id: id, question: "Q", slug: id, outcomes: [],
            volume: 0, liquidity: 0, endDate: nil, isResolved: isResolved,
            imageURL: nil, groupItemTitle: groupItemTitle
        )
    }

    private func makeVM(events: [Event]) -> (CryptoHubViewModel, CryptoFakeRepository) {
        let repo = CryptoFakeRepository()
        repo.events = events
        let vm = CryptoHubViewModel(fetchAllEvents: FetchAllEventsUseCase(repository: repo), fetchLiveWindow: FetchLiveWindowUseCase(repository: repo))
        return (vm, repo)
    }

    func test_loadIfNeeded_classifiesAndExcludesOther() async {
        let upDown = event(id: "1", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")])
        let other = event(id: "2", title: "Random crypto thing", markets: [])
        let (vm, _) = makeVM(events: [upDown, other])

        await vm.loadIfNeeded(tagID: "crypto-tag")

        XCTAssertEqual(vm.state, .loaded)
        XCTAssertEqual(vm.classifiedEvents.map(\.event.id), ["1"])
    }

    func test_loadIfNeeded_isIdempotent_forSameTagID() async {
        let (vm, repo) = makeVM(events: [event(id: "1", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")])])

        await vm.loadIfNeeded(tagID: "crypto-tag")
        repo.events = []
        await vm.loadIfNeeded(tagID: "crypto-tag")

        XCTAssertEqual(vm.classifiedEvents.map(\.event.id), ["1"]) // second call was a no-op
    }

    func testFirstCataloguePageIsVisibleWhileLaterPagesAreStillLoading() async {
        let pages = AsyncThrowingStream<[Event], Error>.makeStream()
        let repo = CryptoFakeRepository()
        repo.pages = pages.stream
        let first = event(id: "first", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")])
        let second = event(id: "second", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2")])
        let vm = CryptoHubViewModel(fetchAllEvents: FetchAllEventsUseCase(repository: repo), fetchLiveWindow: FetchLiveWindowUseCase(repository: repo))
        let load = Task { await vm.loadIfNeeded(tagID: "21") }
        pages.continuation.yield([first])
        for _ in 0..<500 where vm.classifiedEvents.isEmpty { await Task.yield() }
        XCTAssertEqual(vm.state, .loaded)
        XCTAssertEqual(vm.classifiedEvents.map(\.event.id), ["first"])
        pages.continuation.yield([second, first])
        pages.continuation.finish()
        await load.value
        XCTAssertEqual(Set(vm.classifiedEvents.map(\.event.id)), Set(["first", "second"]))
        XCTAssertEqual(vm.classifiedEvents.count, 2)
    }

    func testLaterPageFailureKeepsFirstPageAndAllowsRetry() async {
        let pages = AsyncThrowingStream<[Event], Error>.makeStream()
        let repo = CryptoFakeRepository()
        repo.pages = pages.stream
        let first = event(id: "first", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")])
        let vm = CryptoHubViewModel(fetchAllEvents: FetchAllEventsUseCase(repository: repo), fetchLiveWindow: FetchLiveWindowUseCase(repository: repo))
        let load = Task { await vm.loadIfNeeded(tagID: "21") }
        pages.continuation.yield([first])
        for _ in 0..<500 where vm.classifiedEvents.isEmpty { await Task.yield() }
        pages.continuation.finish(throwing: URLError(.networkConnectionLost))
        await load.value
        XCTAssertEqual(vm.state, .loaded)
        XCTAssertEqual(vm.classifiedEvents.map(\.event.id), ["first"])
        repo.pages = nil
        repo.events = []
        await vm.loadIfNeeded(tagID: "21")
        XCTAssertTrue(vm.classifiedEvents.isEmpty)
    }

    func testProgressiveRefreshKeepsExistingRowsUntilTheCatalogueCompletes() async {
        let first = event(id: "first", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")])
        let second = event(id: "second", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2")])
        let (vm, repo) = makeVM(events: [first, second])
        await vm.loadIfNeeded(tagID: "21")
        let pages = AsyncThrowingStream<[Event], Error>.makeStream()
        repo.pages = pages.stream
        let refresh = Task { await vm.refresh() }
        pages.continuation.yield([first])
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(Set(vm.classifiedEvents.map(\.event.id)), Set(["first", "second"]))
        pages.continuation.finish()
        await refresh.value
        XCTAssertEqual(vm.classifiedEvents.map(\.event.id), ["first"])
    }

    func test_visibleEvents_filtersBySelectedSubTab() async {
        let upDown = event(id: "1", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")])
        let aboveBelow = event(id: "2", title: "Bitcoin above ___ on July 10?", markets: [aboveBelowMarket(id: "m2", groupItemTitle: "52,000")])
        let (vm, _) = makeVM(events: [upDown, aboveBelow])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.selectedSubTab = .upDown
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["1"])

        vm.selectedSubTab = .aboveBelow
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["2"])

        vm.selectedSubTab = .all
        XCTAssertEqual(Set(vm.visibleEvents.map(\.event.id)), Set(["1", "2"]))
    }

    func test_visibleEvents_filtersBySelectedAssetTags() async {
        let bitcoin = event(
            id: "1", title: "Up or Down 15m", markets: [upDownMarket(id: "btc-market")],
            tags: [Tag(id: "bitcoin-tag", label: "Bitcoin", slug: "bitcoin")]
        )
        let ethereum = event(
            id: "2", title: "Up or Down 15m", markets: [upDownMarket(id: "eth-market")],
            tags: [Tag(id: "ethereum-tag", label: "Ethereum", slug: "ethereum")]
        )
        let solana = event(
            id: "3", title: "Up or Down 15m", markets: [upDownMarket(id: "sol-market")],
            tags: [Tag(id: "solana-tag", label: "Solana", slug: "solana")]
        )
        let xrp = event(
            id: "4", title: "Up or Down 15m", markets: [upDownMarket(id: "xrp-market")],
            tags: [Tag(id: "xrp-tag", label: "XRP", slug: "xrp")]
        )
        let (vm, _) = makeVM(events: [bitcoin, ethereum, solana, xrp])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.selectedAssets = ["ETH"]
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["2"])

        vm.selectedAssets = ["BTC"]
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["1"])

        vm.selectedAssets = []
        XCTAssertEqual(Set(vm.visibleEvents.map(\.event.id)), Set(["1", "2", "3", "4"]))
    }

    func test_visibleEvents_sortsByTotalVolume_descending() async {
        let low = event(id: "low", title: "BTC Up or Down 5m", volume: 10, markets: [upDownMarket(id: "m1")])
        let high = event(id: "high", title: "ETH Up or Down 5m", volume: 100, markets: [upDownMarket(id: "m2")])
        let (vm, _) = makeVM(events: [low, high])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.sortOption = .totalVolume
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["high", "low"])
    }

    func test_visibleEvents_sortsByVolume24hr_descending() async {
        let low = event(id: "low", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")], volume24hr: 10)
        let high = event(id: "high", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2")], volume24hr: 100)
        let (vm, _) = makeVM(events: [low, high])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.sortOption = .volume24hr
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["high", "low"])
    }

    func test_visibleEvents_sortsByLiquidity_descending() async {
        let low = event(id: "low", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")], liquidity: 10)
        let high = event(id: "high", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2")], liquidity: 100)
        let (vm, _) = makeVM(events: [low, high])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.sortOption = .liquidity
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["high", "low"])
    }

    func test_visibleEvents_sortsByNewest_descending_noCreationDateSortsLast() async {
        let now = Date(timeIntervalSince1970: 1_782_216_000)
        let newer = event(id: "newer", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")], creationDate: now)
        let older = event(id: "older", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2")], creationDate: now.addingTimeInterval(-3600))
        let unknown = event(id: "unknown", title: "XRP Up or Down 5m", markets: [upDownMarket(id: "m3")], creationDate: nil)
        let (vm, _) = makeVM(events: [unknown, older, newer])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.sortOption = .newest
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["newer", "older", "unknown"])
    }

    func test_visibleEvents_sortsByCompetitive_descending_noScoreSortsLast() async {
        let veryCompetitive = event(id: "very", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")], competitive: 0.99)
        let lessCompetitive = event(id: "less", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2")], competitive: 0.5)
        let unscored = event(id: "unscored", title: "XRP Up or Down 5m", markets: [upDownMarket(id: "m3")], competitive: nil)
        let (vm, _) = makeVM(events: [unscored, lessCompetitive, veryCompetitive])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.sortOption = .competitive
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["very", "less", "unscored"])
    }

    func test_visibleEvents_sortsByEndingSoon_noEndDateSortsLast() async {
        let now = Date(timeIntervalSince1970: 1_782_216_000)
        let soon = event(id: "soon", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1", endDate: now.addingTimeInterval(60))])
        let later = event(id: "later", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2", endDate: now.addingTimeInterval(3600))])
        let never = event(id: "never", title: "XRP Up or Down 5m", markets: [upDownMarket(id: "m3", endDate: nil)])
        let (vm, _) = makeVM(events: [never, later, soon])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.sortOption = .endingSoon
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["soon", "later", "never"])
    }

    func test_visibleEvents_filtersByPeriod_keywordMatch() async {
        let daily = event(id: "daily", title: "BTC Up or Down Daily", markets: [upDownMarket(id: "m1")])
        let fiveMin = event(id: "5m", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m2")])
        let (vm, _) = makeVM(events: [daily, fiveMin])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.period = .daily
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["daily"])

        vm.period = .all
        XCTAssertEqual(Set(vm.visibleEvents.map(\.event.id)), Set(["daily", "5m"]))
    }

    func test_refresh_beforeFirstLoad_isNoOp() async {
        let (vm, _) = makeVM(events: [])
        await vm.refresh()
        XCTAssertEqual(vm.state, .idle)
    }

    func test_timeframeCount_countsClassifiedEventsPerBucket() async {
        let fiveMin = event(id: "5m", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")], recurrence: "btc-up-or-down-5m")
        let fifteenMin = event(id: "15m", title: "ETH Up or Down 15m", markets: [upDownMarket(id: "m2")], recurrence: "eth-up-or-down-15m")
        let hourly = event(id: "hourly", title: "SOL Up or Down Hourly", markets: [upDownMarket(id: "m3")], recurrence: "sol-up-or-down-hourly")
        let fourHour = event(id: "4h", title: "BTC Up or Down 4h", markets: [upDownMarket(id: "m4")], recurrence: "btc-up-or-down-4h")
        let (vm, _) = makeVM(events: [fiveMin, fifteenMin, hourly, fourHour])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        XCTAssertEqual(vm.timeframeCount(for: .all), 4)
        XCTAssertEqual(vm.timeframeCount(for: .fiveMin), 1)
        XCTAssertEqual(vm.timeframeCount(for: .fifteenMin), 1)
        XCTAssertEqual(vm.timeframeCount(for: .hourly), 1)
        // "4h" doesn't match any of the 3 specific buckets, only counts under .all.
    }

    func test_visibleEvents_filtersBySelectedTimeframe() async {
        let fiveMin = event(id: "5m", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")], recurrence: "btc-up-or-down-5m")
        let hourly = event(id: "hourly", title: "SOL Up or Down Hourly", markets: [upDownMarket(id: "m2")], recurrence: "sol-up-or-down-hourly")
        let (vm, _) = makeVM(events: [fiveMin, hourly])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.selectedTimeframe = .fiveMin
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["5m"])

        vm.selectedTimeframe = .all
        XCTAssertEqual(Set(vm.visibleEvents.map(\.event.id)), Set(["5m", "hourly"]))
    }

    func test_visibleEvents_hidesSettledMarketsAcrossDurationsAndKeepsOpenWindows() async {
        let now = Date(timeIntervalSince1970: 1_782_216_000)
        let futureEnd = now.addingTimeInterval(900)
        let settledFiveMin = event(
            id: "settled-5m", title: "BTC Up or Down 5m",
            markets: [upDownMarket(id: "settled-5m-market", endDate: futureEnd, isResolved: true)],
            recurrence: "btc-up-or-down-5m", endDate: futureEnd
        )
        let settledFifteenMin = event(
            id: "settled-15m", title: "ETH Up or Down 15m",
            markets: [upDownMarket(id: "settled-15m-market", endDate: futureEnd, isResolved: true)],
            recurrence: "eth-up-or-down-15m", endDate: futureEnd
        )
        let settledHourly = event(
            id: "settled-hourly", title: "SOL Up or Down Hourly",
            markets: [upDownMarket(id: "settled-hourly-market", endDate: futureEnd, isResolved: true)],
            recurrence: "sol-up-or-down-hourly", endDate: futureEnd
        )
        let settledRegular = event(
            id: "settled-regular", title: "Bitcoin above 60,000",
            markets: [aboveBelowMarket(id: "settled-regular-market", groupItemTitle: "60,000", isResolved: true)],
            recurrence: nil
        )
        let openFutureWindow = event(
            id: "open-future", title: "XRP Up or Down 5m",
            markets: [upDownMarket(id: "open-future-market", endDate: futureEnd)],
            recurrence: "xrp-up-or-down-5m", endDate: futureEnd
        )
        let repo = CryptoFakeRepository()
        let liveEnd = now.addingTimeInterval(120)
        let live = event(id: "current", title: "XRP Up or Down 5m", markets: [upDownMarket(id: "current-market", endDate: liveEnd)],
                         recurrence: "xrp-up-or-down-5m", endDate: liveEnd)
        repo.events = [settledFiveMin, settledFifteenMin, settledHourly, settledRegular, openFutureWindow, live]
        let vm = CryptoHubViewModel(
            fetchAllEvents: FetchAllEventsUseCase(repository: repo, now: { now }),
            fetchLiveWindow: FetchLiveWindowUseCase(repository: repo),
            now: { now }
        )

        await vm.loadIfNeeded(tagID: "crypto-tag")

        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["current"])
        XCTAssertEqual(vm.timeframeCount(for: .all), 1)
        XCTAssertEqual(vm.timeframeCount(for: .fiveMin), 1)
        XCTAssertEqual(vm.timeframeCount(for: .fifteenMin), 0)
        XCTAssertEqual(vm.timeframeCount(for: .hourly), 0)
        for timeframe in [CryptoHubViewModel.Timeframe.fiveMin, .fifteenMin, .hourly] {
            vm.selectedTimeframe = timeframe
            XCTAssertFalse(vm.visibleEvents.contains { $0.event.id.hasPrefix("settled-") })
        }
        repo.events = [openFutureWindow]
        await vm.refresh()
        vm.selectedTimeframe = .fiveMin
        XCTAssertTrue(vm.visibleEvents.isEmpty)
    }

    func test_visibleEvents_filtersBySearchQuery_caseInsensitive() async {
        let bitcoin = event(id: "btc", title: "BTC Up or Down 5m", markets: [upDownMarket(id: "m1")])
        let ethereum = event(id: "eth", title: "ETH Up or Down 5m", markets: [upDownMarket(id: "m2")])
        let (vm, _) = makeVM(events: [bitcoin, ethereum])
        await vm.loadIfNeeded(tagID: "crypto-tag")

        vm.searchQuery = "btc"
        XCTAssertEqual(vm.visibleEvents.map(\.event.id), ["btc"])

        vm.searchQuery = ""
        XCTAssertEqual(Set(vm.visibleEvents.map(\.event.id)), Set(["btc", "eth"]))
    }
}

private final class CryptoFakeRepository: MarketRepository, @unchecked Sendable {
    var events: [Event] = []
    var pages: AsyncThrowingStream<[Event], Error>?

    func eventPages(tagID: String, status: EventStatus) -> AsyncThrowingStream<[Event], Error> {
        if let pages { return pages }
        return AsyncThrowingStream { continuation in
            continuation.yield(events)
            continuation.finish()
        }
    }

    func fetchEvents(cursor: String?, tagID: String?, sort: EventSort, status: EventStatus, period: EventPeriod) async throws -> Page<Event> {
        Page(items: [], nextCursor: nil)
    }
    func fetchEvents(seriesID: String, status: EventStatus) async throws -> [Event] { [] }
    func fetchAllEvents(tagID: String, status: EventStatus) async throws -> [Event] { events }
    func fetchGameResults(eventIDs: [String]) async throws -> [String: GameResult] { [:] }
    func fetchMarkets(cursor: String?) async throws -> Page<Market> { Page(items: [], nextCursor: nil) }
    func fetchEvent(slug: String) async throws -> Event { throw URLError(.resourceUnavailable) }
    func searchMarkets(query: String) async throws -> [Market] { [] }
    func fetchTags() async throws -> [Tag] { [] }
    func holders(conditionId: String) async throws -> [Holder] { [] }
    func comments(eventID: String, sort: CommentSort, holdersOnly: Bool) async throws -> [Comment] { [] }
    func trades(conditionId: String) async throws -> [ActivityTrade] { [] }
}
