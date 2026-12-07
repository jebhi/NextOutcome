import XCTest
import Foundation
import MarketsDomain
import SharedDomain
@testable import MarketsPresentation

private actor CommentPagingRepository: MarketRepository {
    struct Request: Equatable, Sendable {
        let scope: CommentScope
        let sort: CommentSort
        let holdersOnly: Bool
        let offset: Int
    }
    private(set) var requests: [Request] = []
    private var pending: [Int: CheckedContinuation<Page<Comment>, Error>] = [:]
    private var totalCount: Int?
    private var countFailure = false
    private(set) var countScopes: [CommentScope] = []

    func setTotalCount(_ count: Int?, fails: Bool = false) {
        totalCount = count
        countFailure = fails
    }
    func commentCount(scope: CommentScope) async throws -> Int? {
        countScopes.append(scope)
        if countFailure { throw URLError(.notConnectedToInternet) }
        return totalCount
    }

    func commentsPage(scope: CommentScope, sort: CommentSort, holdersOnly: Bool, offset: Int, limit: Int) async throws -> Page<Comment> {
        let index = requests.count
        requests.append(.init(scope: scope, sort: sort, holdersOnly: holdersOnly, offset: offset))
        return try await withCheckedThrowingContinuation { pending[index] = $0 }
    }
    func complete(_ index: Int, items: [Comment], cursor: String? = nil) {
        pending.removeValue(forKey: index)?.resume(returning: Page(items: items, nextCursor: cursor))
    }
    func fail(_ index: Int) { pending.removeValue(forKey: index)?.resume(throwing: URLError(.notConnectedToInternet)) }
    func requestCount() -> Int { requests.count }

    func fetchEvents(cursor: String?, tagID: String?, sort: EventSort, status: EventStatus, period: EventPeriod) async throws -> Page<Event> { Page(items: [], nextCursor: nil) }
    func fetchEvents(seriesID: String, status: EventStatus) async throws -> [Event] { [] }
    func fetchGameResults(eventIDs: [String]) async throws -> [String: GameResult] { [:] }
    func fetchMarkets(cursor: String?) async throws -> Page<Market> { Page(items: [], nextCursor: nil) }
    func fetchEvent(slug: String) async throws -> Event { throw URLError(.badServerResponse) }
    func searchMarkets(query: String) async throws -> [Market] { [] }
    func fetchTags() async throws -> [Tag] { [] }
    func holders(conditionId: String) async throws -> [Holder] { [] }
    func comments(eventID: String, sort: CommentSort, holdersOnly: Bool) async throws -> [Comment] { [] }
    func trades(conditionId: String) async throws -> [ActivityTrade] { [] }
}

@MainActor
final class CommentPagingViewModelTests: XCTestCase {
    private func model(_ repository: CommentPagingRepository) -> SocialStripViewModel {
        .init(eventID: "event-1", conditionId: "condition-1",
              fetchComments: FetchCommentsUseCase(repository: repository),
              fetchHolders: FetchHoldersUseCase(repository: repository),
              fetchActivity: FetchActivityTradesUseCase(repository: repository),
              fetchCommenterPositions: FetchCommenterPositionsUseCase(repository: repository))
    }
    private func comment(_ id: String, likes: Int = 0) -> Comment {
        .init(id: id, authorName: "Test author", avatarURL: nil, createdAt: nil, body: "Test comment " + id, likeCount: likes)
    }
    private func waitForRequests(_ count: Int, _ repository: CommentPagingRepository) async {
        let clock = ContinuousClock(), deadline = ContinuousClock().now.advanced(by: .seconds(3))
        while clock.now < deadline {
            if await repository.requestCount() >= count { return }
            await Task.yield()
        }
        XCTFail("Expected \(count) comment requests")
    }
    private func items(_ model: SocialStripViewModel) -> [Comment] {
        if case .loaded(let items) = model.commentsState { return items }
        return []
    }

    func testFirstPageMapsTheServerTotalWithoutReplacingPreviewRows() async throws {
        let repository = CommentPagingRepository()
        await repository.setTotalCount(25_369)
        let useCase = FetchCommentsUseCase(repository: repository)
        let request = Task { try await useCase.page(scope: .series(id: "11433")) }
        await waitForRequests(1, repository)
        await repository.complete(0, items: [comment("first"), comment("reply")], cursor: "20")
        let page = try await request.value
        XCTAssertEqual(page.totalCount, 25_369)
        XCTAssertEqual(page.items.map(\.id), ["first", "reply"])
        XCTAssertEqual(page.nextCursor, "20")
        let countScopes = await repository.countScopes
        XCTAssertEqual(countScopes, [.series(id: "11433")])
    }

    func testCountFailureKeepsSuccessfulCommentsAndAnUnknownTotal() async throws {
        let repository = CommentPagingRepository()
        await repository.setTotalCount(nil, fails: true)
        let request = Task { try await FetchCommentsUseCase(repository: repository).page(scope: .event(id: "1")) }
        await waitForRequests(1, repository)
        await repository.complete(0, items: [comment("first")])
        let page = try await request.value
        XCTAssertEqual(page.items.first?.id, "first")
        XCTAssertNil(page.totalCount)
    }

    func testLaterPagesAndHolderFiltersDoNotClaimAnUnfilteredTotal() async throws {
        let repository = CommentPagingRepository()
        await repository.setTotalCount(25_369)
        let useCase = FetchCommentsUseCase(repository: repository)
        let later = Task { try await useCase.page(scope: .event(id: "1"), offset: 20) }
        await waitForRequests(1, repository)
        await repository.complete(0, items: [comment("later")])
        let laterPage = try await later.value
        XCTAssertNil(laterPage.totalCount)
        let holders = Task { try await useCase.page(scope: .event(id: "1"), holdersOnly: true) }
        await waitForRequests(2, repository)
        await repository.complete(1, items: [comment("holder")])
        let holdersPage = try await holders.value
        XCTAssertNil(holdersPage.totalCount)
        let countScopes = await repository.countScopes
        XCTAssertTrue(countScopes.isEmpty)
    }

    func testPagesDeduplicateAndUpdateAnExistingRecord() async {
        let repository = CommentPagingRepository(), model = model(repository)
        let first = Task { await model.loadIfNeeded(.comments) }
        await waitForRequests(1, repository)
        await repository.complete(0, items: [comment("a"), comment("b")], cursor: "20")
        await first.value
        let second = Task { await model.loadMoreComments() }
        await waitForRequests(2, repository)
        await repository.complete(1, items: [comment("b", likes: 4), comment("c")])
        await second.value
        XCTAssertEqual(items(model).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(items(model).first { $0.id == "b" }?.likeCount, 4)
        XCTAssertFalse(model.hasMoreComments)
        XCTAssertFalse(model.isLoadingMoreComments)
        let requests = await repository.requests
        XCTAssertEqual(requests[1].offset, 20)
    }

    func testOldSortResponseCannotReplaceTheLatestFilter() async {
        let repository = CommentPagingRepository(), model = model(repository)
        let first = Task { await model.loadIfNeeded(.comments) }
        await waitForRequests(1, repository)
        model.commentSort = .mostLiked
        model.commentsHoldersOnly = true
        await waitForRequests(2, repository)
        await repository.complete(1, items: [comment("latest")], cursor: "20")
        let deadline = ContinuousClock().now.advanced(by: .seconds(3))
        while items(model).isEmpty, ContinuousClock().now < deadline { await Task.yield() }
        XCTAssertFalse(items(model).isEmpty)
        await repository.complete(0, items: [comment("stale")])
        await first.value
        XCTAssertEqual(items(model).map(\.id), ["latest"])
        XCTAssertTrue(model.hasMoreComments)
        let requests = await repository.requests
        XCTAssertEqual(requests[1].sort, .mostLiked)
        XCTAssertTrue(requests[1].holdersOnly)
    }

    func testScopeChangesStayLazyAndIgnoreTheOldEventResponse() async {
        let repository = CommentPagingRepository(), model = model(repository)
        let first = Task { await model.loadIfNeeded(.comments) }
        await waitForRequests(1, repository)
        model.setCommentScope(.series(id: "99"))
        let countAfterScopeChange = await repository.requestCount()
        XCTAssertEqual(countAfterScopeChange, 1)
        let second = Task { await model.loadIfNeeded(.comments) }
        await waitForRequests(2, repository)
        await repository.complete(1, items: [comment("series")])
        await second.value
        await repository.complete(0, items: [comment("event")])
        await first.value
        XCTAssertEqual(items(model).map(\.id), ["series"])
        let requests = await repository.requests
        XCTAssertEqual(requests[1].scope, .series(id: "99"))
    }

    func testFailedRefreshPreservesLoadedContentAndPagination() async {
        let repository = CommentPagingRepository(), model = model(repository)
        let first = Task { await model.loadIfNeeded(.comments) }
        await waitForRequests(1, repository)
        await repository.complete(0, items: [comment("a")], cursor: "20")
        await first.value
        let refresh = Task { await model.refreshComments() }
        await waitForRequests(2, repository)
        XCTAssertTrue(model.isRefreshingComments)
        XCTAssertEqual(items(model).map(\.id), ["a"])
        await repository.fail(1)
        await refresh.value
        XCTAssertEqual(items(model).map(\.id), ["a"])
        XCTAssertTrue(model.hasMoreComments)
        XCTAssertNotNil(model.commentsPageError)
        XCTAssertFalse(model.isRefreshingComments)
    }

    func testCancelledSuccessfulResponseDoesNotLeaveAStuckLoadingState() async {
        let repository = CommentPagingRepository(), model = model(repository)
        let request = Task { await model.loadIfNeeded(.comments) }
        await waitForRequests(1, repository)
        request.cancel()
        await repository.complete(0, items: [comment("cancelled")])
        await request.value
        guard case .idle = model.commentsState else { return XCTFail("Cancelled request must return to idle") }
    }
}
