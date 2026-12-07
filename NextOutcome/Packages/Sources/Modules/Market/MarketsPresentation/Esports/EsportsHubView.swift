//
//  EsportsHubView.swift
//  NextOutcome
//
//  Created by Sok Pich on 14/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The Esports hub, replacing the generic `EventListView` for the Esports rail category:
/// an "Esports | Leaderboard" header, the hero carousel of live matches (embedded stream,
/// prices, live-trades ticker), the horizontal game tiles, and the Games list. The
/// leaderboard tab's content is injected from the composition root (it lives in
/// PortfolioPresentation, which this package doesn't depend on).
public struct EsportsHubView: View {
    /// The view model driving the hub.
    @State private var viewModel: EsportsHubViewModel
    /// The Esports tag's live Gamma id, resolved by `HubTabsViewModel`.
    private let tagID: String?
    /// The Leaderboard tab's screen, built by the composition root.
    private let leaderboard: AnyView
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.scenePhase) private var scenePhase
    private var canRunLiveTasks: Bool { isHomeFeedActive && scenePhase == .active }

    /// Creates the view.
    /// - Parameters:
    ///   - viewModel: The Esports hub view model.
    ///   - tagID: The Esports tag's live Gamma id.
    ///   - leaderboard: The Leaderboard tab's content.
    public init(viewModel: EsportsHubViewModel, tagID: String?, leaderboard: AnyView) {
        self._viewModel = State(initialValue: viewModel)
        self.tagID = tagID
        self.leaderboard = leaderboard
    }

    @State private var selectedGameID: String?
    @State private var sort: SportsSort = .volume
    private let allGamePillID = "__esports_all__"
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                modePillRow
                switch viewModel.mode {
                case .esports: esportsContent
                case .leaderboard: leaderboard
                }
            }
            .padding(.horizontal, DSLayout.margin)
            .padding(.vertical, DSLayout.spacing)
        }
        .owningRootScroll(viewModel.mode == .esports ? "esports.games" : "esports.leaderboard")
        .accessibilityIdentifier("root.scroll.esports")
        .background(DSColor.background)
        // Matches get the purpose-built esports screen; futures ("LCK 2026 Season Winner")
        // aren't matches at all, so they keep the generic event screen. The rule itself now
        // lives in `eventDetailDestination` so the other feeds route the same match the same
        // way; this hub is just the one caller that can also name the league.
        .eventDetailDestination { viewModel.league(for: $0) }
        .task(id: "\(tagID ?? ""):\(isHomeFeedActive)") {
            guard isHomeFeedActive, let tagID else { return }
            await viewModel.loadIfNeeded(tagID: tagID)
        }
        .onChange(of: canRunLiveTasks, initial: true) { _, active in
            if active { viewModel.startLivePolling() }
            else { viewModel.stopLivePolling() }
        }
        .onAppear { if canRunLiveTasks { viewModel.startLivePolling() } }
        .onDisappear { viewModel.stopLivePolling() }
        .rootRefreshable { await viewModel.refresh() }
    }

    // MARK: - Header

    /// The "Esports | Leaderboard" sub-section pill toggle.
    private var modePillRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                SubSectionPillButton(
                    "Esports",
                    isSelected: viewModel.mode == .esports,
                    pillID: "esports"
                ) {
                    viewModel.mode = .esports
                }
                SubSectionPillButton(
                    "Leaderboard",
                    isSelected: viewModel.mode == .leaderboard,
                    pillID: "leaderboard"
                ) {
                    viewModel.mode = .leaderboard
                }
            }
            .subSectionPillTrack(selectedID: viewModel.mode == .esports ? "esports" : "leaderboard")
            .padding(.horizontal, 1)
            .padding(.vertical, 2)
        }
    }

    private var hotEvents: [Event] { viewModel.hotMatches.filter { viewModel.result(for: $0)?.ended != true } }

    private var filterRow: some View {
        FilterControlRow {
            FilterDropdown("Sort", options: SportsSort.allCases.map { .init(id: $0, title: $0.title) },
                           selected: Set([sort])) { sort = $0 }
        }
    }

    // MARK: - Esports tab

    @ViewBuilder
    private var esportsContent: some View {
        switch viewModel.state {
        case .idle, .loading:
            loadingPlaceholder
        case .failed(let message):
            StateView(.error(message))
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        case .loaded:
            if !viewModel.leagues.isEmpty { gameCategoryRail }
            if !hotEvents.isEmpty { HotMarketsCarousel(events: hotEvents, title: "Hot esports markets") }
            filterRow
            gamesList
        }
    }

    /// Stands in for the hero carousel and the key-art tile row. Bespoke rather than a
    /// `SkeletonView` style because those two blocks are unique to this hub — but it uses
    /// the same tokens and the same sweep, so it reads as the app's one skeleton treatment.
    ///
    /// (Previously plain `surface` rectangles under `.redacted(.placeholder)`, which is a
    /// no-op on a filled `Shape` — the placeholder never animated.)
    private var loadingPlaceholder: some View {
        VStack(spacing: DSLayout.spacing) {
            SkeletonBlock(height: 380, cornerRadius: DSLayout.cardRadius)
            SkeletonView(.row, count: 3, placement: .inline)
        }
        .shimmering()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    /// Horizontal double-ring pill switcher for esports game categories (All, LoL, CS2, Valorant, …).
    private var gameCategoryRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                SubSectionPillButton(
                    "All",
                    isSelected: selectedGameID == nil,
                    pillID: allGamePillID
                ) {
                    guard selectedGameID != nil else { return }
                    selectedGameID = nil
                    Task { await viewModel.selectLeagues(tagIDs: []) }
                }
                ForEach(viewModel.leagues) { league in
                    let isSelected = selectedGameID == league.primaryTagID
                    SubSectionPillButton(
                        isSelected: isSelected,
                        minHeight: 36,
                        horizontalPadding: 13,
                        pillID: league.primaryTagID,
                        action: {
                            guard selectedGameID != league.primaryTagID else { return }
                            selectedGameID = league.primaryTagID
                            let tagID = league.primaryTagID
                            Task { await viewModel.selectLeagues(tagIDs: [tagID]) }
                        }
                    ) {
                        HStack(spacing: 6) {
                            Image(systemName: "gamecontroller")
                                .font(.caption.weight(.semibold))
                            Text(league.name)
                        }
                    }
                }
            }
            .subSectionPillTrack(selectedID: selectedGameID ?? allGamePillID)
            .padding(.horizontal, 1)
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("esports.gameCategories")
    }

    /// The Games section: one match card per visible event.
    @ViewBuilder
    private var gamesList: some View {
        Text("Games")
            .font(DSFont.title)
            .foregroundStyle(DSColor.textPrimary)
            .padding(.top, DSLayout.spacingSmall)

        if viewModel.isFilteringLeague {
            SkeletonView(.row, count: 3, placement: .inline)
        } else {
            let matches = viewModel.visibleMatches
            if matches.isEmpty && viewModel.hasMore {
                Button("Load more") { Task { await viewModel.loadMore() } }
                    .frame(maxWidth: .infinity)
            } else if matches.isEmpty {
                Text("No matches right now. Check back soon.")
                    .font(DSFont.subheadline)
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            } else {
                let events = sort.apply(to: matches)
                let lastEventID = events.last?.id
                LazyVStack(spacing: 0) {
                    ForEach(events) { event in
                        EsportsMatchCard(event: event, result: viewModel.result(for: event), league: viewModel.league(for: event))
                        // Infinite scroll, same trigger the Sports hub and the main feed use: the
                        // last rendered card asks for the next batch as it comes into view.
                        .task(id: canRunLiveTasks && event.id == lastEventID) {
                            guard canRunLiveTasks, event.id == lastEventID, !Task.isCancelled else { return }
                            await viewModel.loadMore()
                        }
                    }
                    if viewModel.isLoadingMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, DSLayout.spacing)
                    }
                }
            }
        }
    }
}
