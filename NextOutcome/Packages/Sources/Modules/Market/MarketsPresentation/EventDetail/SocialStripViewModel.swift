import Foundation
import Observation
import MarketsDomain
import SharedDomain

/// The four inner tabs of an event's social strip.
public enum SocialTab: String, CaseIterable, Sendable {
    case comments, holders, positions, activity

    /// The tab's display title.
    public var title: String {
        switch self {
        case .comments: return "Comments"
        case .holders: return "Top Holders"
        case .positions: return "Positions"
        case .activity: return "Activity"
        }
    }
}

/// One selectable candidate/outcome market, for the Top Holders/Positions/Activity
/// per-candidate picker on multi-market events (e.g. each country in "World Cup Winner").
public struct SocialCandidate: Identifiable, Hashable, Sendable {
    /// The market id (also this candidate's identity).
    public let id: String
    /// The display label (the market's `groupItemTitle`, falling back to its question).
    public let title: String
    /// The market's condition id, used for holders/positions/activity lookups.
    public let conditionId: String
}

/// A minimum-trade-size filter option for the Activity tab.
public enum ActivityMinAmount: CaseIterable, Sendable {
    case none, ten, hundred, thousand, tenThousand, hundredThousand

    /// The menu label.
    public var title: String {
        switch self {
        case .none:            return "None"
        case .ten:              return "$10"
        case .hundred:          return "$100"
        case .thousand:         return "$1,000"
        case .tenThousand:      return "$10,000"
        case .hundredThousand:  return "$100,000"
        }
    }

    /// The USD threshold a trade's notional (`size * price`) must meet, or `nil` for no filter.
    public var threshold: Decimal? {
        switch self {
        case .none:             return nil
        case .ten:              return 10
        case .hundred:          return 100
        case .thousand:         return 1_000
        case .tenThousand:      return 10_000
        case .hundredThousand:  return 100_000
        }
    }
}

/// Drives the Comments · Top Holders · Positions · Activity strip below an event's rules.
/// Each tab fetches lazily, only on its first visit — `Positions` never fetches; it's a
/// static empty state (portfolio data arrives in a later release). Holders/Activity are
/// scoped to whichever candidate market is selected (see `candidates`/`selectedCandidateID`).
@MainActor
@Observable
public final class SocialStripViewModel {
    /// The currently-selected inner tab.
    public var selectedTab: SocialTab = .comments
    /// The comments tab's load state.
    public private(set) var commentsState: LoadState<[Comment]> = .idle
    /// The aggregate discussion total for the active scope, when available.
    public private(set) var commentsTotalCount: Int?
    public private(set) var commentScope: CommentScope
    public private(set) var isLoadingMoreComments = false
    public private(set) var isRefreshingComments = false
    public private(set) var commentsPageError: String?
    public var hasMoreComments: Bool { nextCommentsCursor != nil }
    @ObservationIgnored private var nextCommentsCursor: String?
    @ObservationIgnored private var commentsRequestID = 0
    @ObservationIgnored private var commentsReloadTask: Task<Void, Never>?
    @ObservationIgnored private var reportedCommentCounts: [CommentScope: Int] = [:]
    @ObservationIgnored private var fallbackEventID: String?
    @ObservationIgnored private var fallbackEventCommentCount: Int?

    private struct CommentsRequest: Equatable {
        let scope: CommentScope
        let sort: CommentSort
        let holdersOnly: Bool
    }
    private var commentsRequest: CommentsRequest { .init(scope: commentScope, sort: commentSort, holdersOnly: commentsHoldersOnly) }
    /// The holders tab's load state.
    public private(set) var holdersState: LoadState<[Holder]> = .idle
    /// The activity tab's load state.
    public private(set) var activityState: LoadState<[ActivityTrade]> = .idle

    /// The comment sort order. Changing it resets and immediately re-fetches — the view's
    /// `.task(id: selectedTab)` only restarts on a *tab* change, so a filter change here
    /// must kick off its own reload rather than rely on that task to notice.
    public var commentSort: CommentSort = .newest {
        didSet {
            guard commentSort != oldValue else { return }
            invalidateComments()
            commentsReloadTask = Task { [weak self] in await self?.loadIfNeeded(.comments) }
        }
    }
    /// Whether comments are restricted to commenters holding a position. See `commentSort`
    /// for why this reloads itself instead of waiting on the view's tab-keyed task.
    public var commentsHoldersOnly = false {
        didSet {
            guard commentsHoldersOnly != oldValue else { return }
            invalidateComments()
            commentsReloadTask = Task { [weak self] in await self?.loadIfNeeded(.comments) }
        }
    }

    /// The selectable candidate markets (e.g. one per country), derived from `markets`.
    /// Empty when the event has a single market — the candidate picker hides itself then.
    public let candidates: [SocialCandidate]
    /// The selected candidate's id, or `nil` when there's only one market (no picker shown).
    public var selectedCandidateID: String? {
        didSet {
            guard selectedCandidateID != oldValue else { return }
            holdersState = .idle
            Task { await loadIfNeeded(.holders) }
        }
    }

    /// The condition id to use for holders: the selected candidate's, falling back to the
    /// event's top-market condition id (single-market events, or before selection).
    private var activeConditionId: String? {
        candidates.first { $0.id == selectedCandidateID }?.conditionId ?? conditionId
    }

    /// The Activity tab's own candidate selection, independent of Holders/Positions —
    /// `nil` means "All" (every candidate's trades, merged), which is Activity's default.
    public var selectedActivityCandidateID: String? {
        didSet {
            guard selectedActivityCandidateID != oldValue else { return }
            activityState = .idle
            Task { await loadIfNeeded(.activity) }
        }
    }

    /// The condition id(s) Activity should fetch: a single selected candidate, or every
    /// candidate's when "All" (`nil`) is selected — falling back to the event's top-market
    /// condition id for single-market events (no candidates to pick from).
    private var activityConditionIds: [String] {
        guard !candidates.isEmpty else { return conditionId.map { [$0] } ?? [] }
        if let selectedActivityCandidateID {
            return candidates.first { $0.id == selectedActivityCandidateID }.map { [$0.conditionId] } ?? []
        }
        return candidates.map(\.conditionId)
    }

    /// The Activity tab's minimum-trade-size filter.
    public var activityMinAmount: ActivityMinAmount = .none

    /// Activity trades after applying `activityMinAmount`, for the view to render.
    public var visibleActivityTrades: [ActivityTrade] {
        guard case .loaded(let trades) = activityState else { return [] }
        guard let threshold = activityMinAmount.threshold else { return trades }
        return trades.filter { $0.size * $0.price >= threshold }
    }

    /// The event whose comments are fetched.
    private let eventID: String
    /// The top market's condition id (for holders/activity); may be `nil`.
    private let conditionId: String?
    /// Use case that fetches comments.
    private let fetchComments: FetchCommentsUseCase
    /// Use case that fetches holders.
    private let fetchHolders: FetchHoldersUseCase
    private let holderOutcomes: [String: [Outcome]]
    private var holderRequestID = 0
    /// Use case that fetches activity trades.
    private let fetchActivity: FetchActivityTradesUseCase
    /// Use case that fetches a commenter's positions in the event (the holder badge).
    private let fetchCommenterPositions: FetchCommenterPositionsUseCase
    /// The Activity tab's polling loop (stands in for a real-time feed — see `startActivityPolling`).
    private var activityPollTask: Task<Void, Never>?
    private let fetchMarketPositions: @Sendable (String, MarketPositionFilter, Bool) async throws -> [MarketPosition]

    var defaultPositionConditionId: String? { conditionId }

    func positions(conditionId: String, filter: MarketPositionFilter, ascending: Bool) async throws -> [MarketPosition] {
        try await fetchMarketPositions(conditionId, filter, ascending)
    }

    /// Creates the view model.
    /// - Parameters:
    ///   - eventID: The event whose comments to fetch.
    ///   - conditionId: The top market's condition for holders/activity, if any.
    ///   - markets: The event's markets, used to derive the candidate picker (`candidates`).
    ///     Events with 2+ markets get a picker; single-market events (or an empty list) don't.
    ///   - fetchComments: Comments use case.
    ///   - fetchHolders: Holders use case.
    ///   - fetchActivity: Activity-trades use case.
    ///   - fetchCommenterPositions: Commenter-holdings use case, for the comment badge.
    public init(
        eventID: String,
        conditionId: String?,
        markets: [Market] = [],
        fetchComments: FetchCommentsUseCase,
        fetchHolders: FetchHoldersUseCase,
        fetchActivity: FetchActivityTradesUseCase,
        fetchCommenterPositions: FetchCommenterPositionsUseCase,
        fetchMarketPositions: @escaping @Sendable (String, MarketPositionFilter, Bool) async throws -> [MarketPosition] = { _, _, _ in [] },
        commentScope: CommentScope? = nil
    ) {
        self.eventID = eventID
        self.commentScope = commentScope ?? .event(id: eventID)
        self.conditionId = conditionId
        self.candidates = markets.count > 1
            ? markets.map { SocialCandidate(id: $0.id, title: $0.groupItemTitle ?? $0.question, conditionId: $0.conditionId) }
            : []
        self.fetchComments = fetchComments
        self.fetchHolders = fetchHolders
        self.holderOutcomes = Dictionary(markets.map { ($0.conditionId, $0.outcomes) }, uniquingKeysWith: { first, _ in first })
        self.fetchActivity = fetchActivity
        self.fetchCommenterPositions = fetchCommenterPositions
        self.fetchMarketPositions = fetchMarketPositions
        self.selectedCandidateID = candidates.first?.id
    }

    /// Fetches `proxyWallet`'s positions in this event, for a comment row's holder badge.
    /// Best-effort: returns an empty array on failure (an anonymous/no-position commenter
    /// looks the same as a network hiccup — the badge simply doesn't show).
    public func commenterHoldings(proxyWallet: String) async -> [CommentHolding] {
        (try? await fetchCommenterPositions.execute(proxyWallet: proxyWallet, eventID: eventID)) ?? []
    }

    /// Resolves a holding's condition id to its candidate's display name (e.g. "France"),
    /// falling back to a shortened condition id when the market isn't in `candidates`
    /// (shouldn't normally happen — every holding comes from this event's own markets).
    public func candidateTitle(for holding: CommentHolding) -> String {
        candidates.first { $0.conditionId == holding.conditionId }?.title
            ?? String(holding.conditionId.suffix(6))
    }

    public func setCommentScope(_ scope: CommentScope) {
        guard scope != commentScope else { return }
        commentScope = scope
        invalidateComments()
    }

    /// Supplies an event DTO count as a fallback only for that event's own discussion.
    /// Series discussions use their separately aggregated `Page.totalCount`.
    public func setEventCommentCountFallback(_ count: Int?, eventID: String) {
        guard eventID == self.eventID, commentScope == .event(id: eventID) else { return }
        fallbackEventID = eventID
        fallbackEventCommentCount = count.flatMap { $0 >= 0 ? $0 : nil }
        updateDisplayedCommentCount()
    }

    private func updateDisplayedCommentCount() {
        guard !commentsHoldersOnly else {
            commentsTotalCount = nil
            return
        }
        if let reportedCount = reportedCommentCounts[commentScope] {
            commentsTotalCount = reportedCount
        } else if let fallbackEventID, commentScope == .event(id: fallbackEventID) {
            commentsTotalCount = fallbackEventCommentCount
        } else {
            commentsTotalCount = nil
        }
    }

    private func updateDisplayedCommentCount(with pageTotal: Int?, for request: CommentsRequest, clearsMissingTotal: Bool) {
        guard !request.holdersOnly else {
            commentsTotalCount = nil
            return
        }
        if let pageTotal, pageTotal >= 0 {
            reportedCommentCounts[request.scope] = pageTotal
        } else if clearsMissingTotal {
            reportedCommentCounts.removeValue(forKey: request.scope)
        }
        guard request.scope == commentScope else { return }
        updateDisplayedCommentCount()
    }

    private func invalidateComments() {
        commentsRequestID += 1
        commentsReloadTask?.cancel()
        commentsReloadTask = nil
        commentsState = .idle
        isRefreshingComments = false
        nextCommentsCursor = nil
        isLoadingMoreComments = false
        commentsPageError = nil
        updateDisplayedCommentCount()
    }

    public func cancelCommentRequests() {
        commentsRequestID += 1
        commentsReloadTask?.cancel()
        commentsReloadTask = nil
        isRefreshingComments = false
        isLoadingMoreComments = false
        if case .loading = commentsState { commentsState = .idle }
    }

    public func refreshComments() async {
        guard !isRefreshingComments else { return }
        await loadComments(preservingContent: true)
    }

    private func loadComments(preservingContent: Bool) async {
        guard !Task.isCancelled else { return }
        commentsRequestID += 1
        let generation = commentsRequestID, request = commentsRequest
        let keepsContent: Bool
        if case .loaded = commentsState { keepsContent = preservingContent } else { keepsContent = false }
        if !keepsContent { commentsState = .loading }
        let previousCursor = nextCommentsCursor
        isRefreshingComments = keepsContent
        defer { if generation == commentsRequestID { isRefreshingComments = false } }
        nextCommentsCursor = nil
        isLoadingMoreComments = false
        commentsPageError = nil
        do {
            let page = try await fetchComments.page(scope: request.scope, sort: request.sort, holdersOnly: request.holdersOnly)
            guard generation == commentsRequestID, request == commentsRequest else { return }
            guard !Task.isCancelled else { if !keepsContent { commentsState = .idle } else { nextCommentsCursor = previousCursor }; return }
            let items = Self.uniqueComments(page.items)
            nextCommentsCursor = page.nextCursor
            updateDisplayedCommentCount(with: page.totalCount, for: request, clearsMissingTotal: true)
            commentsState = items.isEmpty ? .empty : .loaded(items)
        } catch {
            guard generation == commentsRequestID, request == commentsRequest else { return }
            if isCancellation(error) {
                if !keepsContent { commentsState = .idle } else { nextCommentsCursor = previousCursor }
            } else if keepsContent {
                nextCommentsCursor = previousCursor
                commentsPageError = "Couldn't refresh comments. Try again."
            } else {
                commentsState = .failed(message: "Couldn't load comments. Check your connection and try again.")
            }
        }
    }

    public func loadMoreComments() async {
        guard let cursor = nextCommentsCursor, let offset = Int(cursor), !isLoadingMoreComments, !isRefreshingComments else { return }
        let generation = commentsRequestID, request = commentsRequest
        isLoadingMoreComments = true
        commentsPageError = nil
        defer { if generation == commentsRequestID { isLoadingMoreComments = false } }
        do {
            let page = try await fetchComments.page(scope: request.scope, sort: request.sort, holdersOnly: request.holdersOnly, offset: offset)
            guard !Task.isCancelled, generation == commentsRequestID, request == commentsRequest else { return }
            let existing: [Comment]
            if case .loaded(let comments) = commentsState { existing = comments } else { existing = [] }
            let items = Self.uniqueComments(existing + page.items)
            nextCommentsCursor = page.nextCursor
            updateDisplayedCommentCount(with: page.totalCount, for: request, clearsMissingTotal: false)
            commentsState = items.isEmpty ? .empty : .loaded(items)
        } catch {
            guard generation == commentsRequestID, request == commentsRequest, !isCancellation(error) else { return }
            commentsPageError = "Couldn't load more comments. Try again."
        }
    }

    private static func uniqueComments(_ comments: [Comment]) -> [Comment] {
        var order: [String] = [], byID: [String: Comment] = [:]
        for comment in comments where !comment.id.isEmpty {
            if byID[comment.id] == nil { order.append(comment.id) }
            byID[comment.id] = comment
        }
        return order.compactMap { byID[$0] }
    }

    /// Fetches `tab`'s content if it hasn't already started loading. Safe to call every
    /// time a tab is shown — a view should call this from `.task(id: selectedTab)`.
    public func loadIfNeeded(_ tab: SocialTab) async {
        guard !Task.isCancelled else { return }
        switch tab {
        case .comments:
            guard case .idle = commentsState else { return }
            await loadComments(preservingContent: false)
        case .holders:
            guard case .idle = holdersState else { return }
            guard let activeConditionId, !activeConditionId.isEmpty else { holdersState = .failed(message: "Public holder data is unavailable."); return }
            holdersState = .loading
            holderRequestID += 1
            let requestID = holderRequestID
            do {
                let items = try await fetchHolders.execute(conditionId: activeConditionId, outcomes: holderOutcomes[activeConditionId] ?? [])
                guard !Task.isCancelled, holderRequestID == requestID, self.activeConditionId == activeConditionId else { return }
                holdersState = items.isEmpty ? .empty : .loaded(items)
            } catch {
                guard holderRequestID == requestID, self.activeConditionId == activeConditionId else { return }
                holdersState = isCancellation(error)
                    ? .idle
                    : .failed(message: "Couldn't load top holders. Check your connection and try again.")
            }
        case .positions:
            return // The Positions view loads when its filters change.
        case .activity:
            guard case .idle = activityState else { return }
            let conditionIds = activityConditionIds
            guard !conditionIds.isEmpty else { activityState = .empty; return }
            activityState = .loading
            do {
                let items = try await fetchMergedActivity(conditionIds)
                activityState = items.isEmpty ? .empty : .loaded(items)
            } catch {
                activityState = isCancellation(error)
                    ? .idle
                    : .failed(message: "Couldn't load activity. Check your connection and try again.")
            }
        }
    }

    /// Fetches trades for one or more condition ids (bounded concurrency of 8 for "All"),
    /// merging and sorting the results newest-first, capped to the top 30.
    private func fetchMergedActivity(_ conditionIds: [String]) async throws -> [ActivityTrade] {
        guard conditionIds.count > 1 else {
            return try await fetchActivity.execute(conditionId: conditionIds[0])
        }
        let cappedIDs = Array(conditionIds.prefix(4))
        let merged = try await withThrowingTaskGroup(of: [ActivityTrade].self) { group in
            var pending = cappedIDs.makeIterator()
            var inFlight = 0
            var all: [ActivityTrade] = []

            func addNext() {
                guard let id = pending.next() else { return }
                inFlight += 1
                group.addTask { (try? await self.fetchActivity.execute(conditionId: id)) ?? [] }
            }
            for _ in 0..<8 { addNext() }
            while inFlight > 0 {
                guard let items = try await group.next() else { break }
                inFlight -= 1
                all += items
                addNext()
            }
            return all
        }
        return Array(merged.sorted { $0.timestamp > $1.timestamp }.prefix(30))
    }

    /// A cancelled fetch (e.g. from a `.task(id: selectedTab)` restart on rapid tab
    /// switching) is not a network failure — it must reset the tab to `.idle` so the
    /// next visit refetches, instead of showing a false "connection error" retry row.
    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if (error as? URLError)?.code == .cancelled { return true }
        return Task.isCancelled
    }

    /// Resets `tab`'s state to `.idle` and re-fetches. Used by the inline retry row.
    public func retry(_ tab: SocialTab) async {
        switch tab {
        case .comments: await refreshComments(); return
        case .holders: holdersState = .idle
        case .activity: activityState = .idle
        case .positions: return
        }
        await loadIfNeeded(tab)
    }

    /// Starts a refresh-on-interval loop standing in for a real-time trades feed (no
    /// documented public WebSocket payload format was available to integrate against —
    /// see the Activity tab's follow-up note). Silently refreshes `activityState` every
    /// few seconds while the Activity tab is open; cancelled by `stopActivityPolling()`.
    public func startActivityPolling() {
        guard activityPollTask == nil else { return }
        activityPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled, let self else { return }
                let conditionIds = self.activityConditionIds
                guard !conditionIds.isEmpty else { continue }
                if let items = try? await self.fetchMergedActivity(conditionIds) {
                    self.activityState = items.isEmpty ? .empty : .loaded(items)
                }
            }
        }
    }

    /// Stops the Activity tab's polling loop (call from `.onDisappear`/tab change).
    public func stopActivityPolling() {
        activityPollTask?.cancel()
        activityPollTask = nil
    }
}
