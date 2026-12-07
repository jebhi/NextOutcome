//
//  EventListView.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The main markets feed screen: secondary filter row, optional trending chips, and an
/// infinitely-scrolling list of `HomeCard`s, with navigation to event/market detail.
public struct EventListView: View {
    /// The view model driving the feed.
    @State private var viewModel: EventListViewModel
    /// The tab selected in the shell rail, applied to the view model.
    private let selectedCategory: HubTab
    /// The Politics hub opened from the category's events menu.
    private let politicsHubViewModel: PoliticsHubViewModel?
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.scenePhase) private var scenePhase
    private var canLoadMore: Bool { isHomeFeedActive && scenePhase == .active }

    /// Creates the view.
    /// - Parameters:
    ///   - viewModel: The event-list view model.
    ///   - selectedCategory: The initial rail tab. Defaults to trending.
    ///   - politicsHubViewModel: The Politics hub view model, when in the Politics category.
    public init(
        viewModel: EventListViewModel,
        selectedCategory: HubTab = .all,
        politicsHubViewModel: PoliticsHubViewModel? = nil
    ) {
        self._viewModel = State(initialValue: viewModel)
        self.selectedCategory = selectedCategory
        self.politicsHubViewModel = politicsHubViewModel
    }

    public var body: some View {
        let hotEvents = viewModel.hotEvents
        ScrollView {
            LazyVStack(spacing: 0) {
                if !hotEvents.isEmpty {
                    HotMarketsCarousel(events: hotEvents)
                        .padding(.bottom, 18)
                }
                HomeFilterRow(viewModel: viewModel, isPolitics: politicsHubViewModel != nil)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                switch viewModel.state {
                case .idle, .loading: SkeletonView(.row, count: 4, placement: .inline)
                case .empty: StateView(.empty)
                case .failed(let message): StateView(.error(message))
                case .loaded:
                    if hotEvents.isEmpty && viewModel.feedEvents.isEmpty && !viewModel.hasMore { StateView(.empty) }
                    feed(events: viewModel.feedEvents)
                }
            }
            .padding(.horizontal, DSLayout.margin)
            .padding(.top, 22)
            .padding(.bottom, DSLayout.spacing)
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .scrollDismissesKeyboard(.interactively)
        .owningRootScroll("home.feed")
        .accessibilityIdentifier("root.scroll.home.\(selectedCategory.id)")
        .background(DSColor.background)
        .rootRefreshable(homeFeedHaptics: true) { await viewModel.refresh() }
        .eventDetailDestination()
        .homeNavigationDestination(for: MarketNavigationTarget.self) {
            MarketDetailView(target: $0)
        }
        .homeNavigationDestination(for: MidtermsHubDestination.self) { _ in
            if let politicsHubViewModel { PoliticsHubView(viewModel: politicsHubViewModel) }
        }
        .task(id: "\(selectedCategory.id):\(selectedCategory.tagID ?? ""):\(isHomeFeedActive)") {
            guard isHomeFeedActive else { return }
            await viewModel.apply(category: selectedCategory)
        }
    }

    @ViewBuilder private func feed(events: [Event]) -> some View {
        let lastEventID = events.last?.id
        ForEach(events) { event in
            HomeCard(event: event)
                .task(id: canLoadMore && event.id == lastEventID) {
                    guard canLoadMore, event.id == lastEventID, !Task.isCancelled else { return }
                    await viewModel.loadMore()
                }
        }
        if viewModel.hasMore {
            Group {
                if events.isEmpty && !viewModel.isLoadingMore {
                    Button("Load more") { Task { await viewModel.loadMore() } }
                } else {
                    ProgressView()
                }
            }.frame(maxWidth: .infinity)
                .task(id: canLoadMore) {
                    guard canLoadMore, !Task.isCancelled else { return }
                    await viewModel.loadMore()
                }
        }
    }
}
