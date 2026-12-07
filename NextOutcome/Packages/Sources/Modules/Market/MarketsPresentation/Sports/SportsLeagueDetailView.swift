//
//  SportsLeagueDetailView.swift
//  NextOutcome
//
//  Created by Sok Pich on 06/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// A single league's detail screen, pushed from a Sports hub chip (e.g. Wimbledon, MLB,
/// UFC): a Games/Props toggle, a Volume/Soonest sort, a toggleable title search, and a
/// trophy-icon standings sheet.
public struct SportsLeagueDetailView: View {
    /// The view model driving this league's markets, tab, sort, and search state.
    @State private var viewModel: SportsLeagueDetailViewModel
    /// Whether the standings sheet (trophy icon) is showing.
    @State private var isStandingsPresented = false
    /// The team logo tapped, if any — drives the profile push.
    @Environment(\.hostedNavigation) private var hostedNavigation
    @State private var selectedTeam: TeamProfileTarget?
    /// Builds the profile view model when a team logo is tapped.
    @Environment(\.teamProfileFactory) private var teamProfileFactory

    /// Creates the view.
    /// - Parameters:
    ///   - league: The league this screen shows.
    ///   - fetchAllEvents: Loads the league's non-game markets, for the Props tab.
    ///   - fetchSportsGames: Loads the league's games, paged.
    public init(
        league: SportsLeague,
        fetchAllEvents: FetchAllEventsUseCase,
        fetchSportsGames: FetchSportsGamesUseCase
    ) {
        self._viewModel = State(initialValue: SportsLeagueDetailViewModel(
            league: league, fetchAllEvents: fetchAllEvents, fetchSportsGames: fetchSportsGames
        ))
    }

    public var body: some View {
        ScrollView {
        LazyVStack(spacing: DSLayout.spacing) {
            if !hotEvents.isEmpty {
                HotMarketsCarousel(events: hotEvents, title: "Hot league markets",
                                   showsMatchCards: viewModel.selectedTab == .games, usesSportsCardLayout: true)
                    .padding(.horizontal, DSLayout.margin)
            }
            tabRow
            header
            content
        }
        .padding(.vertical, DSLayout.spacing)
        }
        .owningRootScroll("sports.league.\(viewModel.league.id)")
        .accessibilityIdentifier("root.scroll.sports.league")
        .background(DSColor.background)
        .rootRefreshable { await viewModel.refresh() }
        .eventDetailDestination()
        .homeNavigationDestination(for: MarketNavigationTarget.self) {
            MarketDetailView(target: $0)
        }
        .navigationDestination(item: $selectedTeam) { target in
            if let teamProfileFactory {
                TeamProfileView(viewModel: teamProfileFactory(target))
            }
        }
        .sheet(isPresented: $isStandingsPresented) {
            LeagueStandingsSheet(leagueTitle: viewModel.league.title, event: viewModel.standingsEvent)
        }
        .task { await viewModel.loadIfNeeded() }
    }

    private var hotEvents: [Event] {
        HotMarketSelection.events(viewModel.selectedTab == .games
            ? viewModel.gameSections.flatMap(\.events) : viewModel.visibleEvents)
    }

    /// The screen's own title row (the app hides the system nav bar): search + standings icons.
    private var header: some View {
        HStack {
            Text(viewModel.league.title)
                .font(DSFont.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
            Spacer()
            Button { isStandingsPresented = true } label: {
                Image(systemName: "trophy").foregroundStyle(DSColor.textPrimary)
            }
        }
        .padding(.horizontal, DSLayout.margin)
        .padding(.top, DSLayout.spacing)
    }

    /// The Games/Props toggle chips plus the sort filter icon.
    private var tabRow: some View {
        FilterControlRow(horizontalInset: DSLayout.margin) {
            FilterDropdown("Market type", options: SportsLeagueDetailViewModel.Tab.allCases.map { .init(id: $0, title: $0.title) },
                           selected: Set([viewModel.selectedTab])) { tab in
                viewModel.selectedTab = tab
                if tab == .props { Task { await viewModel.loadPropsIfNeeded() } }
            }
            if viewModel.selectedTab == .props {
                FilterDropdown("Sort", options: SportsSort.allCases.map { .init(id: $0, title: $0.title) },
                               selected: Set([viewModel.sort])) { viewModel.setSort($0) }
            }
        }
    }

    /// The selected tab's market list, or a loading/empty/error placeholder.
    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle, .loading:
            SkeletonView(.row, count: 4)
        case .failed(let message):
            StateView(.error(message)).frame(maxHeight: .infinity)
        case .loaded:
            if viewModel.selectedTab == .games { gamesList } else { propsList }
        }
    }

    /// The Games tab: dated sections, in play first, then nearest kickoff onward — the same
    /// shape the hub's Live feed uses, so a sport reads the way the feed it was picked from does.
    @ViewBuilder
    private var gamesList: some View {
        let sections = viewModel.gameSections
        if sections.isEmpty && viewModel.hasMore && viewModel.searchQuery.isEmpty {
            Button("Load more") { Task { await viewModel.loadMore() } }
                .frame(maxWidth: .infinity)
        } else if sections.isEmpty {
            StateView(.empty).frame(maxHeight: .infinity)
        } else {
            let lastEventID = sections.last?.events.last?.id
                LazyVStack(alignment: .leading, spacing: DSLayout.spacingLarge) {
                    ForEach(sections) { section in
                        LazyVStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.title.uppercased())
                                    .font(DSFont.caption.bold())
                                    .foregroundStyle(DSColor.textSecondary)
                                if let subtitle = section.subtitle {
                                    Text(subtitle)
                                        .font(DSFont.caption)
                                        .foregroundStyle(DSColor.textSecondary.opacity(0.7))
                                }
                            }
                            .padding(.bottom, DSLayout.spacingSmall)
                            ForEach(section.events) { event in
                                HomeCard(event: event, kindOverride: .game, onTeamTap: { target in
                                    if let hostedNavigation { hostedNavigation(target) }
                                    else { selectedTeam = target }
                                },
                                         leagueSlug: viewModel.league.title.lowercased())
                                .onAppear {
                                    guard event.id == lastEventID else { return }
                                    Task { await viewModel.loadMore() }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, DSLayout.margin)
                .padding(.vertical, DSLayout.spacing)
        }
    }

    /// The Props tab: season winners, awards and player props, flat and volume-sorted.
    @ViewBuilder
    private var propsList: some View {
        if viewModel.visibleEvents.isEmpty {
            StateView(.empty).frame(maxHeight: .infinity)
        } else {
                    LazyVStack(spacing: 0) {
                        ForEach(viewModel.visibleEvents) { event in
                            HomeCard(
                                event: event,
                                onTeamTap: { target in
                                    if let hostedNavigation { hostedNavigation(target) }
                                    else { selectedTeam = target }
                                },
                                leagueSlug: viewModel.league.title.lowercased()
                            )
                        }
                    }
                    .padding(.horizontal, DSLayout.margin)
                    .padding(.vertical, DSLayout.spacing)
        }
    }
}
