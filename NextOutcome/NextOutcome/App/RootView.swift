//
//  RootView.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import SwiftUI
import Observation
import DesignSystem
import MarketsDomain
import MarketsPresentation
import OrderbookPresentation
import OrderbookDomain
import LiveStatsDomain
import LiveStatsPresentation
import PortfolioPresentation
import PortfolioDomain
import TradingDomain
import TradingPresentation
import SharedDomain
import LiveActivityDomain

/// The top-level screen of the app: Home, Perps, Account, and Search.
/// Account owns the personal settings and navigation previously reached from the top bar.
///
/// `RootView` owns the long-lived view models and the shared factories/services. It
/// holds the tab-driving view models in `@State` so their loaded data survives when the
/// user switches tabs, and it injects the factories into the SwiftUI environment so deep
/// child screens can build their own view models without importing the Data layer.
struct RootView: View {
    @State private var theme = ThemeManager()
    @State private var launchReadiness = LaunchReadiness(intro: .coldStart)
    @State private var launchExitFinished = false
    private var presentsLaunch: Bool { launchReadiness.isPresented || !launchExitFinished }
    @State private var previewPurchasePresented = false
    private enum RootTab: Hashable { case home, perps, account, search }
    @State private var selectedRootTab: RootTab = .home
    @State private var accountTabGlyph: AccountTabGlyph?
    @State private var homePath = NavigationPath()
    @State private var rootHeaderScroll = RootHeaderScrollState()
    private var isRootUncovered: Bool {
        scenePhase == .active && !presentsLaunch && !isGlobePresented
            && !previewPurchasePresented
    }
    private var isHomeTabUncovered: Bool {
        isRootUncovered && selectedRootTab == .home
    }
    private var selectedRootScrollScopeID: String {
        switch selectedRootTab {
        case .home: return "home:\(selectedCategory.id)"
        case .perps: return "perps"
        case .account: return "account"
        case .search: return "search"
        }
    }
    private var activeRootScrollScopeID: String? {
        isRootUncovered ? selectedRootScrollScopeID : nil
    }
    // These view models are stored on the root view so their data stays alive
    // even when the user switches between tabs.

    /// Drives the Home tab's market/event feed.
    @State private var eventListViewModel: EventListViewModel
    @State private var categoryFeedModels: [String: EventListViewModel]
    @State private var warmedCategoryIDs: Set<String> = ["all"]
    private let makeCategoryFeedModel: () -> EventListViewModel
    @State private var searchViewModel: SearchViewModel
    /// Drives the World Cup hub shown in the Home tab when that category is selected.
    @State private var worldCupViewModel: WorldCupHubViewModel
    /// Drives the Breaking movers feed shown in the Home tab when that category is selected.
    @State private var breakingViewModel: BreakingViewModel
    /// Drives the Politics hub shown in the Home tab when that category is selected.
    @State private var politicsHubViewModel: PoliticsHubViewModel
    /// Drives the Sports hub shown in the Home tab when that category is selected.
    @State private var sportsHubViewModel: SportsHubViewModel
    /// Drives the Crypto hub shown in the Home tab when that category is selected.
    @State private var cryptoHubViewModel: CryptoHubViewModel
    /// Drives the Esports hub shown in the Home tab when that category is selected.
    @State private var esportsHubViewModel: EsportsHubViewModel
    /// Drives the Esports hub's Leaderboard tab.
    @State private var esportsLeaderboardViewModel: EsportsLeaderboardViewModel
    /// Shared use case for building Sports league detail screens on demand.
    private let fetchAllEventsUseCase: FetchAllEventsUseCase
    private let fetchEventUseCase: FetchEventUseCase
    private let fetchEventRecommendationsUseCase: FetchEventRecommendationsUseCase
    /// Loads a selected sport's games, paged — used by the Sports hub's league screens.
    private let fetchSportsGamesUseCase: FetchSportsGamesUseCase
    /// Resolves the home rail's curated additional categories to live tag ids.
    @State private var hubTabsViewModel: HubTabsViewModel

    // Factories and services below are handed to child views through the SwiftUI
    // environment. They aren't `@State` because they're immutable and don't drive UI.

    /// View model for the leaderboard screen reached from Account.
    private let leaderboardViewModel: LeaderboardViewModel
    private let publicProfileRepository: any PublicProfileRepository
    /// Lazily builds a live market view model once a detail screen knows its asset ID.
    private let marketLiveFactory: MarketLiveViewModelFactory
    /// Lazily builds an order book view model for a given asset ID.
    private let orderbookFactory: OrderbookViewModelFactory
    /// Lazily builds the "top holders" view model for a market's condition ID.
    private let marketHoldersFactory: MarketHoldersViewModelFactory
    private let perpetualHoldersFactory: PerpetualHoldersViewModelFactory
    /// Lazily builds the event detail social strip view model.
    private let socialStripFactory: SocialStripViewModelFactory
    private let fetchPerpetualMarkets: () async throws -> [PerpetualMarket]
    private let fetchPerpetualCandles: (Int, PerpetualChartRange) async throws -> [PerpetualCandle]
    private let fetchPerpetualMarkHistory: (Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint]
    private let fetchPerpetualSparkline: (Int) async throws -> [PerpetualMarkPoint]
    @Environment(\.scenePhase) private var scenePhase
    /// Lazily builds the bespoke movers detail view model when a Breaking row is tapped.
    private let moversDetailFactory: MoversDetailViewModelFactory
    /// Lazily builds the esports match detail view model when a match is tapped.
    private let esportsMatchDetailFactory: EsportsMatchDetailViewModelFactory
    /// Builds the team-profile view model when a game card's team logo is tapped.
    private let teamProfileFactory: TeamProfileViewModelFactory
    /// Supplies price-history data to charts without exposing the Data layer.
    private let priceHistoryProvider: PriceHistoryProvider
    private let perpetualStream: any PerpetualStreaming
    private let probabilityStream: any ProbabilityStreaming
    private let marketExecutions: ObserveMarketExecutions
    private let recentMarketTrades: FetchRecentTradesUseCase
    private let sportsTeamDirectory: SportsTeamDirectoryProvider
    /// Lazily builds the BTC 5-minute live screen view model.
    private let btcLiveFactory: BTCLiveViewModelFactory
    /// Handles (simulated) order submission for the mock trade sheet.
    private let tradeSubmitter: TradeSubmitting
    /// Local virtual balance and positions shared by every simulated trade screen.
    @State private var paperAccount: PaperAccountModel
    /// Coordinates Dynamic Island and Lock Screen Live Activities.
    @State private var liveActivityCoordinator: LiveActivityCoordinator
    @State private var deepLinkTask: Task<Void, Never>?
    /// Streams live sports-stats updates to the Live sub-tab.
    private let sportsStreamer: any SportsStateStreaming

    /// Which feed category the Home tab currently shows (e.g. trending, World Cup).
    /// DEBUG builds honour a `-preselectCategory <slug> <tagID>` launch argument so
    /// simulator-driven verification can land directly on a rail category.
    @State private var selectedCategory: HubTab = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-preselectCategory"), args.count > index + 2 {
            let requested = HubTab(id: args[index + 1], title: args[index + 1], glyph: nil,
                                   activeColor: DSColor.accent, tagID: args[index + 2])
            return requested.isVisibleInPredictionNavigation ? requested : .all
        }
        #endif
        return .all
    }()
    /// Whether the full-screen globe opened from Account is showing.
    @State private var isGlobePresented = false

    /// Builds the root view, resolving every view model and factory from the container.
    ///
    /// Everything is created exactly once here at launch so switching tabs never rebuilds
    /// (and thus never reloads) a screen's state.
    /// - Parameter container: The composition root that vends dependencies. Defaults to a
    ///   fresh `AppContainer`; inject a custom one in previews or tests.
    @MainActor
    init(container: AppContainer = AppContainer()) {
        sportsTeamDirectory = container.makeSportsTeamDirectoryProvider()
        fetchPerpetualMarkHistory = { id, range in try await container.fetchPerpetualMarkHistory(id, range) }
        fetchPerpetualSparkline = container.fetchPerpetualSparkline
        // Create all required view models and helper objects once when the app starts.
        // The container hides how each object is built so the root view stays simple.
        let homeFeed = container.makeEventListViewModel()
        _eventListViewModel = State(initialValue: homeFeed)
        makeCategoryFeedModel = container.makeEventListViewModel
        _categoryFeedModels = State(initialValue: Dictionary(uniqueKeysWithValues: HubTab.fallbackNav.map {
            ($0.id, $0 == .all ? homeFeed : container.makeEventListViewModel())
        }))
        _searchViewModel = State(initialValue: container.makeSearchViewModel())
        _worldCupViewModel = State(initialValue: container.makeWorldCupHubViewModel())
        _breakingViewModel = State(initialValue: container.makeBreakingViewModel())
        let politics = container.makePoliticsHubViewModel()
        _politicsHubViewModel = State(initialValue: politics)
        // Load Politics lazily when the user opens PoliticsHubView rather than pulling
        // up to 1,000 events in the background at app launch.
        _sportsHubViewModel = State(initialValue: container.makeSportsHubViewModel())
        _cryptoHubViewModel = State(initialValue: container.makeCryptoHubViewModel())
        _esportsHubViewModel = State(initialValue: container.makeEsportsHubViewModel())
        _esportsLeaderboardViewModel = State(initialValue: container.makeEsportsLeaderboardViewModel())
        fetchAllEventsUseCase = container.makeFetchAllEventsUseCase()
        fetchEventUseCase = container.makeFetchEventUseCase()
        fetchEventRecommendationsUseCase = container.makeFetchEventRecommendationsUseCase()
        fetchSportsGamesUseCase = container.makeFetchSportsGamesUseCase()
        let hubTabs = container.makeHubTabsViewModel()
        _hubTabsViewModel = State(initialValue: hubTabs)

        leaderboardViewModel = container.makeLeaderboardViewModel()
        publicProfileRepository = container.makePublicProfileRepository()
        marketLiveFactory = container.makeMarketLiveFactory()
        orderbookFactory = container.makeOrderbookFactory()
        marketHoldersFactory = container.makeMarketHoldersFactory()
        perpetualHoldersFactory = container.makePerpetualHoldersFactory()
        socialStripFactory = container.makeSocialStripFactory()
        fetchPerpetualMarkets = container.fetchPerpetualMarkets
        fetchPerpetualCandles = container.fetchPerpetualCandles
        moversDetailFactory = container.makeMoversDetailFactory()
        esportsMatchDetailFactory = container.makeEsportsMatchDetailFactory()
        teamProfileFactory = container.makeTeamProfileFactory()
        priceHistoryProvider = container.makePriceHistoryProvider()
        probabilityStream = container.makeProbabilityStream()
        marketExecutions = container.makeMarketExecutions()
        recentMarketTrades = container.makeRecentMarketTrades()
        perpetualStream = container.makePerpetualStream()
        btcLiveFactory = container.makeBTCLiveFactory()
        tradeSubmitter = container.makeTradeSubmitter()
        sportsStreamer = container.makeSportsStreamer()
        _paperAccount = State(initialValue: container.makePaperAccountModel())
        _liveActivityCoordinator = State(initialValue: container.makeLiveActivityCoordinator())
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        var startup = LaunchReadiness(skip: args.contains("-skipLaunchScreen") || args.contains("-preselectCategory"),
                                      intro: .coldStart)
        if args.contains("-simulateLaunchFailure") { startup.receive(.failed) }
        if args.contains("-simulateLaunchReady") { startup.receive(.ready) }
        _launchReadiness = State(initialValue: startup)
        _launchExitFinished = State(initialValue: !startup.isPresented)
        #endif
    }

    /// The view hierarchy: the tab bar, plus the shared
    /// factories/services published into the environment for descendant views to read.
    var body: some View {
        ZStack {
            tabs
                .allowsHitTesting(!presentsLaunch)
                .accessibilityHidden(presentsLaunch)
            if presentsLaunch {
                LaunchLoadingView(readiness: $launchReadiness, onRetry: {
                    launchReadiness.retry()
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-simulateLaunchRetryReady") {
                        launchReadiness.receive(.ready)
                    } else {
                        Task { await eventListViewModel.refresh() }
                    }
                    #else
                    Task { await eventListViewModel.refresh() }
                    #endif
                }, backdropDark: theme.isDarkMode, onExit: { launchExitFinished = true })
                .zIndex(10)
            }
        }
        .onChange(of: eventListViewModel.launchLoadOutcome, initial: true) { _, outcome in
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-simulateSlowLaunch") || arguments.contains("-simulateLaunchReady") { return }
            if arguments.contains("-simulateLaunchFailure") { launchReadiness.receive(.failed); return }
            #endif
            if let outcome { launchReadiness.receive(outcome) }
        }
        .tint(DSColor.accent)
        .preferredColorScheme(launchReadiness.isPresented ? .dark : (theme.isDarkMode ? .dark : .light))
        .environment(theme)
        .background(DSColor.background)
        .fullScreenCover(isPresented: $isGlobePresented) {
            GlobeExplorerView(viewModel: worldCupViewModel) { isGlobePresented = false }
        }
        // Provide shared factories and services to child views through environment keys.
        .environment(\.marketLiveFactory, marketLiveFactory)
        .environment(\.orderbookFactory, orderbookFactory)
        .environment(\.marketHoldersFactory, marketHoldersFactory)
        .environment(\.perpetualHoldersFactory, perpetualHoldersFactory)
        .environment(\.socialStripFactory, socialStripFactory)
        .environment(\.moversDetailFactory, moversDetailFactory)
        .environment(\.esportsMatchDetailFactory, esportsMatchDetailFactory)
        .environment(\.teamProfileFactory, teamProfileFactory)
        .environment(\.priceHistoryProvider, priceHistoryProvider)
        .environment(\.probabilityStream, probabilityStream)
        .environment(\.marketExecutions, marketExecutions)
        .environment(\.recentMarketTrades, recentMarketTrades)
        .environment(\.sportsTeamDirectory, sportsTeamDirectory)
        .environment(\.eventDetailLoader, fetchEventUseCase)
        .environment(\.eventRecommendationsLoader, fetchEventRecommendationsUseCase)
        .environment(\.perpetualStream, perpetualStream)
        .environment(\.btcLiveFactory, btcLiveFactory)
        .environment(\.cryptoHubViewModel, cryptoHubViewModel)
        .modifier(PreviewPurchasePresenter(isPresented: $previewPurchasePresented,
                                           fetchEvent: fetchEventUseCase,
                                           submitter: tradeSubmitter, account: paperAccount))
        .environment(\.tradeSubmitter, tradeSubmitter)
        .environment(\.paperAccount, paperAccount)
        .environment(\.publicProfileRepository, publicProfileRepository)
        .environment(\.discussionProfileDestination) { rawWallet in
            guard let wallet = WalletAddress(rawWallet) else { return nil }
            return AnyView(PublicProfileView(wallet: wallet, style: .page))
        }
        .environment(\.ownerPublicProfileProvider) { ownerPublicProfile() }
        .environment(\.ownerPublicProfileRefresh) {
            await paperAccount.reload()
            await paperAccount.refreshMarks()
        }
        .environment(\.tradingAccess, .allowed)
        .environment(\.sportsStreamer, sportsStreamer)
        .environment(\.liveActivityCoordinator, liveActivityCoordinator)
        .task { await paperAccount.observe() }
        .task {
            liveActivityCoordinator.registerBackgroundRefresh()
            liveActivityCoordinator.bind(paperAccount: paperAccount)
            liveActivityCoordinator.restoreIfNeeded()
        }
        .onChange(of: paperAccount.account) { _, snapshot in
            liveActivityCoordinator.handleAccountSnapshot(snapshot)
        }
        .alert(
            "Live Activity",
            isPresented: Binding(
                get: { liveActivityCoordinator.alertMessage != nil },
                set: { shown in if !shown { liveActivityCoordinator.alertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { liveActivityCoordinator.alertMessage = nil }
        } message: {
            Text(liveActivityCoordinator.alertMessage ?? "")
        }
        .onOpenURL { url in
            handleActivityDeepLink(url)
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await hubTabsViewModel.loadDynamicTabsIfNeeded() }
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active, presentsLaunch else { return }
            await eventListViewModel.apply(category: .all)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            paperAccount.setActive(phase == .active)
            liveActivityCoordinator.handleScenePhase(phase)
        }
        .background { PaperRiskObserver(account: paperAccount, stream: perpetualStream) }
        .background { AccountTabBalanceObserver(account: paperAccount, glyph: $accountTabGlyph) }


    }

    /// Each destination gets its own `NavigationStack`, retaining navigation across tab switches.
    private var tabs: some View {
        // A tab view with its own navigation stack for each section.
        TabView(selection: $selectedRootTab) {
            Tab(value: RootTab.home) {
                NavigationStack(path: $homePath) {
                    chrome(scopeID: "home:\(selectedCategory.id)", tabs: categoryPages) { homeCategoryPages }
                        .homeNavigationRoot(cryptoHub: cryptoHubViewModel,
                                            politicsHub: politicsHubViewModel,
                                            esportsHub: esportsHubViewModel, path: $homePath,
                                            isTabActive: isHomeTabUncovered)
                }
            } label: {
                Image(systemName: "house")
            }
            .accessibilityLabel(Text("Home"))

            Tab(value: RootTab.perps) {
                NavigationStack {
                    PerpsView(fetchMarkets: fetchPerpetualMarkets, fetchCandles: fetchPerpetualCandles,
                              fetchMarkHistory: fetchPerpetualMarkHistory, fetchSparkline: fetchPerpetualSparkline,
                              isRootActive: selectedRootTab == .perps,
                              isRootUncovered: !presentsLaunch && !isGlobePresented
                                  && !previewPurchasePresented)
                        .rootContentUnderlap()
                        .rootHeaderScrollScope(id: "perps", state: rootHeaderScroll,
                                               isActive: activeRootScrollScopeID == "perps")
                }
            } label: {
                Image(systemName: "chart.xyaxis.line")
            }
            .accessibilityLabel(Text("Perps"))

            Tab(value: RootTab.account) {
                NavigationStack {
                    AccountView(isActive: selectedRootTab == .account && isRootUncovered,
                                leaderboardViewModel: leaderboardViewModel,
                                onOpenGlobe: { isGlobePresented = true })
                }
            } label: {
                if let accountTabGlyph {
                    Image(uiImage: accountTabGlyph.image).renderingMode(.template)
                } else {
                    Image(systemName: "person.crop.circle")
                }
            }
            .accessibilityLabel(Text("Account"))
            Tab(value: RootTab.search, role: .search) {
                NavigationStack {
                    SearchView(viewModel: searchViewModel, fetchPerpetualMarkets: fetchPerpetualMarkets,
                               fetchCandles: fetchPerpetualCandles, fetchMarks: fetchPerpetualMarkHistory)
                        .environment(\.isHomeFeedActive, selectedRootTab == .search && isRootUncovered)
                        .rootContentUnderlap()
                        .rootHeaderScrollScope(id: "search", state: rootHeaderScroll,
                                               isActive: activeRootScrollScopeID == "search")
                }
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel(Text("Search"))
        }
        .onChange(of: selectedRootScrollScopeID, initial: true) { _, id in
            rootHeaderScroll.setActiveScope(id)
        }
    }

    private var categoryPages: [HubTab] {
        var seen = Set<String>()
        let supplied = hubTabsViewModel.tabs.isEmpty ? HubTab.fallbackNav : hubTabsViewModel.tabs
        var pages = supplied.filter { seen.insert($0.id).inserted }
        if !seen.contains(selectedCategory.id) { pages.append(selectedCategory) }
        return pages
    }

    private func ownerPublicProfile() -> OwnerPublicProfile {
        guard let account = paperAccount.account else {
            let positions: OwnerPublicProfile.Positions = paperAccount.accountLoadMessage == nil
                ? .loading : .failed
            return OwnerPublicProfile(
                identity: PublicProfileIdentity(name: String(localized: "profile.owner")),
                positions: positions
            )
        }

        var latestFillDateByInstrumentID: [String: Date] = [:]
        var simulatedVolume = Decimal.zero
        for fill in account.fills {
            let instrumentID = fill.instrument.id
            latestFillDateByInstrumentID[instrumentID] = max(
                latestFillDateByInstrumentID[instrumentID] ?? fill.date, fill.date
            )
            simulatedVolume += abs(fill.amountUSD)
        }

        let positions = account.positions.map { position in
            let mark = paperAccount.currentMark(position.id)
            return PublicProfilePosition(
                id: position.id,
                title: position.instrument.title,
                outcome: position.instrument.outcome,
                quantity: position.quantity,
                currentValue: mark.map { position.equity(at: $0) },
                unrealizedPnL: mark.map { position.unrealizedPnL(at: $0) },
                lastActivity: latestFillDateByInstrumentID[position.instrument.id]
            )
        }
        return OwnerPublicProfile(
            identity: PublicProfileIdentity(name: String(localized: "profile.owner")),
            realizedPnL: account.realizedPnL,
            simulatedVolume: simulatedVolume,
            positions: .loaded(PublicProfilePositionSort.mostRecent.ordered(positions))
        )
    }

    private var homeCategoryPages: some View {
        let pages = categoryPages
        let selectedID = selectedCategory.id
        let warmed = warmedCategoryIDs
        let models = categoryFeedModels
        let activeScope = activeRootScrollScopeID
        return HomeCategoryPager(tabs: pages, selectedID: Binding(get: { selectedCategory.id }, set: { id in
            if let page = pages.first(where: { $0.id == id }) { selectedCategory = page }
        })) { page in
            Group {
                // A direct rail tap can select a distant page before its neighbours are warmed.
                if page.id == selectedID || warmed.contains(page.id) {
                    categoryContent(page, feedModel: models[page.id])
                } else {
                    DSColor.background
                }
            }
            .environment(\.registersHomeNavigation, false)
            .homeCategoryActivity(isSelected: activeScope == "home:\(page.id)" && homePath.isEmpty)
            .rootHeaderScrollScope(id: "home:\(page.id)", state: rootHeaderScroll,
                                   isActive: activeScope == "home:\(page.id)")
            .accessibilityHidden(page.id != selectedID)
        }
        .onChange(of: pages, initial: true) { _, pages in
            for page in pages where categoryFeedModels[page.id] == nil {
                categoryFeedModels[page.id] = makeCategoryFeedModel()
            }
            if let refreshed = pages.first(where: { $0.id == selectedCategory.id }) { selectedCategory = refreshed }
            warmCategories(around: selectedCategory.id, pages: pages)
        }
        .onChange(of: selectedID, initial: true) { _, id in
            warmCategories(around: id, pages: pages)
        }
        .accessibilityIdentifier("home.categoryPager")
    }

    private func warmCategories(around id: String, pages: [HubTab]) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        let target: Set<String> = (presentsLaunch || LowDataPolicy.disablesAdjacentTabPreload)
            ? [id]
            : Set(pages.enumerated().filter { abs($0.offset - index) <= 1 }.map { $0.element.id })
        if target != warmedCategoryIDs { warmedCategoryIDs = target }
    }

    @ViewBuilder private func categoryContent(_ page: HubTab, feedModel: EventListViewModel?) -> some View {
        if page == .worldCup {
            WorldCupHubView(viewModel: worldCupViewModel)
        } else if page == .breaking {
            BreakingView(viewModel: breakingViewModel,
                         isRootActive: selectedRootTab == .home && selectedCategory == page)
        } else if page == .sports {
            SportsHubView(viewModel: sportsHubViewModel, worldCupViewModel: worldCupViewModel,
                          fetchAllEvents: fetchAllEventsUseCase, fetchSportsGames: fetchSportsGamesUseCase)
        } else if page.id == "crypto" {
            CryptoHubView(viewModel: cryptoHubViewModel, tagID: page.tagID)
        } else if page.id == "esports" {
            EsportsHubView(viewModel: esportsHubViewModel, tagID: page.tagID,
                          leaderboard: AnyView(EsportsLeaderboardView(viewModel: esportsLeaderboardViewModel)))
        } else if let model = feedModel {
            EventListView(viewModel: model, selectedCategory: page,
                          politicsHubViewModel: page == .politics ? politicsHubViewModel : nil)
                .cryptoUpDownDestination(hubViewModel: cryptoHubViewModel)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Wraps a screen in the shared chrome (navigation title and optional category
    /// rail). Only the Home tab's content responds to the category rail, so every other tab
    /// hides it by passing `showsCategoryRail: false`.
    /// - Parameters:
    ///   - tabs: The tabs to show in the category rail. Defaults to the 5 pinned tabs; the
    ///     Home tab passes `hubTabsViewModel.tabs`, which grows once curated categories resolve.
    ///   - showsCategoryRail: Whether to show the Trending/World Cup/Breaking/… rail below the
    ///     top bar. Defaults to `true` (the Home tab).
    ///   - content: The tab's screen content to embed inside the chrome.
    /// - Returns: The content wrapped in `ShellChrome` below the native navigation bar.
    @ViewBuilder
    private func chrome<C: View>(scopeID: String, tabs: [HubTab] = HubTab.fallbackNav, showsCategoryRail: Bool = true, @ViewBuilder _ content: () -> C) -> some View {
        ShellChrome(
            tabs: tabs,
            selectedCategory: $selectedCategory,
            showsCategoryRail: showsCategoryRail,
            showsTopBar: false
        ) { content() }
        .rootHeaderScrollScope(id: scopeID, state: rootHeaderScroll,
                               isActive: activeRootScrollScopeID == scopeID)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func handleActivityDeepLink(_ url: URL) {
        guard let target = ActivityLink.target(from: url) else { return }
        deepLinkTask?.cancel()
        deepLinkTask = Task {
            guard let event = try? await fetchEventUseCase.execute(slug: target.slug),
                  !Task.isCancelled else { return }
            selectedRootTab = .home
            isGlobePresented = false
            homePath = NavigationPath()
            if target.kind == .upDown, let upDown = CryptoUpDownNavigationTarget(event: event) {
                if upDown.windowEnd <= Date(),
                   let next = await cryptoHubViewModel.nextWindow(after: upDown, referenceTime: Date()) {
                    homePath.append(next)
                } else {
                    homePath.append(upDown)
                }
            } else {
                homePath.append(event)
            }
        }
    }
}

/// Keep the root's purchase action stable while the sheet binding changes.
private struct PreviewPurchasePresenter: ViewModifier {
    let submitter: TradeSubmitting
    let account: PaperAccountModel
    @State private var presentation: PreviewPurchasePresentation

    init(isPresented: Binding<Bool>, fetchEvent: FetchEventUseCase,
         submitter: TradeSubmitting, account: PaperAccountModel) {
        self.submitter = submitter
        self.account = account
        _presentation = State(initialValue: PreviewPurchasePresentation(isPresented: isPresented, fetchEvent: fetchEvent))
    }

    func body(content: Content) -> some View {
        content
            .environment(\.previewPurchase, presentation.purchaseAction)
            .modifier(PreviewPurchaseSheets(presentation: presentation, submitter: submitter, account: account))
    }
}

private struct PreviewPurchaseSheets: ViewModifier {
    @Bindable var presentation: PreviewPurchasePresentation
    let submitter: TradeSubmitting
    let account: PaperAccountModel

    func body(content: Content) -> some View {
        content
            .tradeSheet(item: $presentation.tradeContext, onDismiss: presentation.didDismiss) { context in
                TradeSheet(viewModel: TradeSheetViewModel(market: context.market, side: context.side, submitter: submitter))
                    .environment(\.paperAccount, account)
            }
            .alert("Purchase unavailable", isPresented: Binding(get: { presentation.errorMessage != nil }, set: { shown in
                if !shown { presentation.clearError() }
            })) {
                Button("OK") { presentation.clearError() }
            } message: { Text(LocalizedStringKey(presentation.errorMessage ?? "")) }
    }
}

@MainActor @Observable
private final class PreviewPurchasePresentation {
    var tradeContext: TradeSheetContext?
    var errorMessage: String?
    @ObservationIgnored private var requestGeneration = 0
    @ObservationIgnored private let isPresented: Binding<Bool>
    @ObservationIgnored private let fetchEvent: FetchEventUseCase
    @ObservationIgnored lazy var purchaseAction = PreviewPurchaseAction(market: { [weak self] market, side in
        guard let self else { return }
        self.requestGeneration += 1
        guard market.isActive, !market.isResolved else { return }
        self.present(market, side: side)
    }, mover: { [weak self] mover in
        guard let self else { return }
        self.requestGeneration += 1
        let request = self.requestGeneration
        Task { [self] in
            do {
                let event = try await self.fetchEvent.execute(slug: mover.eventSlug)
                guard request == self.requestGeneration, !Task.isCancelled else { return }
                guard let market = event.markets.first(where: { $0.id == mover.id }),
                      market.isActive, !market.isResolved else {
                    self.showError("This market is no longer available to buy.")
                    return
                }
                self.present(market, side: .yes)
            } catch {
                guard request == self.requestGeneration, !Task.isCancelled else { return }
                self.showError("Couldn't load this market. Try again.")
            }
        }
    })

    init(isPresented: Binding<Bool>, fetchEvent: FetchEventUseCase) {
        self.isPresented = isPresented
        self.fetchEvent = fetchEvent
    }

    func didDismiss() {
        if tradeContext == nil, errorMessage == nil { isPresented.wrappedValue = false }
    }

    private func present(_ market: Market, side: Side) {
        isPresented.wrappedValue = true
        tradeContext = TradeSheetContext(market: market, side: side)
    }

    private func showError(_ message: String) {
        isPresented.wrappedValue = true
        errorMessage = message
    }

    func clearError() {
        errorMessage = nil
        if tradeContext == nil { isPresented.wrappedValue = false }
    }
}
