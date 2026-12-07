import SwiftUI
import MarketsDomain
import DesignSystem
import LiveStatsDomain
import LiveStatsPresentation

/// Shared match identity, Market/Chat content, a real broadcast entry and a same-owner stats sheet.
public struct EsportsMatchDetailView: View {
    @State private var viewModel: EsportsMatchDetailViewModel
    @Environment(\.socialStripFactory) private var socialStripFactory
    @Environment(\.tradeSubmitter) private var tradeSubmitter
    @Environment(\.liveActivityCoordinator) private var liveActivityCoordinator
    @Environment(\.sportsTeamDirectory) private var teamDirectory
    @State private var directoryTeams: [GameTeam] = []
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @State private var socialStrip: SocialStripViewModel?
    private enum DetailTab: Equatable { case market, chat, livestream }
    @State private var selectedTab = DetailTab.market
    @State private var tradeContext: TradeSheetContext?
    @State private var tradePresented = false
    private var backgroundLiveActive: Bool {
        scenePhase == .active && isHomeFeedActive && tradeContext == nil && !tradePresented
    }
    @State private var selectedMarketID: String?
    @State private var showsRulesSheet = false
    @State private var showsDiscussSheet = false
    @State private var showsStatsSheet = false

    public init(viewModel: EsportsMatchDetailViewModel) {
        self._viewModel = State(initialValue: viewModel)
    }
    private var detailTabs: [DetailTab] {
        [.market] + (socialStripFactory == nil ? [] : [.chat]) + (viewModel.broadcastURL == nil ? [] : [.livestream])
    }
    private var kind: SportKind {
        let leagueKind = SportKind(league: viewModel.league?.id)
        return leagueKind == .unknown ? EventSportsIdentity.kind(for: viewModel.event) : leagueKind
    }
    private var currentMatch: MatchState? {
        guard var match = viewModel.matchState else { return nil }
        match.homeTeam = match.homeTeam ?? viewModel.info.home.name
        match.awayTeam = match.awayTeam ?? viewModel.info.away.name
        match.league = match.league ?? kind.rawValue
        return match
    }
    private var selectedMarket: Market? {
        viewModel.event.markets.first { $0.id == selectedMarketID } ?? viewModel.moneylineMarket ?? viewModel.event.markets.first
    }
    private var marketRules: [RulesExpander.MarketRule] {
        guard let market = selectedMarket, let text = market.rules, !text.isEmpty else { return [] }
        return [.init(id: market.id, title: market.groupItemTitle ?? market.question, text: text)]
    }

    public var body: some View {
        page
            .hidesTabBar()
            .detailToolbar(
                title: "Esports",
                actions: liveActivityCoordinator == nil
                    ? [.rules, .discuss, .bookmark, .link]
                    : [.liveActivity, .rules, .discuss, .bookmark, .link],
                shareURL: viewModel.event.shareURL,
                isTrackingLiveActivity: liveActivityCoordinator?.isTracking(event: viewModel.event, isEsportsOverride: true) ?? false,
                onAction: handleToolbarAction
            )
            .homeNavigationDestination(for: MarketNavigationTarget.self) { target in MarketDetailView(target: target) }
            .task(id: backgroundLiveActive) {
                guard backgroundLiveActive else { viewModel.stop(); return }
                viewModel.start()
                await viewModel.refresh()
            }
            .onDisappear { viewModel.stop() }
            .task(id: viewModel.event.id) {
                let teams = (try? await teamDirectory?.teams(for: viewModel.event, league: viewModel.league?.id)) ?? []
                guard !Task.isCancelled else { return }
                directoryTeams = teams
            }
            .task(id: "\(viewModel.event.id):\(viewModel.event.seriesID ?? ""):\(viewModel.event.markets.map(\.id).joined(separator: ","))") {
                guard let factory = socialStripFactory else { return }
                socialStrip = factory(eventID: viewModel.event.id, conditionId: viewModel.moneylineMarket?.conditionId,
                                      markets: viewModel.event.markets, commentScope: viewModel.event.discussionScope)
            }
            .onChange(of: selectedTab) { _, tab in
                if tab == .livestream { Task { await viewModel.requestStream() } }
            }
            .onChange(of: viewModel.broadcastURL) { _, url in
                if url == nil, selectedTab == .livestream { selectedTab = .market }
            }
            .environment(\.isHomeFeedActive, backgroundLiveActive)
            .onChange(of: tradeContext?.id) { _, id in
                if id != nil { tradePresented = true }
            }
            .tradeSheet(item: $tradeContext, onDismiss: { tradePresented = false }) { context in
                TradeSheet(viewModel: TradeSheetViewModel(market: context.market, side: context.side, submitter: tradeSubmitter))
            }
            .sheet(isPresented: $showsStatsSheet) {
                NavigationStack {
                    ScrollView {
                        VStack(spacing: DSLayout.spacing) {
                            EsportsScoreboardView(model: viewModel.scoreboard)
                            SportDetailsPanel(match: currentMatch, kind: kind)
                        }.padding(DSLayout.margin)
                    }
                    .background(DSColor.background)
                    .navigationTitle("Match statistics")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsStatsSheet = false }
                                .accessibilityIdentifier("sports.stats.done")
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .accessibilityIdentifier("sports.stats.sheet")
            }
            .sheet(isPresented: $showsRulesSheet) {
                ScrollView {
                    RulesExpander(eventDescription: viewModel.event.description, marketRules: marketRules, startsExpanded: true,
                                  marketContext: selectedMarket.map { MarketContext(market: $0) })
                        .padding(DSLayout.margin)
                }
                .presentationDetents([.medium, .large]).background(DSColor.background)
            }
            .sheet(isPresented: $showsDiscussSheet) {
                ScrollView {
                    if let socialStrip { EventChatCommentsView(viewModel: socialStrip) }
                }
                .presentationDetents([.medium, .large]).background(DSColor.background)
            }
    }

    @ViewBuilder private var page: some View {
        if let header = SportsMatchHeaderModel(event: viewModel.event, result: viewModel.result, match: currentMatch, directory: directoryTeams) {
            SportsMatchPage(model: header, onStats: { showsStatsSheet = true }) {
                SegmentToggle(segments: detailTabs.map { tab in
                    switch tab {
                    case .market: .init(title: "Market")
                    case .chat: .init(title: "Chat")
                    case .livestream: .init(title: "Livestream", showsLiveDot: viewModel.isLive)
                    }
                }, selection: Binding(
                    get: { detailTabs.firstIndex(of: selectedTab) ?? 0 },
                    set: { if detailTabs.indices.contains($0) { selectedTab = detailTabs[$0] } }
                ))
                .accessibilityElement(children: .contain).accessibilityIdentifier("esports.detail.segment")
                switch selectedTab {
                case .chat:
                    if let socialStrip {
                        EventChatCommentsView(viewModel: socialStrip)
                            .padding(.horizontal, -DSLayout.margin)
                    }
                case .livestream:
                    EsportsBroadcastPanel(stream: viewModel.stream, imageURL: viewModel.event.imageURL,
                                          broadcastURL: viewModel.broadcastURL, isLive: viewModel.isLive, hasEnded: viewModel.hasEnded)
                case .market:
                    EsportsScoreboardView(model: viewModel.scoreboard)
                    if let moneyline = viewModel.moneylineMarket {
                        MarketDetailProbabilityChart(markets: [moneyline], includesAllOutcomes: true)
                            .padding(.horizontal, -DSLayout.margin)
                    } else {
                        Text("Full-match win probability is unavailable.").font(.caption).foregroundStyle(DSColor.textSecondary)
                    }
                    ForEach(viewModel.groups, id: \.group) { entry in
                        MarketGroupSection(group: entry.group, markets: entry.markets, eventID: viewModel.event.id, event: viewModel.event,
                                           onMarketSelection: { selectedMarketID = $0.id }, onSelect: presentTrade)
                    }
                    RulesExpander(eventDescription: viewModel.event.description, marketRules: marketRules,
                                  marketContext: selectedMarket.map { MarketContext(market: $0) })
                    EventTopHoldersView(event: viewModel.event)
                }
            }
        } else {
            // The destination normally gates this. Refreshes/previews must still remain renderable.
            EventDetailView(event: viewModel.event)
        }
    }

    private func handleToolbarAction(_ action: DetailToolbarActions) {
        if action.contains(.liveActivity) {
            liveActivityCoordinator?.toggle(event: viewModel.event, focusMarket: selectedMarket, isEsportsOverride: true)
        }
        if action.contains(.rules) { showsRulesSheet = true }
        if action.contains(.discuss) {
            if detailTabs.contains(.chat) { selectedTab = .chat } else { showsDiscussSheet = true }
        }
    }
    private func presentTrade(_ market: Market, _ side: Side) {
        selectedMarketID = market.id
        tradeContext = TradeSheetContext(market: market, side: side)
    }
}
