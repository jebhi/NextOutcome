//
//  SportsHubView.swift
//  NextOutcome
//
//  Created by Sok Pich on 06/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The Sports hub screen shown when the category rail selects Sports: a Live/Futures mode
/// bar plus league chips (World Cup, Wimbledon, MLB, UFC, …). Tapping World Cup pushes the
/// existing `WorldCupHubView`; every other league chip pushes a generic league detail
/// screen. Live shows the general sports feed grouped by league; Futures shows a sport
/// picker (NBA/EPL) over ranked futures markets.
public struct SportsHubView: View {
    /// The view model driving the hub's data and Live/Futures mode.
    @State private var viewModel: SportsHubViewModel
    /// The shared World Cup hub view model, reused so its data survives navigation
    /// (the same instance shown when the rail selects World Cup directly).
    private let worldCupViewModel: WorldCupHubViewModel
    /// The use case used to build a league detail screen's view model on demand.
    private let fetchAllEvents: FetchAllEventsUseCase
    /// Loads a selected sport's games, paged — forwarded to the league detail screen.
    private let fetchSportsGames: FetchSportsGamesUseCase
    /// The team logo tapped in the Live tab, if any — drives the profile push.
    @State private var filteredSports: [Event]?
    @State private var filteredRequest = UUID()
    @State private var sportsFilterFailed = false
    @State private var selectedSportGroupID: String?
    @State private var selectedLeague: SportLeague?
    @Environment(\.hostedNavigation) private var hostedNavigation
    @State private var selectedTeam: TeamProfileTarget?
    /// Builds the profile view model when a team logo is tapped.
    @Environment(\.teamProfileFactory) private var teamProfileFactory
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.scenePhase) private var scenePhase
    private var canLoadMore: Bool { isHomeFeedActive && scenePhase == .active }

    /// Creates the view.
    /// - Parameters:
    ///   - viewModel: The Sports hub view model.
    ///   - worldCupViewModel: The shared World Cup hub view model.
    ///   - fetchAllEvents: The use case for building league detail screens.
    public init(
        viewModel: SportsHubViewModel,
        worldCupViewModel: WorldCupHubViewModel,
        fetchAllEvents: FetchAllEventsUseCase,
        fetchSportsGames: FetchSportsGamesUseCase
    ) {
        self._viewModel = State(initialValue: viewModel)
        self.worldCupViewModel = worldCupViewModel
        self.fetchAllEvents = fetchAllEvents
        self.fetchSportsGames = fetchSportsGames
    }

    public var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(DSColor.background)
        .onChange(of: viewModel.selectedGroup?.id) { _, _ in selectedLeague = nil }
        .environment(\.oddsFormat, viewModel.oddsFormat)
        .environment(\.showSpreadsAndTotals, viewModel.showSpreadsAndTotals)
        .task(id: isHomeFeedActive) {
            guard isHomeFeedActive else { return }
            await viewModel.loadIfNeeded()
        }
        .task(id: selectedSportGroupID) {
            filteredSports = nil; sportsFilterFailed = false
            await loadFilteredSports()
        }
        .sheet(isPresented: $viewModel.isShowingAllSports) {
            AllSportsSheet(groups: viewModel.catalogue) { viewModel.selectedGroup = $0 }
        }
    }

    /// Always reflects the Sports major category's hottest open markets, never
    /// replaced or cleared when switching sub-sport filters or Games/Futures mode.
    private var hotEvents: [Event] {
        let live = viewModel.liveGroups.flatMap(\.events)
        let base = live.isEmpty ? viewModel.futuresEvents : live
        return HotMarketSelection.events(base.filter { viewModel.results[$0.id]?.ended != true })
    }

    private func loadFilteredSports() async {
        let request = UUID()
        filteredRequest = request
        guard let selection = selectedSportGroupID,
              let group = viewModel.navGroups.first(where: { $0.id == selection }) else { return }
        var events: [Event] = []
        do {
            for try await page in fetchAllEvents.pages(tagID: group.navigationTagID) {
                guard !Task.isCancelled, filteredRequest == request, selectedSportGroupID == selection else { return }
                events += page
                filteredSports = EventFeedMerge.events(events, sort: .volume24h).filter(\.hasOpenTrading)
            }
            if filteredRequest == request && events.isEmpty && !Task.isCancelled { filteredSports = [] }
        } catch {
            if filteredRequest == request && !Task.isCancelled { sportsFilterFailed = true }
        }
    }

    @ViewBuilder private var hubTop: some View {
        sportsModePillRow
        if viewModel.selectedGroup == nil, !viewModel.navGroups.isEmpty {
            SportsCategoryCapsuleRail(
                groups: viewModel.navGroups,
                selectedID: selectedSportGroupID,
                isFlushToTop: true,
                onTap: selectSportGroup
            )
        }
        if !hotEvents.isEmpty {
            HotMarketsCarousel(events: hotEvents.map { $0.withGameResult(viewModel.results[$0.id]) },
                               title: "Hot sports markets", showsMatchCards: true,
                               usesSportsCardLayout: true, leagueForEvent: { viewModel.leagueSlug(for: $0) })
                .padding(.horizontal, DSLayout.margin)
        }
        filterRow
        if viewModel.selectedGroup == nil { header }
    }

    private var sportsModePillRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                SubSectionPillButton(
                    "Games",
                    isSelected: viewModel.mode == .live,
                    pillID: "games"
                ) {
                    viewModel.mode = .live
                }
                SubSectionPillButton(
                    "Futures",
                    isSelected: viewModel.mode == .futures,
                    pillID: "futures"
                ) {
                    viewModel.mode = .futures
                }
            }
            .subSectionPillTrack(selectedID: viewModel.mode == .live ? "games" : "futures")
            .padding(.horizontal, DSLayout.margin - 3.5)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
    }

    private func selectSportGroup(_ id: String?) {
        selectedSportGroupID = id
    }

    private var filterRow: some View {
        FilterControlRow(horizontalInset: DSLayout.margin) {
            if viewModel.mode == .futures, !viewModel.futuresSports.isEmpty {
                FilterDropdown("League", options: viewModel.futuresSports.map {
                    .init(id: Optional($0.id), title: $0.title, systemImage: $0.glyph)
                }, selected: Set([viewModel.selectedFuturesSportID])) { id in
                    if let id { Task { await viewModel.selectFuturesSport(id) } }
                }
            }
            if let group = viewModel.selectedGroup, group.leagues.count > 1 { leagueRail(group) }
            oddsFormatMenu
        }
    }

    private func leagueRail(_ group: SportGroup) -> some View {
        FilterDropdown("League", options: [.init(id: nil as String?, title: "All")] + group.leagues.map { .init(id: Optional($0.id), title: $0.name) },
                       selected: Set([selectedLeague?.id])) { id in selectedLeague = group.leagues.first { $0.id == id } }
    }

    /// The Odds Format menu icon: Odds Format plus Show Spreads + Totals (no sort — Volume/
    /// Soonest sort was removed from this menu). Lives in `header`, alongside the "Sports
    /// Live"/"Sports Futures" title and search icon, so it's only reachable when no league
    /// chip is selected (the embedded league/World Cup content isn't affected by it).
    private var oddsFormatMenu: some View {
        FilterDropdown("Sort", options: SportsSort.allCases.map { .init(id: $0, title: $0.title) },
                       selected: Set([viewModel.liveSort])) { viewModel.setLiveSort($0) }
    }

    /// Title + search toggle + Odds Format menu, all on one row.
    private var header: some View {
        HStack(spacing: DSLayout.spacing) {
            Text(viewModel.mode == .live ? "Sports Live" : "Sports Futures")
                .font(DSFont.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
            Spacer()
        }
        .padding(.horizontal, DSLayout.margin)
        .padding(.top, DSLayout.spacing)
    }

    /// The selected league's detail (if a league chip is active), else the selected mode's
    /// content, or a loading/error placeholder.
    ///
    /// `WorldCupHubView` and `SportsLeagueDetailView` each declare their own
    /// `navigationDestination(for:)` for `Event`/`MarketNavigationTarget` (needed since
    /// `WorldCupHubView` is also reachable standalone, outside this hub). Declaring the same
    /// destinations again here — around the *entire* `content`, embedded children included —
    /// would register two handlers for the same type in one `NavigationStack` at once, which
    /// SwiftUI doesn't support (surfaces as a broken/reparented view hierarchy at runtime).
    /// So these destinations are scoped to `ownModeContent` only; the embedded branches rely
    /// entirely on their own.
    @ViewBuilder
    private var content: some View {
        if let league = selectedLeague {
            SportsLeagueDetailView(league: SportsLeague(id: league.primaryTagID, title: league.name, glyph: "sportscourt"),
                                  fetchAllEvents: fetchAllEvents, fetchSportsGames: fetchSportsGames)
                .id(league.id)
        } else if let group = viewModel.selectedGroup {
            // Case-insensitive substring match: the server labels this group "FIFA World Cup",
            // not "World Cup", so an exact match would silently fall through to the generic
            // league screen instead of the purpose-built World Cup hub.
            if group.name.localizedCaseInsensitiveContains("world cup") {
                WorldCupHubView(viewModel: worldCupViewModel)
            } else {
                SportsLeagueDetailView(
                    league: SportsLeague(
                        id: group.navigationTagID,
                        title: group.name,
                        glyph: group.glyph
                    ),
                    fetchAllEvents: fetchAllEvents,
                    fetchSportsGames: fetchSportsGames
                )
                .id(group.id)
            }
        } else {
            unifiedHubScroll
                .eventDetailDestination()
                .homeNavigationDestination(for: MarketNavigationTarget.self) {
                    MarketDetailView(target: $0)
                }
                .navigationDestination(item: $selectedTeam) { target in
                    if let teamProfileFactory {
                        TeamProfileView(viewModel: teamProfileFactory(target))
                    }
                }
        }
    }

    /// Single persistent scroll container so mode pills, sport category pills, and the
    /// major-category Hot Markets carousel never unmount or flash when switching sub-items.
    private var unifiedHubScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                hubTop
                if selectedSportGroupID != nil {
                    filteredSportList
                } else {
                    ownModeList
                }
            }
            .padding(.bottom, DSLayout.spacing)
        }
        .owningRootScroll(selectedSportGroupID != nil ? "sports.filtered" : (viewModel.mode == .live ? "sports.live" : "sports.futures"))
        .accessibilityIdentifier(selectedSportGroupID != nil ? "root.scroll.sports.filtered" : (viewModel.mode == .live ? "root.scroll.sports.live" : "root.scroll.sports.futures"))
        .rootRefreshable {
            if selectedSportGroupID != nil {
                async let hub: Void = viewModel.refresh()
                await loadFilteredSports()
                await hub
            } else {
                await viewModel.refresh()
            }
        }
    }

    @ViewBuilder
    private var filteredSportList: some View {
        LazyVStack(spacing: 0) {
            if let filteredSports {
                let open = filteredSports.filter { viewModel.results[$0.id]?.ended != true }
                ForEach(viewModel.liveSort.apply(to: open)) { event in
                    HomeCard(event: event, kindOverride: .game, result: viewModel.results[event.id])
                }
                if open.isEmpty { StateView(.empty).padding(.top, DSLayout.spacingXLarge) }
            } else if sportsFilterFailed {
                StateView(.error("Couldn't load Sports.")).padding(.top, DSLayout.spacingXLarge)
            } else {
                SkeletonView(.row, count: 4, placement: .inline)
            }
        }
        .padding(.horizontal, DSLayout.margin)
    }

    /// The selected mode's list content (Live/Futures), rendered beneath the persistent `hubTop`.
    @ViewBuilder
    private var ownModeList: some View {
        switch viewModel.state {
        case .idle, .loading:
            SkeletonView(.row, count: 4, placement: .inline)
                .padding(.horizontal, DSLayout.margin)
        case .failed(let message):
            StateView(.error(message))
                .frame(maxWidth: .infinity)
                .padding(.top, DSLayout.spacingXLarge)
                .padding(.horizontal, DSLayout.margin)
        case .loaded:
            switch viewModel.mode {
            case .live:    liveListContent
            case .futures: futuresListContent
            }
        }
    }

    /// The Live tab's match sections follow the selected sports filters.
    @ViewBuilder
    private var liveListContent: some View {
        let groups = viewModel.visibleGroups
        let lastEventID = groups.last?.events.last?.id
        if groups.isEmpty && viewModel.hasMore {
            Button("Load more") { Task { await viewModel.loadMore() } }
                .frame(maxWidth: .infinity)
        } else if groups.isEmpty {
            StateView(.empty).padding(.top, DSLayout.spacingXLarge)
        } else {
            LazyVStack(alignment: .leading, spacing: DSLayout.spacingLarge) {
                ForEach(groups) { group in
                    LazyVStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title.uppercased())
                                .font(DSFont.caption.bold())
                                .foregroundStyle(DSColor.textSecondary)
                            if let subtitle = group.subtitle {
                                Text(subtitle)
                                    .font(DSFont.caption)
                                    .foregroundStyle(DSColor.textSecondary.opacity(0.7))
                            }
                        }
                        .padding(.bottom, DSLayout.spacingSmall)
                        ForEach(group.events) { event in
                            HomeCard(event: event, kindOverride: .game, result: viewModel.results[event.id],
                                     onTeamTap: { target in
                                if let hostedNavigation { hostedNavigation(target) }
                                else { selectedTeam = target }
                            }, leagueSlug: viewModel.leagueSlug(for: event))
                            // Infinite scroll, same trigger the main feed uses: the last
                            // rendered card asks for the next batch as it comes into view.
                            .task(id: canLoadMore && event.id == lastEventID) {
                                guard canLoadMore, event.id == lastEventID, !Task.isCancelled else { return }
                                await viewModel.loadMore()
                            }
                        }
                    }
                }
                if viewModel.isLoadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DSLayout.spacing)
                }
            }
            .padding(.horizontal, DSLayout.margin)
        }
    }

    /// The Futures tab: a sport picker (NBA/EPL) over ranked futures markets.
    @ViewBuilder
    private var futuresListContent: some View {
        if viewModel.futuresEvents.isEmpty {
            StateView(.empty).padding(.top, DSLayout.spacingXLarge)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(viewModel.liveSort.apply(to: viewModel.futuresEvents)) { event in
                    FuturesOddsCard(event: event).padding(.vertical, DSLayout.spacingSmall)
                }
            }
            .padding(.horizontal, DSLayout.margin)
        }
    }
}
