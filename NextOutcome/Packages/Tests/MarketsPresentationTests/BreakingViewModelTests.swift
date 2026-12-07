import XCTest
import SharedDomain
import MarketsDomain
@testable import MarketsPresentation

final class BreakingCategoryTests: XCTestCase {
    func test_tagID_mapsEachPillToItsGammaTag() {
        XCTAssertNil(BreakingCategory.all.tagID)
        XCTAssertEqual(BreakingCategory.politics.tagID, "2")
        XCTAssertEqual(BreakingCategory.world.tagID, "101970")
        XCTAssertEqual(BreakingCategory.sports.tagID, "1")
        XCTAssertEqual(BreakingCategory.crypto.tagID, "21")
        XCTAssertEqual(BreakingCategory.finance.tagID, "107")
        XCTAssertEqual(BreakingCategory.tech.tagID, "1401")
        XCTAssertEqual(BreakingCategory.culture.tagID, "596")
    }

    func test_allCases_startWithAll() {
        XCTAssertEqual(BreakingCategory.allCases.first, .all)
    }
}

final class BreakingViewModelTests: XCTestCase {
    private func mover(_ id: String) -> Mover {
        Mover(id: id, question: id, eventSlug: "e-\(id)", eventTitle: id, imageURL: nil,
              probability: 0.3, dayChange: -0.4, volume24h: 1000)
    }

    @MainActor
    func test_multiCategorySelectionMergesAndDeduplicatesRealTagQueries() async {
        let repo = FakeMoversRepository(byTag: ["1": [mover("shared"), mover("sport")], "21": [mover("shared"), mover("crypto")]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))
        await vm.toggleCategory(.sports)
        await vm.toggleCategory(.crypto)
        XCTAssertEqual(vm.selectedCategories, Set([.sports, .crypto]))
        guard case .loaded(let movers) = vm.state else { return XCTFail("expected loaded union") }
        XCTAssertEqual(Set(movers.map(\.id)), Set(["shared", "sport", "crypto"]))
        XCTAssertEqual(movers.count, 3)
        await vm.toggleCategory(.sports)
        XCTAssertEqual(vm.selectedCategories, Set([.crypto]))
        guard case .loaded(let remaining) = vm.state else { return XCTFail("expected remaining category") }
        XCTAssertEqual(Set(remaining.map(\.id)), Set(["shared", "crypto"]))
    }

    @MainActor
    func test_allSelectionClearsCategoryRestrictions() async {
        let repo = FakeMoversRepository(byTag: [nil: [mover("all")], "1": [mover("sport")]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))
        await vm.toggleCategory(.sports)
        await vm.toggleCategory(.all)
        XCTAssertTrue(vm.selectedCategories.isEmpty)
        guard case .loaded(let movers) = vm.state else { return XCTFail("expected all movers") }
        XCTAssertEqual(movers.map(\.id), ["all"])
    }

    @MainActor
    func test_loadIfNeeded_loadsMoversForAll() async {
        let repo = FakeMoversRepository(byTag: [nil: [mover("a"), mover("b")]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))

        await vm.loadIfNeeded()

        guard case .loaded(let movers) = vm.state else { return XCTFail("expected .loaded, got \(vm.state)") }
        XCTAssertEqual(movers.map(\.id), ["a", "b"])
        XCTAssertEqual(repo.callCount, 1)
    }

    @MainActor
    func test_loadIfNeeded_isIdempotent_afterLoaded() async {
        let repo = FakeMoversRepository(byTag: [nil: [mover("a")]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))

        await vm.loadIfNeeded()
        await vm.loadIfNeeded()   // second call is a no-op once loaded

        XCTAssertEqual(repo.callCount, 1)
    }

    @MainActor
    func test_select_scopesToPillTag_andReloads() async {
        let repo = FakeMoversRepository(byTag: [nil: [mover("a")], "1": [mover("s1"), mover("s2")]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))
        await vm.loadIfNeeded()

        await vm.select(.sports)

        XCTAssertEqual(vm.category, .sports)
        XCTAssertEqual(repo.lastTag, "1")
        guard case .loaded(let movers) = vm.state else { return XCTFail("expected .loaded") }
        XCTAssertEqual(movers.map(\.id), ["s1", "s2"])
    }

    @MainActor
    func test_select_sameCategory_isNoOp() async {
        let repo = FakeMoversRepository(byTag: [nil: [mover("a")]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))
        await vm.loadIfNeeded()

        await vm.select(.all)

        XCTAssertEqual(repo.callCount, 1)
    }

    @MainActor
    func test_load_emptyResult_yieldsEmptyState() async {
        let repo = FakeMoversRepository(byTag: [nil: []])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))

        await vm.loadIfNeeded()

        guard case .empty = vm.state else { return XCTFail("expected .empty, got \(vm.state)") }
    }

    @MainActor
    func test_load_failure_yieldsFailedState() async {
        let repo = FakeMoversRepository(byTag: [:], shouldThrow: true)
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repo))

        await vm.loadIfNeeded()

        guard case .failed = vm.state else { return XCTFail("expected .failed, got \(vm.state)") }
    }

    @MainActor
    func test_hotCarouselLoadsRealVolumeIndependentlyOfWebsiteMovers() async {
        let website = FakeMoversRepository(byTag: [nil: [mover("website")]])
        let highVolume = Mover(id: "hot", question: "hot", eventSlug: "hot", eventTitle: "hot",
                               imageURL: nil, probability: 0.5, dayChange: 0.01, volume24h: 5000)
        let missingVolume = Mover(id: "missing", question: "missing", eventSlug: "missing", eventTitle: "missing",
                                  imageURL: nil, probability: 0.5, dayChange: 0.01, volume24h: 0)
        let gamma = FakeMoversRepository(byTag: [nil: [missingVolume, mover("lower"), highVolume]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: website),
                                   fetchHotMovers: { try await gamma.movers(tagID: $0) })
        await vm.loadIfNeeded()
        XCTAssertEqual(vm.hotMovers.map(\.id), ["hot", "lower"])
        guard case .loaded(let list) = vm.state else { return XCTFail("expected website list") }
        XCTAssertEqual(list.map(\.id), ["website"])
    }

    @MainActor
    func test_hotCarouselStillLoadsWhenWebsiteRequestFails() async {
        let website = FakeMoversRepository(byTag: [:], shouldThrow: true)
        let gamma = FakeMoversRepository(byTag: [nil: [mover("hot")]])
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: website),
                                   fetchHotMovers: { try await gamma.movers(tagID: $0) })
        await vm.loadIfNeeded()
        guard case .failed = vm.state else { return XCTFail("expected website failure") }
        XCTAssertEqual(vm.hotMovers.map(\.id), ["hot"])
    }

    @MainActor
    func test_prefetchEntryAndRefreshShareOneInFlightRequest() async {
        let gate = MoversRequestGate()
        let repository = FakeMoversRepository(handler: { try await gate.fetch($0) })
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repository))
        let prefetch = Task { await vm.loadIfNeeded() }
        await waitForRequests(1, gate)
        let started = expectation(description: "entry and refresh joined")
        started.expectedFulfillmentCount = 2
        let entry = Task {
            started.fulfill()
            await vm.loadIfNeeded()
        }
        let refresh = Task {
            started.fulfill()
            await vm.reload()
        }
        await fulfillment(of: [started], timeout: 1)
        await gate.finish(with: [mover("website")])
        await prefetch.value
        await entry.value
        await refresh.value
        XCTAssertEqual(repository.callCount, 1)
    }

    @MainActor
    func test_cancelledViewTaskKeepsRequestForReentry() async {
        let gate = MoversRequestGate()
        let repository = FakeMoversRepository(handler: { try await gate.fetch($0) })
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repository))
        let first = Task { await vm.loadIfNeeded() }
        await waitForRequests(1, gate)
        first.cancel()
        let started = expectation(description: "reentry joined")
        let reentry = Task {
            started.fulfill()
            await vm.loadIfNeeded()
        }
        await fulfillment(of: [started], timeout: 1)
        await gate.finish(with: [mover("website")])
        await first.value
        await reentry.value
        XCTAssertEqual(repository.callCount, 1)
        guard case .loaded(let movers) = vm.state else { return XCTFail("expected prefetched result") }
        XCTAssertEqual(movers.map(\.id), ["website"])
    }

    @MainActor
    func test_cancelledTransportClearsRequestAndAllowsRetry() async {
        let gate = MoversRequestGate()
        let repository = FakeMoversRepository(handler: { try await gate.fetch($0) })
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repository))
        let first = Task { await vm.loadIfNeeded() }
        await waitForRequests(1, gate)
        await gate.fail(0, error: CancellationError())
        await first.value
        guard case .idle = vm.state else { return XCTFail("expected retryable idle state") }
        let retry = Task { await vm.loadIfNeeded() }
        await waitForRequests(2, gate)
        await gate.finish(with: [mover("website")])
        await retry.value
        XCTAssertEqual(repository.callCount, 2)
        guard case .loaded = vm.state else { return XCTFail("expected restarted load") }
    }

    @MainActor
    func test_supersededPrefetchCannotClearOrReplaceCategoryRequest() async {
        let gate = MoversRequestGate()
        let repository = FakeMoversRepository(handler: { try await gate.fetch($0) })
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repository))
        let prefetch = Task { await vm.loadIfNeeded() }
        await waitForRequests(1, gate)
        let selection = Task { await vm.select(.sports) }
        await waitForRequests(2, gate)
        await gate.complete(0, with: [mover("all")])
        await prefetch.value
        if case .loading = vm.state {} else { XCTFail("expected current category still loading") }
        let started = expectation(description: "entry joined category")
        let entry = Task {
            started.fulfill()
            await vm.loadIfNeeded()
        }
        await fulfillment(of: [started], timeout: 1)
        await gate.finish(with: [mover("sports")])
        await selection.value
        await entry.value
        XCTAssertEqual(repository.callCount, 2)
        guard case .loaded(let movers) = vm.state else { return XCTFail("expected sports movers") }
        XCTAssertEqual(movers.map(\.id), ["sports"])
        XCTAssertEqual(vm.category, .sports)
    }

    @MainActor
    func test_failedCategoryDoesNotReusePreviousCategoryFreshness() async {
        let gate = MoversRequestGate()
        let repository = FakeMoversRepository(handler: { try await gate.fetch($0) })
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repository))
        let prefetch = Task { await vm.loadIfNeeded() }
        await waitForRequests(1, gate)
        await gate.complete(0, with: [mover("all")])
        await prefetch.value
        let selection = Task { await vm.select(.sports) }
        await waitForRequests(2, gate)
        await gate.fail(1, error: URLError(.notConnectedToInternet))
        await selection.value
        let retry = Task { await vm.loadIfNeeded() }
        await waitForRequests(3, gate)
        await gate.finish(with: [mover("sports")])
        await retry.value
        XCTAssertEqual(repository.callCount, 3)
        guard case .loaded(let movers) = vm.state else { return XCTFail("expected retried category") }
        XCTAssertEqual(movers.map(\.id), ["sports"])
    }

    @MainActor
    func test_entryWhileHotRequestIsPendingReusesBothRequests() async {
        let website = FakeMoversRepository(byTag: [nil: [mover("website")]])
        let gate = MoversRequestGate()
        let vm = BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: website),
                                   fetchHotMovers: { try await gate.fetch($0) })
        let prefetch = Task { await vm.loadIfNeeded() }
        await waitForRequests(1, gate)
        let started = expectation(description: "entry joined hot refresh")
        let entry = Task {
            started.fulfill()
            await vm.loadIfNeeded()
        }
        await fulfillment(of: [started], timeout: 1)
        await gate.finish(with: [mover("hot")])
        await prefetch.value
        await entry.value
        XCTAssertEqual(website.callCount, 1)
        let hotCount = await gate.requestCount()
        XCTAssertEqual(hotCount, 1)
        XCTAssertEqual(vm.hotMovers.map(\.id), ["hot"])
    }

    private func waitForRequests(_ count: Int, _ gate: MoversRequestGate) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        while clock.now < deadline {
            if await gate.requestCount() >= count { return }
            await Task.yield()
        }
        XCTFail("Expected \(count) movers requests")
    }
}

private actor MoversRequestGate {
    private var count = 0
    private var pending: [Int: CheckedContinuation<[Mover], Error>] = [:]
    private var finishedItems: [Mover]?

    func fetch(_ tagID: String?) async throws -> [Mover] {
        let index = count
        count += 1
        if let finishedItems { return finishedItems }
        return try await withCheckedThrowingContinuation { pending[index] = $0 }
    }

    func requestCount() -> Int { count }

    func complete(_ index: Int, with movers: [Mover]) {
        pending.removeValue(forKey: index)?.resume(returning: movers)
    }

    func fail(_ index: Int, error: Error) {
        pending.removeValue(forKey: index)?.resume(throwing: error)
    }

    func finish(with movers: [Mover]) {
        finishedItems = movers
        let continuations = Array(pending.values)
        pending.removeAll()
        for continuation in continuations { continuation.resume(returning: movers) }
    }
}

/// A fake repository that returns canned movers per tag and records how it was called.
private final class FakeMoversRepository: MarketRepository, @unchecked Sendable {
    private let byTag: [String?: [Mover]]
    private let shouldThrow: Bool
    private let handler: (@Sendable (String?) async throws -> [Mover])?
    private let lock = NSLock()
    private var calls = 0
    private var tag: String??
    var callCount: Int { lock.withLock { calls } }
    var lastTag: String?? { lock.withLock { tag } }

    init(byTag: [String?: [Mover]] = [:], shouldThrow: Bool = false,
         handler: (@Sendable (String?) async throws -> [Mover])? = nil) {
        self.byTag = byTag
        self.shouldThrow = shouldThrow
        self.handler = handler
    }

    func movers(tagID: String?) async throws -> [Mover] {
        lock.withLock {
            calls += 1
            tag = tagID
        }
        if let handler { return try await handler(tagID) }
        if shouldThrow { throw NSError(domain: "test", code: 1) }
        return byTag[tagID] ?? []
    }

    // Unused conformance — the protocol's defaults cover the optional methods.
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
}
