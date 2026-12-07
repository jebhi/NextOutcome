//
//  EventListViewModel.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation
import Observation
import MarketsDomain
import SharedDomain
import DesignSystem

/// Drives the main markets feed: loads a paginated list of events, exposes category and
/// trending-chip filters, sort/status options, and a client-side "hide sports" toggle.
@MainActor
@Observable
public final class EventListViewModel {
    /// What the feed is currently showing.
    public enum State {
        /// Nothing loaded yet.
        case idle
        /// Loading the first page.
        case loading
        /// Loaded events.
        case loaded([Event])
        /// No events for the current filters.
        case empty
        /// The load failed, with a user-facing message.
        case failed(String)
    }

    /// The current feed state.
    public private(set) var state: State = .idle { didSet { invalidateFeedProjection() } }
    /// Published when the main page finishes, before optional featured data.
    public private(set) var launchLoadOutcome: LaunchLoadOutcome?
    /// Whether a "load more" page fetch is in flight.
    public private(set) var isLoadingMore = false

    /// The tag id of the selected category, or `nil` for the unfiltered feed.
    public private(set) var selectedTagID: String? { didSet { invalidateFeedProjection() } }

    /// The selected category's sub-topic chips — Gamma's own carousel row for that category
    /// (e.g. Politics's "Trump / Trump Daily / Midterms"), in the server's rank order.
    /// `selectedSubTopicTagID == nil` means "All", the synthetic leading chip.
    public private(set) var subTopicChips: [Tag] = []
    public private(set) var selectedSubTopicTagID: String?
    public private(set) var selectedSubTopicTagIDs: Set<String> = [] { didSet { invalidateFeedProjection() } }
    private var topicCursors: [String: String] = [:]
    private var loadGeneration = 0
    private var isRefreshing = false
    private var currentCategory: HubTab = .all

    /// Whether the sub-topic chip row has anything to show. Purely data-driven: several
    /// categories genuinely have no sub-topics and simply don't render the row. It's always
    /// visible (non-collapsible) once populated — the collapsible control is the advanced
    /// filter row instead (see `filterRowVisible`).
    public var showsSubTopicChips: Bool { !subTopicChips.isEmpty }

    /// The tag actually sent to the API: the sub-topic chip when one is active, else the
    /// category tag. Pagination reads the same value, so `loadMore` follows the chip filter.
    private var effectiveTagID: String? { selectedSubTopicTagID ?? selectedTagID }

    public var showsStatusFilter: Bool { currentCategory != .live && currentCategory != .newest }
    public var showsSortFilter: Bool { currentCategory != .newest }

    /// The sort options offered in the secondary filter row. Which subset is offered
    /// depends on `status` — see `options(for:)`.
    public enum MarketSort: String, CaseIterable {
        case volume24h, volume1wk, volume1mo, volumeTotal, liquidity, newest, endingSoon, competitive, closedTime
        /// The menu label for this sort.
        public var title: String {
            switch self {
            case .volume24h:   return "24hr Volume"
            case .volume1wk:   return "Weekly Volume"
            case .volume1mo:   return "Monthly Volume"
            case .volumeTotal: return "Total Volume"
            case .liquidity:   return "Liquidity"
            case .newest:      return "Newest"
            case .endingSoon:  return "Ending Soon"
            case .competitive: return "Competitive"
            case .closedTime:  return "Closed Time"
            }
        }

        /// The sort options to offer for a given status: resolved events sort by close
        /// time or total volume; active/all events get the full live-market sort set.
        public static func options(for status: MarketStatus) -> [MarketSort] {
            switch status {
            case .resolved: return [.closedTime, .volumeTotal]
            case .active, .all: return [.volume24h, .volumeTotal, .liquidity, .newest, .endingSoon, .competitive]
            }
        }
    }

    /// The status filter offered in the secondary filter row.
    public enum MarketStatus: String, CaseIterable {
        case active, resolved, all
        /// The menu label for this status.
        public var title: String {
            switch self {
            case .active:   return "Active"
            case .resolved: return "Resolved"
            case .all:      return "All"
            }
        }
    }

    /// The "created within" time-window filter offered in the secondary filter row.
    public enum MarketPeriod: String, CaseIterable {
        case daily, weekly, monthly, all
        /// The menu label for this period.
        public var title: String {
            switch self {
            case .daily:   return "Daily"
            case .weekly:  return "Weekly"
            case .monthly: return "Monthly"
            case .all:     return "All"
            }
        }
    }

    /// The active sort order.
    public private(set) var sort: MarketSort = .volume24h { didSet { invalidateFeedProjection() } }
    /// The active status filter.
    public private(set) var status: MarketStatus = .active { didSet { invalidateFeedProjection() } }
    /// The active "created within" period filter.
    public private(set) var period: MarketPeriod = .all { didSet { invalidateFeedProjection() } }
    /// Whether the collapsible advanced-filter row (sort/status/period/hide toggles) is shown.
    public private(set) var filterRowVisible: Bool = false
    /// Toggles visibility of the collapsible advanced-filter row.
    public func toggleFilterRowVisible() { filterRowVisible.toggle() }
    /// Whether sports events are hidden client-side.
    public private(set) var hideSports: Bool = false { didSet { invalidateFeedProjection() } }
    /// Whether crypto events are hidden client-side.
    public private(set) var hideCrypto: Bool = false { didSet { invalidateFeedProjection() } }
    /// Whether earnings events are hidden client-side.
    public private(set) var hideEarnings: Bool = false { didSet { invalidateFeedProjection() } }

    /// Polymarket's curated featured list, in editorial rank order. Loaded best-effort —
    /// a failure leaves this empty and the feed renders exactly as it did before.
    public private(set) var featuredEvents: [Event] = [] { didSet { invalidateFeedProjection() } }

    /// Hot markets belonging to the parent major category (`selectedSubTopicTagIDs.isEmpty`),
    /// preserved across sub-topic switches so the top Hot carousel never disappears or swaps
    /// to sub-topic events.
    private var categoryHotEvents: [Event] = [] { didSet { invalidateFeedProjection() } }

    private struct FeedProjection {
        let hot: [Event]
        let feed: [Event]
    }
    @ObservationIgnored private var cachedFeedProjection: FeedProjection?
    private var feedProjectionRevision = 0

    private func invalidateFeedProjection() {
        cachedFeedProjection = nil
        feedProjectionRevision &+= 1
    }

    /// Whether the curated rows apply right now.
    ///
    /// Only on the default feed — no category or sub-topic, default sort/status.
    /// Mirrors the web's `visibilityRules: [{ type: "default-feed" }]`: a curated ranking is
    /// meaningless once the user has asked for something specific.
    private var showsFeatured: Bool {
        currentCategory == .all && selectedTagID == nil
            && selectedSubTopicTagIDs.isEmpty
            && sort == .volume24h
            && status == .active
            && period == .all
    }

    /// Whether an event survives the hide-sports/crypto/earnings toggles.
    private func passesHideFilters(_ event: Event) -> Bool {
        if hideSports && HomeCardKind.isSports(event) { return false }
        if hideCrypto && HomeCardKind.isCrypto(event) { return false }
        if hideEarnings && HomeCardKind.isEarnings(event) { return false }
        return true
    }

    /// The events actually displayed, with the carousel followed by the feed.
    public var visibleEvents: [Event] {
        let projection = feedProjection
        return projection.hot + projection.feed
    }

    /// Real active events ranked by trailing-24h volume for the parent major category,
    /// kept stable while switching sub-topics so the top carousel never blinks out.
    public var hotEvents: [Event] {
        if !selectedSubTopicTagIDs.isEmpty {
            return categoryHotEvents
        }
        let currentHot = feedProjection.hot
        return currentHot.isEmpty ? categoryHotEvents : currentHot
    }
    public var feedEvents: [Event] { feedProjection.feed }

    private var feedProjection: FeedProjection {
        // Every read observes the revision, including a cache hit after a tab switch.
        // Cache storage itself is ignored so filling it cannot invalidate a rendering body.
        _ = feedProjectionRevision
        if let cachedFeedProjection { return cachedFeedProjection }
        #if canImport(os)
        let signpost = Perf.renderPath.beginInterval(Perf.visibleEventsHome)
        defer { Perf.renderPath.endInterval(Perf.visibleEventsHome, signpost) }
        #endif
        guard case .loaded(let events) = state else {
            return FeedProjection(hot: categoryHotEvents, feed: [])
        }
        // Keep the server's sort position, but a newer page can close an earlier row.
        let latest = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        var seen = Set<Event.ID>()
        let filtered = events.compactMap { item -> Event? in
            guard seen.insert(item.id).inserted, let event = latest[item.id], shouldDisplay(event) else { return nil }
            return event
        }
        if !selectedSubTopicTagIDs.isEmpty {
            // Sub-topic selected: keep parent category's hot markets at the top and show
            // all matching sub-topic events in the feed below.
            let projection = FeedProjection(hot: categoryHotEvents, feed: filtered)
            cachedFeedProjection = projection
            return projection
        }
        let featured = showsFeatured ? featuredEvents.map { latest[$0.id] ?? $0 }.filter(shouldDisplay) : []
        let hot = HotMarketSelection.events(filtered + featured)
        let hotIDs = Set(hot.map(\.id))
        let feed = filtered.filter { !hotIDs.contains($0.id) }
        let projection = FeedProjection(hot: hot, feed: feed)
        cachedFeedProjection = projection
        return projection
    }

    private func captureCategoryHotEventsIfUnfiltered() {
        guard selectedSubTopicTagIDs.isEmpty, case .loaded = state else { return }
        let hot = feedProjection.hot
        if !hot.isEmpty {
            categoryHotEvents = hot
        }
    }

    private func shouldDisplay(_ event: Event) -> Bool {
        (status != .active || event.hasOpenTrading) && passesHideFilters(event)
    }

    /// Apply a category rail selection. Idempotent: re-applying the current category (e.g.
    /// when the list view remounts after the World Cup hub was shown) does not refetch
    /// unless the VM has never loaded.
    public func apply(category: HubTab) async {
        let isInitial: Bool = {
            switch state {
            case .idle, .failed: return true
            default: return false
            }
        }()
        guard category != currentCategory || category.tagID != selectedTagID || isInitial else { return }
        if category == .newest { sort = .newest; status = .active }
        else if currentCategory == .newest { sort = .volume24h }
        if category == .live { status = .active }
        currentCategory = category

        // A sub-topic belongs to the category it came from, so switching category always
        // drops it — otherwise Politics's "Midterms" would survive into Tech.
        selectedSubTopicTagID = nil
        selectedSubTopicTagIDs = []
        categoryHotEvents = []
        topicCursors = [:]
        selectedTagID = category.tagID

        subTopicChips = []
        async let chips: Void = loadSubTopicChips(for: category)

        nextCursor = nil
        await load()
        await chips
    }

    /// Loads the sub-topic carousel for `category`. Best-effort: a failure just leaves the row
    /// hidden. Cheap to call repeatedly — the repository caches each row by slug.
    private func loadSubTopicChips(for category: HubTab) async {
        guard category != .live, category != .newest else { return }
        let chips = (try? await fetchRelatedTags.execute(slug: category.id)) ?? []
        guard currentCategory == category else { return }
        subTopicChips = chips
    }

    /// Synchronously updates the selected sub-topic chip so SwiftUI animations capture the
    /// capsule transition immediately before the async fetch begins.
    @discardableResult
    public func setSubTopicSelection(tagID: String?) -> Bool {
        let nextSet: Set<String> = tagID.map { [$0] } ?? []
        guard tagID != selectedSubTopicTagID || selectedSubTopicTagIDs != nextSet else { return false }
        selectedSubTopicTagID = tagID
        selectedSubTopicTagIDs = nextSet
        topicCursors = [:]
        nextCursor = nil
        return true
    }

    /// Select a sub-topic chip (nil = "All") and reload from the top.
    public func selectSubTopicChip(tagID: String?) async {
        guard setSubTopicSelection(tagID: tagID) else { return }
        await load()
    }

    public func toggleSubTopic(tagID: String) async {
        let next: String? = selectedSubTopicTagID == tagID ? nil : tagID
        await selectSubTopicChip(tagID: next)
    }

    /// Changes the sort order and reloads from the top.
    public func setSort(_ newSort: MarketSort) async {
        guard showsSortFilter, newSort != sort else { return }
        sort = newSort
        nextCursor = nil
        await load()
    }

    /// Changes the status filter and reloads from the top. Clamps `sort` into the option
    /// set valid for the new status (e.g. switching to Resolved falls back to Closed Time).
    public func setStatus(_ newStatus: MarketStatus) async {
        guard showsStatusFilter, newStatus != status else { return }
        status = newStatus
        let validSorts = MarketSort.options(for: newStatus)
        if !validSorts.contains(sort) { sort = validSorts[0] }
        nextCursor = nil
        await load()
    }

    /// Changes the "created within" period filter and reloads from the top.
    public func setPeriod(_ newPeriod: MarketPeriod) async {
        guard newPeriod != period else { return }
        period = newPeriod
        nextCursor = nil
        await load()
    }

    /// Resets sort/status/period/hide filters and search query to their defaults and reloads.
    public func clearFilters() async {
        sort = currentCategory == .newest ? .newest : .volume24h
        status = .active
        period = .all
        hideSports = false
        hideCrypto = false
        hideEarnings = false
        nextCursor = nil
        selectedSubTopicTagID = nil
        selectedSubTopicTagIDs = []
        topicCursors = [:]
        await load()
    }

    /// Toggles the client-side hide-sports filter (no refetch — `visibleEvents` re-filters).
    public func toggleHideSports() { hideSports.toggle() }
    /// Toggles the client-side hide-crypto filter (no refetch — `visibleEvents` re-filters).
    public func toggleHideCrypto() { hideCrypto.toggle() }
    /// Toggles the client-side hide-earnings filter (no refetch — `visibleEvents` re-filters).
    public func toggleHideEarnings() { hideEarnings.toggle() }

    /// Whether any client-side hide filter is active (used to decide whether `loadMore`
    /// should keep fetching extra pages to compensate for filtered-out items).
    private var anyHideFilterActive: Bool { hideSports || hideCrypto || hideEarnings }

    /// The cursor for the next page, or `nil` at the end.
    private var nextCursor: String?
    /// Whether another page is available.
    public var hasMore: Bool { selectedSubTopicTagIDs.isEmpty ? nextCursor != nil : !topicCursors.isEmpty }

    /// Use case that fetches event pages.
    private let fetchEvents: FetchEventsUseCase
    /// Use case that fetches a category's sub-topic chip row.
    private let fetchRelatedTags: FetchRelatedTagsUseCase
    /// Use case that loads the curated featured list pinned above the default feed.
    private let fetchFeaturedEvents: FetchFeaturedEventsUseCase

    /// Creates the view model.
    /// - Parameters:
    ///   - fetchEvents: Loads event pages.
    ///   - fetchRelatedTags: Loads the selected category's sub-topic chips.
    ///   - fetchFeaturedEvents: Loads the curated featured rows.
    public init(
        fetchEvents: FetchEventsUseCase,
        fetchRelatedTags: FetchRelatedTagsUseCase,
        fetchFeaturedEvents: FetchFeaturedEventsUseCase
    ) {
        self.fetchEvents = fetchEvents
        self.fetchRelatedTags = fetchRelatedTags
        self.fetchFeaturedEvents = fetchFeaturedEvents
    }

    /// The domain sort corresponding to the selected `MarketSort`.
    private var domainSort: EventSort {
        switch sort {
        case .volume24h:   return .volume24h
        case .volume1wk:   return .volume1wk
        case .volume1mo:   return .volume1mo
        case .volumeTotal: return .volumeTotal
        case .liquidity:   return .liquidity
        case .newest:      return .newest
        case .endingSoon:  return .endingSoon
        case .competitive: return .competitive
        case .closedTime:  return .closedTime
        }
    }

    /// The domain status corresponding to the selected `MarketStatus`.
    private var domainStatus: EventStatus {
        if currentCategory == .live { return .live }
        switch status {
        case .active:   return .active
        case .resolved: return .resolved
        case .all:      return .all
        }
    }

    /// The domain period corresponding to the selected `MarketPeriod`.
    private var domainPeriod: EventPeriod {
        switch period {
        case .daily:   return .daily
        case .weekly:  return .weekly
        case .monthly: return .monthly
        case .all:     return .all
        }
    }

    /// Loads the first page for the current filters, and the curated rows alongside it.
    public func load() async { await load(isManualRefresh: false) }

    private func load(isManualRefresh: Bool) async {
        launchLoadOutcome = nil
        loadGeneration += 1
        let generation = loadGeneration
        let keepsFeed: Bool
        if case .loaded = state { keepsFeed = isManualRefresh } else { keepsFeed = false }
        isRefreshing = keepsFeed
        defer {
            if generation == loadGeneration {
                isRefreshing = false
                if case .loading = state { state = .idle }
            }
        }
        let ids = selectedSubTopicTagIDs.sorted()
        let requestedSort = domainSort, requestedStatus = domainStatus, requestedPeriod = domainPeriod
        if !keepsFeed { state = .loading }
        async let featured: Void = loadFeatured(generation: generation)
        do {
            if ids.isEmpty {
                let page = try await fetchEvents.execute(tagID: selectedTagID, sort: requestedSort, status: requestedStatus, period: requestedPeriod, refreshing: isManualRefresh)
                guard generation == loadGeneration, !Task.isCancelled else { return }
                nextCursor = page.nextCursor
                state = page.items.isEmpty ? .empty : .loaded(page.items)
                captureCategoryHotEventsIfUnfiltered()
                launchLoadOutcome = page.items.isEmpty ? .empty : .ready
            } else {
                var items: [Event] = [], cursors: [String: String] = [:]
                // Gamma accepts one tag per request. Merge the selected topics as a union.
                for id in ids {
                    let page = try await fetchEvents.execute(tagID: id, sort: requestedSort, status: requestedStatus, period: requestedPeriod, refreshing: isManualRefresh)
                    guard generation == loadGeneration, !Task.isCancelled else { return }
                    items += page.items
                    if let cursor = page.nextCursor { cursors[id] = cursor }
                }
                items = EventFeedMerge.events(items, sort: requestedSort)
                topicCursors = cursors; nextCursor = nil
                state = items.isEmpty ? .empty : .loaded(items)
                launchLoadOutcome = items.isEmpty ? .empty : .ready
            }
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if !keepsFeed { state = .failed("Couldn't load markets. pull to refresh.") }
            launchLoadOutcome = .failed
        }
        await featured
    }

    /// Loads the curated featured rows, best-effort.
    ///
    /// Deliberately never surfaces an error: the featured row is an enhancement, and a
    /// failure here must not take down a feed that loaded fine. Skipped entirely when the
    /// user has filtered or searched, since the rows wouldn't be shown anyway.
    private func loadFeatured(generation: Int) async {
        guard showsFeatured, let events = try? await fetchFeaturedEvents.execute(),
              !Task.isCancelled, generation == loadGeneration, showsFeatured else { return }
        featuredEvents = events
        captureCategoryHotEventsIfUnfiltered()
    }

    /// Reloads from the first page (pull-to-refresh).
    public func refresh() async {
        async let chips: Void = loadSubTopicChips(for: currentCategory)
        await load(isManualRefresh: true)
        await chips
    }

    /// Appends the next page when the user scrolls near the end. When hide-sports is on and a
    /// page yields no visible items, it keeps fetching (bounded to 5 extra pages) so the
    /// feed can still advance. Errors are non-fatal — the existing list stays visible.
    public func loadMore() async {
        guard !isRefreshing else { return }
        let requestGeneration = loadGeneration
        if !selectedSubTopicTagIDs.isEmpty {
            guard !isLoadingMore, case .loaded(let current) = state, !topicCursors.isEmpty else { return }
            isLoadingMore = true
            defer { isLoadingMore = false }
            let generation = loadGeneration
            let cursors = topicCursors
            var updatedCursors = cursors
            var items = current
            do {
                for id in cursors.keys.sorted() {
                    let page = try await fetchEvents.execute(cursor: cursors[id], tagID: id, sort: domainSort, status: domainStatus, period: domainPeriod)
                    guard generation == loadGeneration, !Task.isCancelled else { return }
                    updatedCursors[id] = page.nextCursor
                    items += page.items
                }
                topicCursors = updatedCursors
                state = .loaded(EventFeedMerge.events(items, sort: domainSort))
            } catch { }
            return
        }

        guard case .loaded(let current) = state, let cursor = nextCursor, !isLoadingMore else {
            return
        }

        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await fetchEvents.execute(cursor: cursor, tagID: effectiveTagID, sort: domainSort, status: domainStatus, period: domainPeriod)
            guard requestGeneration == loadGeneration, !Task.isCancelled else { return }
            let before = feedEvents.count
            nextCursor = page.nextCursor
            state = .loaded(current + page.items)

            // If a hide filter filtered out all new items and more pages exist, keep fetching
            // (bounded to 5 extra fetches) so the visible feed can advance.
            if anyHideFilterActive || status == .active {
                var extra = 0
                while nextCursor != nil && feedEvents.count == before && extra < 5 {
                    guard case .loaded(let all) = state, let nc = nextCursor else { break }
                    let next = try await fetchEvents.execute(cursor: nc, tagID: effectiveTagID, sort: domainSort, status: domainStatus, period: domainPeriod)
                    guard requestGeneration == loadGeneration, !Task.isCancelled else { return }
                    nextCursor = next.nextCursor
                    state = .loaded(all + next.items)
                    extra += 1
                }
            }
        } catch {
            // non-fatal: keep the list we already have; user can scroll again to retry.
        }
    }

    /// Test seam: build a VM pre-seeded into `.loaded` without a use case round-trip.
    #if DEBUG
    static func makeForTesting(events: [Event]) -> EventListViewModel {
        let vm = EventListViewModel(
            fetchEvents: FetchEventsUseCase.stub,
            fetchRelatedTags: FetchRelatedTagsUseCase.stub,
            fetchFeaturedEvents: FetchFeaturedEventsUseCase.stub
        )
        vm.state = .loaded(events)
        return vm
    }

    /// Seed the VM with explicit state for unit testing loadMore() pagination scenarios.
    func seedForTesting(state: State, nextCursor: String?, hideSports: Bool = false) {
        self.state = state
        self.nextCursor = nextCursor
        if hideSports { self.hideSports = true }
    }
    #endif
}
