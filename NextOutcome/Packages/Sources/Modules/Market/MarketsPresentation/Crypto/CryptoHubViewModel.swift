import Foundation
import Observation
import MarketsDomain
import SharedDomain

/// Drives the Crypto hub: fetches every event under the Crypto tag, classifies each into
/// a `CryptoMarketKind`, and exposes the sub-tab/sort/period-filtered list the view renders.
@MainActor
@Observable
public final class CryptoHubViewModel {
    /// The hub's overall load state.
    public enum State: Equatable { case idle, loading, loaded, failed(String) }

    /// The Crypto hub's sub-tabs.
    public enum SubTab: CaseIterable, Hashable {
        case all, upDown, aboveBelow, priceRange, hitPrice

        /// The `CryptoMarketKind` this sub-tab shows, or `nil` for `.all` (shows every kind).
        var kind: CryptoMarketKind? {
            switch self {
            case .all: return nil
            case .upDown: return .upDown
            case .aboveBelow: return .aboveBelow
            case .priceRange: return .priceRange
            case .hitPrice: return .hitPrice
            }
        }
    }

    /// Sort options backed by real `Event`/`Market` fields. Matches web's sort menu order,
    /// minus "Earn 3.25%" — a separate USDC-yield feature with no backing data or UI
    /// anywhere in this app, shown as a disabled row in the view instead of a case here.
    public enum SortOption: CaseIterable, Hashable { case volume24hr, totalVolume, liquidity, newest, endingSoon, competitive }

    /// Period filter, keyword-matched against the event title.
    public enum Period: CaseIterable, Hashable { case all, daily, weekly, monthly }

    /// Recurrence-based timeframe buckets shown as chips above the sub-tab row. Only the 4
    /// buckets visible without opening the deferred "More" sheet.
    public enum Timeframe: CaseIterable, Hashable { case all, fiveMin, fifteenMin, hourly }

    /// The current load state.
    public private(set) var state: State = .idle
    /// Every fetched event, paired with its classified kind. `.other`-kind events are
    /// excluded here already, since no sub-tab (including `.all`) can render them.
    public private(set) var classifiedEvents: [(event: Event, kind: CryptoMarketKind)] = []
    /// The tag id `loadIfNeeded`/`refresh` last fetched, once known.
    private var loadedTagID: String?
    private var requestedTagID: String?
    private var loadGeneration = 0
    private var catalogueEvents: [Event] = []

    /// The selected sub-tab.
    public var selectedSubTab: SubTab = .all
    public var selectedKinds: Set<SubTab> = []
    /// The selected sort option. Defaults to `.volume24hr`, matching web's default.
    public var sortOption: SortOption = .volume24hr
    /// The selected period filter.
    public var period: Period = .all
    /// The selected recurrence timeframe.
    public var selectedTimeframe: Timeframe = .all
    public var selectedTimeframes: Set<Timeframe> = []
    public var selectedAssets: Set<String> = []
    /// Case-insensitive substring match against the event title.
    public var searchQuery: String = ""

    /// The currently-open BTC Up/Down 5m window, pinned above the list.
    public var liveWindow: Event? {
        let slug = liveSeries.slug(at: now())
        return classifiedEvents.first { $0.kind == .upDown && $0.event.slug == slug }?.event
    }
    private var currentWindows: [Event] = []
    private var liveWindowGeneration = 0

    /// The series the pinned card tracks.
    public let liveSeries: ClockGriddedSeries = .bitcoinUpDown5m

    private let fetchAllEvents: FetchAllEventsUseCase
    private let fetchLiveWindow: FetchLiveWindowUseCase
    /// Injected clock, so window-boundary behaviour is testable without sleeping.
    private let now: @Sendable () -> Date

    /// Creates the view model.
    /// - Parameters:
    ///   - fetchAllEvents: Loads a tag's events, unpaginated.
    ///   - fetchLiveWindow: Resolves the live recurring window pinned above the list.
    ///   - now: Supplies the current time; override in tests.
    public init(
        fetchAllEvents: FetchAllEventsUseCase,
        fetchLiveWindow: FetchLiveWindowUseCase,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fetchAllEvents = fetchAllEvents
        self.fetchLiveWindow = fetchLiveWindow
        self.now = now
    }

    /// Whether an error is really "this work was cancelled" rather than a genuine failure.
    ///
    /// Two spellings reach us: Swift concurrency throws `CancellationError`, while a
    /// `URLSession` task cancelled mid-flight throws `URLError(.cancelled)`. Both mean the
    /// same thing to the user — nothing.
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }

    @discardableResult
    public func loadLiveWindow() async -> Bool {
        liveWindowGeneration += 1
        let generation = liveWindowGeneration
        let instant = now()
        let previousSeries = Set(currentWindows.compactMap(\.recurrence))
        classifyCatalogue() // Retire expired rounds while the replacement request is in flight.
        guard let events = try? await fetchLiveWindow.currentCryptoWindows(at: instant),
              !Task.isCancelled, generation == liveWindowGeneration else { return false }
        currentWindows = events.filter(\.hasOpenTrading)
        classifyCatalogue()
        if !classifiedEvents.isEmpty { state = .loaded }
        let receivedSeries = Set(classifiedEvents.compactMap { $0.kind == .upDown ? $0.event.recurrence : nil })
        return liveSeries.slug(at: instant) == liveSeries.slug(at: now()) && !currentWindows.isEmpty
            && previousSeries.isSubset(of: receivedSeries)
    }

    /// The window that is live now in the same series as `target` — what the live screen
    /// advances into when its own window settles.
    ///
    /// The series comes from the window on screen, not from `liveSeries`: that one is the
    /// hub's pinned BTC 5-minute card, so using it here would advance an ETH daily window
    /// into a Bitcoin 5-minute one.
    ///
    /// `nil` means "not yet", never an error — the grid may not have rolled when the tap
    /// landed, and Gamma occasionally can't serve a brand-new window for a second or two.
    /// The caller keeps its button so the user can try again.
    /// - Parameters:
    ///   - target: The window currently on screen.
    ///   - referenceTime: The server time that triggered an automatic rollover.
    ///     Omit it for a manual request using the hub's current clock.
    /// - Returns: A target for the next window, or `nil` if there isn't one to move to.
    public func nextWindow(after target: CryptoUpDownNavigationTarget, referenceTime: Date? = nil) async -> CryptoUpDownNavigationTarget? {
        guard !Task.isCancelled else { return nil }
        let queryTime = referenceTime ?? now()
        if let series = target.series {
            guard let event = await fetchLiveWindow.execute(series: series, now: queryTime) else { return nil }
            guard !Task.isCancelled, event.id != target.eventID else { return nil }
            return CryptoUpDownNavigationTarget(event: event)
        }
        // Fallback for non-epoch slugs (e.g. 1h / daily human-readable slugs):
        // find the next live window matching the same seriesID, recurrence, or (symbol + cadence).
        let candidates = (try? await fetchLiveWindow.currentCryptoWindows(at: queryTime)) ?? []
        guard !Task.isCancelled else { return nil }
        let matching = candidates.compactMap { event -> (event: Event, nextTarget: CryptoUpDownNavigationTarget)? in
            guard event.id != target.eventID,
                  let candidate = CryptoUpDownNavigationTarget(event: event),
                  candidate.windowEnd > queryTime else { return nil }
            if let sid = target.seriesID, event.seriesID == sid { return (event, candidate) }
            if let rec = target.recurrence, event.recurrence == rec { return (event, candidate) }
            if candidate.symbol == target.symbol, abs(candidate.windowInterval - target.windowInterval) <= 1 {
                return (event, candidate)
            }
            return nil
        }
        return matching.min(by: { $0.nextTarget.windowEnd < $1.nextTarget.windowEnd })?.nextTarget
    }

    /// When the current window closes and the pinned card should be re-fetched.
    ///
    /// Scheduling on the boundary keeps the card aligned with the grid; a fixed-interval
    /// timer would drift and eventually show a settled window as live.
    public var nextLiveWindowBoundary: Date { liveSeries.nextBoundary(after: now()) }

    /// Whether the pinned live card should render.
    ///
    /// It's a pin, so it hides as soon as it would contradict what the user asked for —
    /// same principle as the curated rows on the Home feed. `.upDown` and the 5-minute
    /// timeframe are the filters it genuinely belongs to; anything narrower than that, or a
    /// search that doesn't match it, hides it.
    public var showsLiveWindow: Bool {
        guard let liveWindow else { return false }
        guard selectedAssets.isEmpty || selectedAssets.contains("BTC") else { return false }
        guard selectedKinds.isEmpty || selectedKinds.contains(.upDown) else { return false }
        guard selectedTimeframes.isEmpty || selectedTimeframes.contains(.fiveMin) else { return false }
        guard selectedSubTab == .all || selectedSubTab == .upDown else { return false }
        guard selectedTimeframe == .all || selectedTimeframe == .fiveMin else { return false }
        guard period == .all else { return false }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.isEmpty || liveWindow.title.localizedCaseInsensitiveContains(query) else { return false }
        return true
    }

    /// Fetches `tagID`'s events and classifies them, unless already loaded for this tag id.
    /// - Parameter tagID: The Crypto tag's live Gamma id.
    public func loadIfNeeded(tagID: String) async {
        guard loadedTagID != tagID else { return }
        await load(tagID: tagID)
    }

    /// Re-fetches using the last-loaded tag id (pull-to-refresh). No-op before the first load.
    public func refresh() async {
        guard let tagID = requestedTagID else {
            await loadLiveWindow()
            return
        }
        await load(tagID: tagID)
    }

    private func load(tagID: String) async {
        let retainedEvents = requestedTagID == tagID ? catalogueEvents : []
        requestedTagID = tagID
        loadGeneration += 1
        let generation = loadGeneration
        // Only blank the screen when there's nothing to show. On pull-to-refresh the list
        // stays put behind the refresh indicator, which is the feedback the user already has.
        if classifiedEvents.isEmpty { state = .loading }
        // The current rounds and the volume-ranked catalogue can appear independently.
        async let live = loadLiveWindow()
        do {
            var events: [Event] = []
            for try await page in fetchAllEvents.pages(tagID: tagID) {
                guard generation == loadGeneration else { return }
                try Task.checkCancellation()
                events = EventFeedMerge.events(events + page, sort: .volume24h)
                catalogueEvents = EventFeedMerge.events(retainedEvents + events, sort: .volume24h)
                classifyCatalogue()
                state = .loaded
            }
            guard generation == loadGeneration else { return }
            try Task.checkCancellation()
            catalogueEvents = events
            classifyCatalogue()
            loadedTagID = tagID
            state = .loaded
        } catch where Self.isCancellation(error) {
            // Routine, not a failure. SwiftUI tears down `.task`/`.refreshable` work whenever
            // the view's identity churns, and this load makes five sequential requests, so
            // there's a wide window to be cancelled in. Showing an error for that told the
            // user something was broken when nothing was.
            if generation == loadGeneration, classifiedEvents.isEmpty { state = .idle }
        } catch {
            guard generation == loadGeneration else { return }
            // Never trade a good list for an error message. A refresh that fails leaves the
            // events already on screen exactly where they are; only a cold load with nothing
            // to fall back on shows the failure state.
            if classifiedEvents.isEmpty {
                state = .failed("Couldn't load Crypto. Pull to refresh.")
            } else {
                state = .loaded
            }
        }
        _ = await live
    }

    private func classifyCatalogue() {
        let instant = now()
        let classified = EventFeedMerge.events(catalogueEvents + currentWindows, sort: .volume24h)
            .map { (event: $0, kind: CryptoMarketKind.classify($0)) }
            .filter { item in
                guard item.kind != .other else { return false }
                guard item.kind == .upDown else { return true }
                guard item.event.recurrence != nil || item.event.markets.first?.eventStartTime != nil
                        || item.event.markets.first?.cryptoMarketConfig != nil else { return item.event.hasOpenTrading }
                return RecurringWindowCollapse.isCurrentUpDown(item.event, at: instant)
            }
        classifiedEvents = RecurringWindowCollapse.collapse(classified, asOf: instant)
    }

    public var availableAssets: [String] {
        Set(classifiedEvents.compactMap { CryptoUpDownNavigationTarget.coinSymbol(for: $0.event) })
            .union(selectedAssets).sorted()
    }

    /// `classifiedEvents` filtered by `selectedSubTab`/`period`/`selectedTimeframe`/
    /// `searchQuery`, sorted by `sortOption`.
    ///
    /// Signposted: uncached, so every body evaluation re-runs up to five array-allocating
    /// filters and a sort over the full tag load (up to 500 rows). See
    /// `Perf.visibleEventsCrypto`.
    public var visibleEvents: [(event: Event, kind: CryptoMarketKind)] {
        #if canImport(os)
        let signpost = Perf.renderPath.beginInterval(Perf.visibleEventsCrypto)
        defer { Perf.renderPath.endInterval(Perf.visibleEventsCrypto, signpost) }
        #endif

        // Keep the catalogue and recurring-window collapse intact for timeframe counts and
        // window navigation. The Crypto feed itself only shows events that still have an
        // open market, regardless of the selected duration.
        var events = classifiedEvents.filter { $0.event.hasOpenTrading }
        if !selectedAssets.isEmpty {
            events = events.filter { item in
                CryptoUpDownNavigationTarget.coinSymbol(for: item.event).map(selectedAssets.contains) == true
            }
        }
        // The pinned window renders above the list; drop it here so it can't appear twice.
        // Today the tag list never contains it, but that's a property of Gamma's ordering,
        // not a guarantee.
        if showsLiveWindow, let pinned = liveWindow {
            events = events.filter { $0.event.id != pinned.id }
        }
        if !selectedKinds.isEmpty {
            events = events.filter { item in selectedKinds.contains { $0.kind == item.kind } }
        } else if let kind = selectedSubTab.kind {
            events = events.filter { $0.kind == kind }
        }
        if period != .all {
            events = events.filter {
                matches(period: period, title: $0.event.title) || matches(period: period, title: $0.event.seriesTitle ?? "")
                    || (period == .daily && RecurrenceCadence(seriesSlug: $0.event.recurrence) == .daily)
            }
        }
        if !selectedTimeframes.isEmpty {
            events = events.filter { item in selectedTimeframes.contains { matches(timeframe: $0, recurrence: item.event.recurrence) } }
        } else if selectedTimeframe != .all {
            events = events.filter { matches(timeframe: selectedTimeframe, recurrence: $0.event.recurrence) }
        }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            events = events.filter { $0.event.title.localizedCaseInsensitiveContains(query) }
        }
        switch sortOption {
        case .volume24hr:
            events.sort { $0.event.volume24hr > $1.event.volume24hr }
        case .totalVolume:
            events.sort { $0.event.volume > $1.event.volume }
        case .liquidity:
            events.sort { $0.event.liquidity > $1.event.liquidity }
        case .newest:
            events.sort { newestSortKey($0.event) > newestSortKey($1.event) }
        case .endingSoon:
            events.sort { endingSoonSortKey($0.event) < endingSoonSortKey($1.event) }
        case .competitive:
            events.sort { competitiveSortKey($0.event) > competitiveSortKey($1.event) }
        }
        return events
    }

    /// The count of open-trading classified events matching a timeframe bucket, for the
    /// row's "{label} {count}" chips. `.all` counts every open-trading event.
    public func timeframeCount(for timeframe: Timeframe) -> Int {
        let openEvents = classifiedEvents.filter { $0.event.hasOpenTrading }
        guard timeframe != .all else { return openEvents.count }
        return openEvents.filter { matches(timeframe: timeframe, recurrence: $0.event.recurrence) }.count
    }

    /// Case-insensitive keyword match of the period against the event title.
    private func matches(period: Period, title: String) -> Bool {
        let lower = title.lowercased()
        switch period {
        case .all: return true
        case .daily: return lower.contains("daily")
        case .weekly: return lower.contains("weekly")
        case .monthly: return lower.contains("monthly")
        }
    }

    /// Matches a timeframe bucket against the cadence an event's `recurrence` slug encodes
    /// (e.g. `"btc-up-or-down-5m"` → `.fiveMin`). `nil` recurrence or a cadence with no
    /// chip in this row (`-4h`, `-daily`, both behind "More") never matches a bucket.
    private func matches(timeframe: Timeframe, recurrence: String?) -> Bool {
        guard timeframe != .all else { return true }
        switch RecurrenceCadence(seriesSlug: recurrence) {
        case .fiveMinute: return timeframe == .fiveMin
        case .fifteenMinute: return timeframe == .fifteenMin
        case .hourly: return timeframe == .hourly
        case .fourHour, .daily, nil: return false
        }
    }

    /// The soonest market end date across an event's markets, for "Ending Soon" sort.
    /// Events with no end date on any market sort last.
    private func endingSoonSortKey(_ event: Event) -> Date {
        event.markets.compactMap(\.endDate).min() ?? .distantFuture
    }

    /// An event's creation date, for "Newest" sort. Events with no creation date sort last.
    private func newestSortKey(_ event: Event) -> Date {
        event.creationDate ?? .distantPast
    }

    /// An event's competitiveness score, for "Competitive" sort. Events with no score sort
    /// last (below the valid `0...1` range).
    private func competitiveSortKey(_ event: Event) -> Double {
        event.competitive ?? -1
    }
}
