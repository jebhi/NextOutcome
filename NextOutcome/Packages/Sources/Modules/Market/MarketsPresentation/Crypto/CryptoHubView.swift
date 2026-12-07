//
//  CryptoHubView.swift
//  NextOutcome
//
//  Created by Sok Pich on 10/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem
import OrderbookPresentation
import TradingPresentation

/// The Crypto hub: sort/period menus, sub-tabs (All/Up-Down/Above-Below/Price Range/Hit
/// Price), and the matching card per event. Reached by tapping the Crypto chip in the home
/// category rail, replacing the generic `EventListView` for that category.
public struct CryptoHubView: View {
    /// The view model driving the hub.
    @State private var viewModel: CryptoHubViewModel
    /// The Crypto tag's live Gamma id, resolved by `HubTabsViewModel` before this view can
    /// ever be selected. `nil` only as a defensive type-level guard — see the design spec's
    /// "Wiring" section for why this can't happen in practice.
    private let tagID: String?
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.scenePhase) private var scenePhase
    private var canRunLiveTasks: Bool {
        isHomeFeedActive && scenePhase == .active && tradeContext == nil && !tradePresented
    }
    @State private var tradePresented = false
    private struct LoadRequest: Equatable { let tagID: String?; let active: Bool }
    private var loadRequest: LoadRequest { .init(tagID: tagID, active: canRunLiveTasks) }

    /// Creates the view.
    /// - Parameters:
    ///   - viewModel: The Crypto hub view model.
    ///   - tagID: The Crypto tag's live Gamma id.
    public init(viewModel: CryptoHubViewModel, tagID: String?) {
        self._viewModel = State(initialValue: viewModel)
        self.tagID = tagID
    }

    public var body: some View {
        let visibleEvents = viewModel.visibleEvents
        let isFiltered = !viewModel.selectedTimeframes.isEmpty || !viewModel.selectedAssets.isEmpty || !viewModel.selectedKinds.isEmpty
        // Hot Markets always reflects the Crypto major category, never disappearing or changing when switching sub-tabs.
        let pinnedForHot = viewModel.liveWindow.map { [$0] } ?? []
        let hotEvents = HotMarketSelection.events(pinnedForHot + viewModel.classifiedEvents.map(\.event))
        let hotIDs = Set(hotEvents.map(\.id))
        let remainingEvents = isFiltered ? visibleEvents : visibleEvents.filter { !hotIDs.contains($0.event.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                if !hotEvents.isEmpty {
                    HotMarketsCarousel(events: hotEvents, title: "Hot crypto markets")
                }
                subTabPillRow
                filterRow
                header
                liveWindowRow(excluding: hotIDs)
                content(events: remainingEvents, hasFeaturedMarkets: !hotEvents.isEmpty || viewModel.showsLiveWindow)
            }
            .padding(.horizontal, DSLayout.margin)
            .padding(.vertical, DSLayout.spacing)
        }
        .owningRootScroll("crypto.feed")
        .accessibilityIdentifier("root.scroll.crypto")
        .background(DSColor.background)
        .environment(\.isHomeFeedActive, canRunLiveTasks)
        .eventDetailDestination()
        .homeNavigationDestination(for: MarketNavigationTarget.self) {
            MarketDetailView(target: $0)
        }
        .homeNavigationDestination(for: CryptoUpDownNavigationTarget.self) { target in
            LiveWindowDestination(
                target: target,
                hubViewModel: viewModel,
                tradeContext: $tradeContext
            )
            .environment(\.isHomeFeedActive, canRunLiveTasks)
        }
        .onChange(of: tradeContext?.id) { _, id in
            if id != nil { tradePresented = true }
        }
        .tradeSheet(item: $tradeContext, onDismiss: { tradePresented = false }) { context in
            TradeSheet(
                viewModel: TradeSheetViewModel(
                    market: context.market,
                    side: context.side,
                    submitter: tradeSubmitter,
                    initialDollars: context.initialDollars
                )
            )
        }
        .task(id: loadRequest) {
            guard loadRequest.active, let tagID = loadRequest.tagID else { return }
            await viewModel.loadIfNeeded(tagID: tagID)
        }
        .task(id: canRunLiveTasks) {
            guard canRunLiveTasks, !Task.isCancelled else { return }
            // A cached page may have missed a boundary while it was inactive.
            // A cold catalogue load already resolves the pinned window in parallel.
            if viewModel.state == .loaded { await viewModel.loadLiveWindow() }
            guard !Task.isCancelled else { return }
            await followLiveWindow()
        }
        .rootRefreshable { await viewModel.refresh() }
    }

    /// Builds the BTC-live view model when a Crypto Up/Down card is tapped.
    @Environment(\.btcLiveFactory) private var btcLiveFactory
    /// The (simulated) trade submitter for the trade sheet opened from a live quick-bet.
    @Environment(\.tradeSubmitter) private var tradeSubmitter
    /// The context that presents the mock trade sheet, when a quick-bet is tapped on the
    /// live BTC screen. Same pattern as `EventDetailView.tradeContext`.
    @State private var tradeContext: TradeSheetContext?

    // MARK: - Timeframe chip row

    private var timeframeChipRow: some View {
        let options: [(CryptoHubViewModel.Timeframe, String)] = [(.fiveMin, "5 Min"), (.fifteenMin, "15 Min"), (.hourly, "1 Hour")]
        return CheckboxFilters("Duration", items: options.map { .init(id: $0.1, title: $0.1, symbol: "clock") },
                        selected: Set(options.filter { viewModel.selectedTimeframes.contains($0.0) }.map { $0.1 })) { id in
            guard let timeframe = options.first(where: { $0.1 == id })?.0 else { return }
            if viewModel.selectedTimeframes.contains(timeframe) { viewModel.selectedTimeframes.remove(timeframe) }
            else { viewModel.selectedTimeframes.insert(timeframe) }
        }
    }

    private var filterRow: some View {
        FilterControlRow {
            CheckboxFilters("Asset", items: viewModel.availableAssets.map { .init(id: $0, title: $0) },
                            selected: viewModel.selectedAssets) { symbol in
                if viewModel.selectedAssets.contains(symbol) { viewModel.selectedAssets.remove(symbol) }
                else { viewModel.selectedAssets.insert(symbol) }
            }
            timeframeChipRow
            sortMenu
            periodMenu
        }
    }

    // MARK: - Header (title + search/filter icons + sort/period menus)

    private var header: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            HStack {
                Text("Crypto").font(DSFont.title).foregroundStyle(DSColor.textPrimary)
                Spacer()
            }
        }
    }

    private var sortMenu: some View {
        FilterDropdown("Sort", options: [
            .init(id: CryptoHubViewModel.SortOption.volume24hr, title: "24hr Volume"),
            .init(id: .totalVolume, title: "Total Volume"), .init(id: .liquidity, title: "Liquidity"),
            .init(id: .newest, title: "Newest"), .init(id: .endingSoon, title: "Ending Soon"), .init(id: .competitive, title: "Competitive")
        ], selected: Set([viewModel.sortOption])) { viewModel.sortOption = $0 }
    }
    private var periodMenu: some View {
        FilterDropdown("Period", options: [
            .init(id: CryptoHubViewModel.Period.all, title: "All"), .init(id: .daily, title: "Daily"),
            .init(id: .weekly, title: "Weekly"), .init(id: .monthly, title: "Monthly")
        ], selected: Set([viewModel.period])) { viewModel.period = $0 }
    }

    // MARK: - Sub-tabs

    private var selectedSubTabPill: CryptoHubViewModel.SubTab {
        viewModel.selectedKinds.first ?? .all
    }

    private var subTabPillRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                SubSectionPillButton(
                    "All",
                    isSelected: viewModel.selectedKinds.isEmpty,
                    pillID: CryptoHubViewModel.SubTab.all
                ) {
                    viewModel.selectedKinds = []
                }
                ForEach([CryptoHubViewModel.SubTab.upDown, .aboveBelow, .priceRange, .hitPrice], id: \.self) { tab in
                    SubSectionPillButton(
                        title(for: tab),
                        isSelected: viewModel.selectedKinds == [tab],
                        pillID: tab
                    ) {
                        viewModel.selectedKinds = [tab]
                    }
                }
            }
            .subSectionPillTrack(selectedID: selectedSubTabPill)
            .padding(.vertical, 2)
        }
    }

    private func title(for tab: CryptoHubViewModel.SubTab) -> String {
        switch tab {
        case .all: return "All"
        case .upDown: return "Up / Down"
        case .aboveBelow: return "Above / Below"
        case .priceRange: return "Price Range"
        case .hitPrice: return "Hit Price"
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func content(events: [(event: Event, kind: CryptoMarketKind)], hasFeaturedMarkets: Bool) -> some View {
        switch viewModel.state {
        case .idle, .loading:
            SkeletonView(.row, count: 3, placement: .inline)
        case .failed(let message):
            StateView(.error(message)).frame(height: 320)
        case .loaded:
            if events.isEmpty && !hasFeaturedMarkets {
                StateView(.empty).frame(height: 320)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(events, id: \.event.id) { item in
                        EventMarketFeedRow(event: item.event, isUpDown: item.kind == .upDown)
                    }
                }
            }
        }
    }

    /// Keeps the pinned card on the current window for as long as the hub is on screen.
    ///
    /// Sleeps to the *window boundary* rather than on a fixed interval: a repeating 5-minute
    /// timer started mid-window would settle permanently out of phase. A second request
    /// covers the short publication delay Gamma sometimes has at the boundary.
    private func followLiveWindow() async {
        while canRunLiveTasks && !Task.isCancelled {
            let wait = viewModel.nextLiveWindowBoundary.timeIntervalSinceNow
            do {
                try await Task.sleep(for: .seconds(max(wait, 0)))
                guard canRunLiveTasks, !Task.isCancelled else { return }
                if await !viewModel.loadLiveWindow() {
                    try await Task.sleep(for: .seconds(3))
                    guard canRunLiveTasks, !Task.isCancelled else { return }
                    await viewModel.loadLiveWindow()
                }
            } catch {
                return
            }
        }
    }

    /// The pinned BTC Up/Down 5m card, matching the card `polymarket.com/crypto` leads with.
    ///
    /// Rendered outside `content` so it survives the list's loading/empty states — the
    /// window is resolved by a separate request and shouldn't blink out while the tag list
    /// reloads.
    @ViewBuilder
    private func liveWindowRow(excluding hotIDs: Set<String>) -> some View {
        if viewModel.showsLiveWindow, let event = viewModel.liveWindow, !hotIDs.contains(event.id) {
            EventMarketFeedRow(event: event, isUpDown: true)
        }
    }
}

/// Hosts a pushed live-window screen, advancing in place when "Next window →" is tapped.
///
/// Reads `dismiss` from inside the pushed destination — `CryptoHubView` is the stack's
/// root, so its own `dismiss` is a no-op. When a window settles and "Next window →" is tapped,
/// this host resolves the next window in the same series via `hubViewModel.nextWindow(after:)`
/// and updates `currentTarget` in place so the user stays on the live screen without having
/// to pop back to the hub. Failed preparation keeps the current event available for retry.
struct LiveWindowDestination: View {
    @Environment(\.btcLiveFactory) private var btcLiveFactory
    @Environment(\.socialStripFactory) private var socialStripFactory
    @Environment(\.liveActivityCoordinator) private var liveActivityCoordinator
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.scenePhase) private var scenePhase

    let hubViewModel: CryptoHubViewModel
    @Binding var tradeContext: TradeSheetContext?

    @State private var currentTarget: CryptoUpDownNavigationTarget
    @State private var currentViewModel: BTCLiveViewModel?
    @State private var replacementTask: Task<Void, Never>?
    @State private var replacementGeneration = 0
    @State private var isDestinationActive = false
    @State private var isAdvancing = false
    @State private var advanceFailed = false
    @State private var showsRulesSheet = false
    @State private var showsDiscussSheet = false

    private var canRunLiveTasks: Bool {
        isHomeFeedActive && scenePhase == .active && tradeContext == nil
    }

    init(
        target: CryptoUpDownNavigationTarget,
        hubViewModel: CryptoHubViewModel,
        tradeContext: Binding<TradeSheetContext?>
    ) {
        self.hubViewModel = hubViewModel
        self._tradeContext = tradeContext
        self._currentTarget = State(initialValue: target)
    }

    var body: some View {
        Group {
        if let currentViewModel {
            BTCLiveView(
                viewModel: currentViewModel,
                onNextWindow: { requestNextWindow() },
                onCountdownEnded: { requestNextWindow(referenceTime: currentViewModel.estimatedServerTime) }
            ) {
                if isAdvancing { ProgressView("Loading next round…") }
                if advanceFailed {
                    Text("Couldn't load the next round. Your current chart is still available.")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                    Button("Retry next round") { requestNextWindow() }.buttonStyle(.glass)
                }
                PaperPositionsView(marketID: currentTarget.market.id)
                RulesExpander(eventDescription: nil, marketRules: marketRules,
                              marketContext: MarketContext(market: currentTarget.market))
            }
            .id(currentTarget.eventID)
            .detailToolbar(
                title: currentTarget.market.groupItemTitle ?? currentTarget.market.question,
                actions: liveActivityCoordinator == nil ? [.rules, .link] : [.liveActivity, .rules, .link],
                shareURL: currentTarget.market.shareURL,
                segments: socialStripFactory == nil ? nil : [.init(title: "Market"), .init(title: "Chat")],
                selection: socialStripFactory == nil ? nil : Binding(
                    get: { showsDiscussSheet ? 1 : 0 },
                    set: { showsDiscussSheet = $0 == 1 }
                ),
                isTrackingLiveActivity: liveActivityCoordinator?.isTracking(upDownTarget: currentTarget) ?? false,
                onAction: handleHeaderAction
            )
            .sheet(isPresented: $showsRulesSheet) {
                ScrollView {
                    RulesExpander(eventDescription: nil, marketRules: marketRules, startsExpanded: true, marketContext: MarketContext(market: currentTarget.market))
                        .padding(DSLayout.margin)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .background(DSColor.background)
            }
            .sheet(isPresented: $showsDiscussSheet) {
                if let socialStripFactory {
                    SocialStripSheet(
                        viewModel: socialStripFactory(
                            eventID: currentTarget.eventID,
                            conditionId: currentTarget.market.conditionId,
                            markets: [currentTarget.market], commentScope: currentTarget.commentScope
                        ),
                        title: currentTarget.market.groupItemTitle ?? currentTarget.market.question
                    )
                }
            }
        }
        }
        .onAppear {
            isDestinationActive = true
            if currentViewModel == nil, let btcLiveFactory {
                currentViewModel = makeLiveViewModel(for: currentTarget, factory: btcLiveFactory)
            }
            if canRunLiveTasks, currentViewModel?.hasWindowClosed == true, currentTarget.series != nil, !isAdvancing {
                requestNextWindow(referenceTime: currentViewModel?.estimatedServerTime)
            }
        }
        .onChange(of: canRunLiveTasks) { _, active in
            if !active {
                cancelReplacement()
            } else if currentViewModel?.hasWindowClosed == true, currentTarget.series != nil, !isAdvancing {
                requestNextWindow(referenceTime: currentViewModel?.estimatedServerTime)
            }
        }
        .onDisappear {
            isDestinationActive = false
            cancelReplacement()
            currentViewModel?.stop()
        }
    }

    private func makeLiveViewModel(
        for target: CryptoUpDownNavigationTarget,
        factory: BTCLiveViewModelFactory
    ) -> BTCLiveViewModel {
        factory(target.liveContext) { side, dollars in
            guard isDestinationActive, canRunLiveTasks, currentTarget.eventID == target.eventID,
                  currentTarget.assetID == target.assetID,
                  let tradeSide = target.tradeSide(for: side) else { return }
            tradeContext = TradeSheetContext(
                market: target.market,
                side: tradeSide,
                initialDollars: dollars > 0 ? dollars : nil
            )
        }
    }

    private func cancelReplacement() {
        replacementGeneration += 1
        replacementTask?.cancel()
        replacementTask = nil
        isAdvancing = false
    }

    private func requestNextWindow(referenceTime: Date? = nil) {
        guard isDestinationActive, canRunLiveTasks, let btcLiveFactory else { return }
        cancelReplacement()
        let generation = replacementGeneration
        let target = currentTarget
        isAdvancing = true
        advanceFailed = false
        replacementTask = Task {
            await advanceToNextWindow(after: target, referenceTime: referenceTime, factory: btcLiveFactory, generation: generation)
        }
    }

    private func advanceToNextWindow(
        after target: CryptoUpDownNavigationTarget,
        referenceTime: Date?,
        factory: BTCLiveViewModelFactory,
        generation: Int
    ) async {
        defer {
            if generation == replacementGeneration {
                isAdvancing = false
                replacementTask = nil
            }
        }
        let maxAttempts = 12
        var lastFetchedNext: CryptoUpDownNavigationTarget?

        for attempt in 0..<maxAttempts {
            guard canCommitReplacement(after: target, generation: generation) else { return }
            let floorNextSlot = target.windowEnd.addingTimeInterval(1)
            let queryTime: Date
            if attempt == 0, let referenceTime {
                queryTime = max(referenceTime, floorNextSlot)
            } else {
                queryTime = max(Date(), floorNextSlot)
            }

            let next: CryptoUpDownNavigationTarget?
            if let existing = lastFetchedNext {
                next = existing
            } else {
                next = await hubViewModel.nextWindow(after: target, referenceTime: queryTime)
                if let next { lastFetchedNext = next }
            }
            guard canCommitReplacement(after: target, generation: generation) else { return }

            if let next {
                let preparedModel = makeLiveViewModel(for: next, factory: factory)
                var committed = false
                defer { if !committed { preparedModel.stop() } }
                do {
                    try await preparedModel.prepareForPresentation()
                    guard canCommitReplacement(after: target, generation: generation) else { return }
                    if preparedModel.matches(next.liveContext) {
                        currentViewModel?.stop()
                        currentViewModel = preparedModel
                        currentTarget = next
                        committed = true
                        await hubViewModel.loadLiveWindow()
                        return
                    }
                } catch {
                    guard canCommitReplacement(after: target, generation: generation) else { return }
                    if attempt == maxAttempts - 1, preparedModel.matches(next.liveContext) {
                        currentViewModel?.stop()
                        currentViewModel = preparedModel
                        currentTarget = next
                        committed = true
                        await hubViewModel.loadLiveWindow()
                        return
                    }
                }
            }

            if attempt < maxAttempts - 1 {
                do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            }
        }

        guard canCommitReplacement(after: target, generation: generation) else { return }
        advanceFailed = true
    }

    private func canCommitReplacement(after target: CryptoUpDownNavigationTarget, generation: Int) -> Bool {
        !Task.isCancelled && isDestinationActive && canRunLiveTasks
            && generation == replacementGeneration
            && currentTarget.eventID == target.eventID && currentTarget.assetID == target.assetID
    }

    private var marketRules: [RulesExpander.MarketRule] {
        guard let rules = currentTarget.market.rules, !rules.isEmpty else { return [] }
        return [RulesExpander.MarketRule(
            id: currentTarget.market.id,
            title: currentTarget.market.groupItemTitle ?? currentTarget.market.question,
            text: rules
        )]
    }

    private func handleHeaderAction(_ action: DetailToolbarActions) {
        if action.contains(.liveActivity) { liveActivityCoordinator?.toggle(upDownTarget: currentTarget) }
        if action.contains(.rules) { showsRulesSheet = true }
        if action.contains(.discuss) { showsDiscussSheet = true }
    }
}
