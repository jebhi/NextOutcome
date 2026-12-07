import XCTest
import Foundation
import Observation
@testable import MarketsPresentation
import MarketsDomain
import SharedDomain

final class SearchViewModelTests: XCTestCase {
    @MainActor
    func testInactiveSearchKeepsQueryAndResumesOnlyWhenActivated() async throws {
        let repository = RecordingSearchRepository()
        let model = SearchViewModel(searchEvents: SearchEventsUseCase(repository: repository))
        model.setActive(false)
        model.queryChanged("Bitcoin")
        try await Task.sleep(for: .milliseconds(350))
        guard case .idle = model.state else { return XCTFail("Hidden search must remain idle") }
        XCTAssertEqual(model.query, "Bitcoin")
        var searchCount = await repository.searchCount()
        XCTAssertEqual(searchCount, 0, "A hidden search must not start a request")

        model.setActive(true)
        await waitForEmpty(model)
        searchCount = await repository.searchCount()
        XCTAssertEqual(searchCount, 1, "Reactivating a pending query must start one request")
    }

    @MainActor
    func testInFlightSearchCancelsWhenHiddenAndResumesOnce() async {
        let repository = RecordingSearchRepository(holdsFirstSearch: true)
        let model = SearchViewModel(searchEvents: SearchEventsUseCase(repository: repository))
        model.queryChanged("Bitcoin")

        await waitForSearchCount(1, in: repository)
        model.setActive(false)
        await waitForCancelledSearchCount(1, in: repository)

        model.setActive(true)
        await waitForEmpty(model)

        let searchCount = await repository.searchCount()
        XCTAssertEqual(searchCount, 2, "An interrupted request must resume with one replacement request")
    }

    @MainActor
    func testTabRoundTripRetainsCompletedResultsWithoutAnotherLoadingState() async throws {
        let repository = RecordingSearchRepository()
        let model = SearchViewModel(searchEvents: SearchEventsUseCase(repository: repository))
        model.queryChanged("Bitcoin")
        await waitForEmpty(model)
        var searchCount = await repository.searchCount()
        XCTAssertEqual(searchCount, 1)

        let stateChange = SearchStateChangeFlag()
        withObservationTracking {
            _ = model.state
        } onChange: {
            stateChange.set()
        }

        for _ in 0..<3 {
            model.setActive(false)
            model.setActive(true)
            model.setActive(true)
            model.queryChanged("Bitcoin")
        }
        try await Task.sleep(for: .milliseconds(350))

        XCTAssertFalse(stateChange.wasSet, "Returning to a completed search must not invalidate its results after the debounce")
        guard case .empty = model.state else { return XCTFail("Completed query must retain its results state") }
        XCTAssertEqual(model.query, "Bitcoin")
        searchCount = await repository.searchCount()
        XCTAssertEqual(searchCount, 1, "Tab round-trips must not repeat a completed search")
    }

    @MainActor
    func testClearingHiddenQueryPreventsItFromResuming() async throws {
        let model = SearchViewModel(searchEvents: .stub)
        model.setActive(false)
        model.queryChanged("Bitcoin")
        model.queryChanged("")
        model.setActive(true)
        try await Task.sleep(for: .milliseconds(350))
        guard case .idle = model.state else { return XCTFail("Cleared query must remain idle") }
    }

    @MainActor
    private func waitForEmpty(_ model: SearchViewModel) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if case .empty = model.state { return }
            do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        }
        XCTFail("Search should complete with the stub's empty result")
    }

    private func waitForSearchCount(_ expectedCount: Int, in repository: RecordingSearchRepository) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if await repository.searchCount() == expectedCount { return }
            do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        }
        XCTFail("Search should start before the deadline")
    }

    private func waitForCancelledSearchCount(_ expectedCount: Int, in repository: RecordingSearchRepository) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if await repository.cancelledSearchCount() == expectedCount { return }
            do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
        }
        XCTFail("Hidden search should cancel the in-flight repository request")
    }
}

private actor RecordingSearchRepository: MarketRepository {
    private let holdsFirstSearch: Bool
    private var searchQueries: [String] = []
    private var cancelledSearches = 0

    init(holdsFirstSearch: Bool = false) {
        self.holdsFirstSearch = holdsFirstSearch
    }

    func searchCount() -> Int { searchQueries.count }
    func cancelledSearchCount() -> Int { cancelledSearches }

    func fetchEvents(cursor: String?, tagID: String?, sort: EventSort, status: EventStatus, period: EventPeriod) async throws -> Page<Event> {
        Page(items: [], nextCursor: nil)
    }

    func fetchEvents(seriesID: String, status: EventStatus) async throws -> [Event] { [] }
    func fetchGameResults(eventIDs: [String]) async throws -> [String: GameResult] { [:] }

    func fetchMarkets(cursor: String?) async throws -> Page<Market> {
        Page(items: [], nextCursor: nil)
    }

    func fetchEvent(slug: String) async throws -> Event { fatalError("Unused in search tests") }
    func searchMarkets(query: String) async throws -> [Market] { [] }
    func searchEvents(query: String) async throws -> [Event] {
        searchQueries.append(query)
        if holdsFirstSearch && searchQueries.count == 1 {
            do {
                try await Task.sleep(for: .seconds(10))
            } catch {
                cancelledSearches += 1
                throw error
            }
        }
        return []
    }

    func fetchTags() async throws -> [Tag] { [] }
    func holders(conditionId: String) async throws -> [Holder] { [] }
    func comments(eventID: String, sort: CommentSort, holdersOnly: Bool) async throws -> [Comment] { [] }
    func trades(conditionId: String) async throws -> [ActivityTrade] { [] }
}

private final class SearchStateChangeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        defer { lock.unlock() }
        value = true
    }

    var wasSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
