//
//  WorldCupHubView.swift
//  NextOutcome
//
//  Created by Sok Pich on 04/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// Dedicated World Cup screen shown when the category rail selects World Cup: flag-marquee
/// header, Games / Props / Bracket / Map sub-tabs, and per-tab content.
public struct WorldCupHubView: View {
    /// The view model driving the hub's data and sub-tab selection.
    @State private var viewModel: WorldCupHubViewModel
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.scenePhase) private var scenePhase
    private var canRunLiveTasks: Bool { isHomeFeedActive && scenePhase == .active }

    /// Creates the view.
    /// - Parameter viewModel: The World Cup hub view model.
    public init(viewModel: WorldCupHubViewModel) {
        self._viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if !hotEvents.isEmpty {
                    HotMarketsCarousel(events: hotEvents, title: "Hot World Cup markets")
                        .padding(.horizontal, DSLayout.margin)
                        .padding(.top, DSLayout.spacing)
                }
                FilterControlRow(horizontalInset: DSLayout.margin) {
                    WorldCupTabBar(selection: $viewModel.selectedTab)
                    if viewModel.selectedTab == .props { propsFilter }
                }
                header
                tabContent
                    .padding(.horizontal, DSLayout.margin)
                    .padding(.bottom, DSLayout.spacingXLarge)
            }
        }
        .owningRootScroll("worldCup.feed")
        .accessibilityIdentifier("root.scroll.worldCup")
        .background(DSColor.background)
        .rootRefreshable { await viewModel.refresh() }
        .eventDetailDestination()
        .homeNavigationDestination(for: MarketNavigationTarget.self) {
            MarketDetailView(target: $0)
        }
        .task { await viewModel.loadIfNeeded() }
        .task(id: canRunLiveTasks) {
            guard canRunLiveTasks, !Task.isCancelled else { return }
            await viewModel.pollResults()
        }
    }

    private var hotEvents: [Event] {
        HotMarketSelection.events(viewModel.games + viewModel.props + (viewModel.winnerEvent.map { [$0] } ?? []))
    }

    private var propsFilter: some View {
        FilterDropdown("Category", options: PropsFilter.allCases.map {
            .init(id: $0, title: $0.title, systemImage: TopicSymbol.name(for: $0.title))
        }, selected: viewModel.selectedPropsFilters.isEmpty ? Set([.all]) : viewModel.selectedPropsFilters,
        allowsMultipleSelection: true) { option in
            viewModel.selectedPropsFilter = .all
            if option == .all { viewModel.selectedPropsFilters = [] }
            else if viewModel.selectedPropsFilters.contains(option) { viewModel.selectedPropsFilters.remove(option) }
            else { viewModel.selectedPropsFilters.insert(option) }
        }
    }

    /// The hub header: the flag marquee, the "World Cup" title, and a last-updated line.
    private var header: some View {
        VStack(spacing: DSLayout.spacingSmall) {
            FlagMarqueeView(tiles: FlagMarqueeView.tiles(from: viewModel.winnerEvent))

            Text("World Cup")
                .font(DSFont.largeTitle)
                .foregroundStyle(DSColor.textPrimary)

            VStack(spacing: 2) {
                Text("Live world cup predictions & odds")
                if let updated = viewModel.lastUpdated {
                    Text("Updated \(updated, format: .dateTime.month(.abbreviated).day().year())")
                }
            }
            .font(DSFont.subheadline)
            .foregroundStyle(DSColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, DSLayout.spacingLarge)
        .padding(.bottom, DSLayout.spacing)
    }

    /// The selected sub-tab's content (Games/Props/Bracket/Map), or loading/error states.
    @ViewBuilder
    private var tabContent: some View {
        switch viewModel.state {
        case .idle, .loading:
            SkeletonView(.row, count: 3, placement: .inline)
        case .failed(let message):
            StateView(.error(message)).frame(minHeight: 200)
        case .loaded:
            switch viewModel.selectedTab {
            case .games:
                GamesScheduleView(gamesByDay: viewModel.gamesByDay, results: viewModel.results)
            case .props:
                PropsListView(props: viewModel.props, filter: $viewModel.selectedPropsFilter, selectedFilters: $viewModel.selectedPropsFilters, showsFilter: false)
            case .bracket:
                BracketView(games: viewModel.games, completedGames: viewModel.completedGames,
                            results: viewModel.results, props: viewModel.props,
                            groupEvents: viewModel.groupEvents, teams: viewModel.teamsByName)
            case .map:
                MapView(countries: MapGlobeBuilder.countries(
                    from: viewModel.winnerEvent, teams: viewModel.teamsByName))
            }
        }
    }
}

/// "Coming soon" body for hub tabs whose data views haven't landed yet.
struct WorldCupPlaceholderView: View {
    /// The tab this placeholder stands in for.
    let tab: WorldCupTab

    var body: some View {
        ContentUnavailableView {
            Label(tab.title, systemImage: icon)
        } description: {
            Text("\(tab.title) is coming soon.")
        }
        .padding(.vertical, DSLayout.spacingXLarge)
    }

    /// The SF Symbol shown for the placeholder's tab.
    private var icon: String {
        switch tab {
        case .games:   return "sportscourt"
        case .props:   return "person.2"
        case .bracket: return "chart.bar.doc.horizontal"
        case .map:     return "globe"
        }
    }
}
