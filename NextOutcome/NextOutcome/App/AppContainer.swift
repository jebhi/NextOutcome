//
//  AppContainer.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation
import Networking
import MarketsData
import MarketsDomain
import MarketsPresentation
import OrderbookData
import OrderbookDomain
import OrderbookPresentation
import LiveStatsData
import LiveStatsDomain
import PortfolioData
import PortfolioDomain
import PortfolioPresentation
import TradingDomain
import TradingData
import TradingPresentation

/// The app's composition root — a single object that builds and holds the shared
/// dependencies (repositories, streams) once, then hands out ready-made view models
/// and factories to the UI.
///
/// This is the one place where concrete Data-layer types (like `GammaMarketRepository`
/// or `MarketSocket`) are chosen. Views and view models only ever see protocols and
/// use cases, so they stay easy to test and don't need to know how the network is wired.
/// Marked `@MainActor` because it vends UI-facing view models that must live on the main
/// thread.
@MainActor
final class AppContainer {
    /// Fetches markets, events, tags, holders, comments, etc. from the Gamma/Data layer.
    private let repository: MarketRepository
    /// Fetches order books and price history from the CLOB (central limit order book) layer.
    private let orderbookRepository: OrderbookRepository
    private let apiClient: APIClient
    /// Live price/quote stream used by the order book and live market screens.
    private let marketStream: MarketStreaming
    /// Fetches the user's positions, activity, and leaderboard data.
    private let portfolioRepository: PortfolioRepository
    private let publicProfileRepository: DataPublicProfileRepository
    private let perpetualMarkets: PerpetualMarketRepository
    /// Polymarket's public geoblock endpoint, used to gate the trade sheet.
    private let geoblockService: GeoblockService
    private let paperEngine: PaperTradingEngine
    private let sportsTeamDirectoryProvider: SportsTeamDirectoryProvider
    private let sportsStream: any SportsStateStreaming
    private let probabilityStream: LiveProbabilityStream
    private let liveStreamProber: WebLiveStreamProber

    /// Creates the container and eagerly builds the shared low-level dependencies.
    ///
    /// Marked `nonisolated` even though the type is `@MainActor`: the app needs to build
    /// the container during launch without first hopping onto the main actor. The work
    /// here is cheap object construction with no main-thread requirement, so it's safe.
    nonisolated init() {
        // A single shared HTTP client is reused by every repository below so they share
        // one connection pool, retry policy, and logger.
        let client = APIClient()
        self.sportsStream = SportsSocket()
        self.repository = GammaMarketRepository(client: client)
        self.orderbookRepository = ClobOrderbookRepository(client: client)
        self.apiClient = client
        // Wrapped so the live crypto screen's two consumers of the same token — the header's
        // quick-bet cents and the depth ladder below it — share one WebSocket instead of
        // opening (and decoding) two identical ones.
        self.marketStream = MarketSocket()
        self.probabilityStream = LiveProbabilityStream(repository: self.orderbookRepository, stream: self.marketStream)
        self.liveStreamProber = WebLiveStreamProber()
        self.portfolioRepository = DataPortfolioRepository(client: client)
        self.publicProfileRepository = DataPublicProfileRepository(client: client)
        self.perpetualMarkets = PerpetualMarketRepository(client: client)
        self.geoblockService = GeoblockClient(client: client)
        self.sportsTeamDirectoryProvider = SportsTeamDirectoryProvider(
            fetch: { [repository = self.repository] in try await repository.fetchTeams(league: $0) },
            catalogue: { [repository = self.repository] in try await repository.fetchSportsCatalogue() }
        )
        let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let accountURL = support.appendingPathComponent("NextOutcomeSimulatedTrading", isDirectory: true).appendingPathComponent("paper-account-v1.json")
        self.paperEngine = PaperTradingEngine(fileURL: accountURL) { [bookRepository = self.orderbookRepository, markets = self.repository, perpetual = self.perpetualMarkets] instrument, action in
            if instrument.kind == .perpetual {
                guard let id = Int(instrument.assetID), let ticker = try await perpetual.quotes().first(where: { $0.instrumentID == id }),
                      let price = ticker.markPrice, price > 0, let timestamp = ticker.timestamp else { throw PaperTradingError.quoteUnavailable }
                return PaperQuote(instrumentID: instrument.id, action: action,
                    levels: [.init(price: price, quantity: 1_000_000_000)], indicativePrice: price, timestamp: timestamp)
            }
            do {
                let book = try await bookRepository.book(assetID: instrument.assetID)
                let levels = action == .buy ? book.asks : book.bids
                if !levels.isEmpty {
                    return PaperQuote(instrumentID: instrument.id, action: action,
                        levels: levels.map { PaperPriceLevel(price: $0.price, quantity: $0.size) },
                        indicativePrice: book.displayProbability ?? levels.first?.price, timestamp: Date())
                }
            } catch { }
            // A settled CLOB token may no longer have a book. Pay out only after Gamma confirms resolution.
            if let slug = instrument.eventSlug,
               let event = try? await markets.fetchEvent(slug: slug),
               let market = event.markets.first(where: { $0.id == instrument.marketID }), market.isResolved,
               let outcome = market.outcomes.first(where: { $0.id == instrument.assetID }), outcome.price == 0 || outcome.price == 1 {
                return PaperQuote(instrumentID: instrument.id, action: action, levels: [],
                    indicativePrice: outcome.price, timestamp: Date(), settlement: true)
            }
            throw PaperTradingError.quoteUnavailable
        }
    }

    func makePaperAccountModel() -> PaperAccountModel {
        PaperAccountModel(engine: paperEngine)
    }
    func makeSportsTeamDirectoryProvider() -> SportsTeamDirectoryProvider { sportsTeamDirectoryProvider }

    func makePerpetualStream() -> any PerpetualStreaming {
        PerpetualLiveStream { [perpetualMarkets] in try await perpetualMarkets.quotes() }
    }

    func fetchPerpetualMarkets() async throws -> [PerpetualMarket] {
        try await perpetualMarkets.markets()
    }

    func fetchPerpetualCandles(_ instrumentId: Int, _ range: PerpetualChartRange) async throws -> [PerpetualCandle] {
        try await perpetualMarkets.candles(instrumentId: instrumentId, range: range)
    }

    func fetchPerpetualMarkHistory(_ instrumentId: Int, _ range: PerpetualChartRange) async throws -> [PerpetualMarkPoint] {
        try await perpetualMarkets.markHistory(instrumentId: instrumentId, range: range)
    }

    func fetchPerpetualSparkline(_ instrumentId: Int) async throws -> [PerpetualMarkPoint] {
        try await perpetualMarkets.sparkline(instrumentId: instrumentId)
    }

    /// Builds the view model for the main markets/events list screen.
    ///
    /// Each `makeXxxViewModel` method injects the use cases a screen needs, keeping the
    /// view model free of any knowledge about how data is fetched.
    /// - Returns: A view model wired to fetch events and the selected category's sub-topics.
    func makeEventListViewModel() -> EventListViewModel {
        EventListViewModel(
            fetchEvents: FetchEventsUseCase(repository: repository),
            fetchRelatedTags: FetchRelatedTagsUseCase(repository: repository),
            fetchFeaturedEvents: FetchFeaturedEventsUseCase(repository: repository)
        )
    }

    /// Builds the view model that fetches the home rail's categories from Gamma's
    /// `top-navbar` tag.
    /// - Returns: A view model wired to fetch a navigation row by slug.
    func makeHubTabsViewModel() -> HubTabsViewModel {
        HubTabsViewModel(fetchRelatedTags: FetchRelatedTagsUseCase(repository: repository))
    }

    /// Builds the view model for the Breaking movers feed (biggest 24h movers).
    /// - Returns: A view model wired to fetch the ranked movers.
    func makeBreakingViewModel() -> BreakingViewModel {
        BreakingViewModel(fetchMovers: FetchMoversUseCase(repository: repository))
    }

    /// Builds the view model for the Politics hub (2026 Midterms).
    /// - Returns: A view model wired to fetch the midterms + referendums tags.
    func makePoliticsHubViewModel() -> PoliticsHubViewModel {
        PoliticsHubViewModel(fetchAllEvents: FetchAllEventsUseCase(repository: repository))
    }

    /// Builds the use case that loads a sport's games, paged and games-only.
    /// - Returns: A use case wired to the shared repository.
    func makeFetchSportsGamesUseCase() -> FetchSportsGamesUseCase {
        FetchSportsGamesUseCase(repository: repository)
    }

    /// Builds the view model for the Sports hub (Live/Futures modes, the server-driven sport
    /// chip row, and live scores on its cards).
    /// - Returns: A view model wired to fetch events, the sport catalogue, and game results.
    func makeSportsHubViewModel() -> SportsHubViewModel {
        SportsHubViewModel(
            fetchEvents: FetchEventsUseCase(repository: repository),
            fetchSportsGames: FetchSportsGamesUseCase(repository: repository),
            fetchSportsCatalogue: FetchSportsCatalogueUseCase(repository: repository),
            fetchGameResults: FetchGameResultsUseCase(repository: repository)
        )
    }

    /// Builds the view model for the Crypto hub. Unlike other hub view models, this doesn't
    /// take a tag id at construction — the Crypto tag's id is resolved dynamically by
    /// `HubTabsViewModel` after `RootView.init()` runs, so it's supplied later via
    /// `CryptoHubViewModel.loadIfNeeded(tagID:)` instead.
    /// - Returns: A view model wired to fetch the Crypto tag's events once its id is known.
    func makeCryptoHubViewModel() -> CryptoHubViewModel {
        CryptoHubViewModel(
            fetchAllEvents: FetchAllEventsUseCase(repository: repository),
            fetchLiveWindow: FetchLiveWindowUseCase(repository: repository)
        )
    }

    /// Builds the view model for the Esports hub. Like the Crypto hub, the Esports tag's
    /// id is resolved dynamically by `HubTabsViewModel`, so it's supplied later via
    /// `EsportsHubViewModel.loadIfNeeded(tagID:)`.
    /// - Returns: A view model wired to fetch the tag's events, live scores, and trades.
    func makeEsportsHubViewModel() -> EsportsHubViewModel {
        EsportsHubViewModel(
            fetchEsportsGames: FetchEsportsGamesUseCase(repository: repository),
            fetchLeagues: FetchEsportsLeaguesUseCase(repository: repository),
            fetchGameResults: FetchGameResultsUseCase(repository: repository),
            fetchTrades: FetchActivityTradesUseCase(repository: repository),
            liveStreamProber: liveStreamProber,
            streamer: sportsStream
        )
    }

    /// A factory for the Esports match detail screen, built when a match is tapped. Wires in
    /// the same live-score socket and broadcast prober the hub uses, plus a single-event
    /// re-fetch so map markets settling mid-series show up without leaving the screen.
    func makeEsportsMatchDetailFactory() -> EsportsMatchDetailViewModelFactory {
        EsportsMatchDetailViewModelFactory { [repository, sportsStream, liveStreamProber] event, league in
            EsportsMatchDetailViewModel(
                event: event,
                fetchEvent: FetchEventUseCase(repository: repository),
                fetchGameResults: FetchGameResultsUseCase(repository: repository),
                league: league,
                liveStreamProber: liveStreamProber,
                streamer: sportsStream
            )
        }
    }

    /// Builds the view model for the Esports hub's Leaderboard tab (esports-scoped
    /// `/v1/leaderboard` rankings).
    func makeEsportsLeaderboardViewModel() -> EsportsLeaderboardViewModel {
        EsportsLeaderboardViewModel(fetchLeaderboard: FetchLeaderboardUseCase(repository: portfolioRepository))
    }

    /// The use case shared by Sports league detail screens (built lazily per league, since
    /// each screen owns its own view model).
    func makeFetchAllEventsUseCase() -> FetchAllEventsUseCase {
        FetchAllEventsUseCase(repository: repository)
    }

    func makeFetchEventUseCase() -> FetchEventUseCase {
        FetchEventUseCase(repository: repository)
    }

    func makeFetchEventRecommendationsUseCase() -> FetchEventRecommendationsUseCase {
        FetchEventRecommendationsUseCase(repository: repository)
    }

    /// A factory for the bespoke movers detail screen. It builds the detail view model when a
    /// mover row is tapped, wiring in the parent-event fetch and the social-strip factory (for
    /// Comments/Top Holders/Positions/Activity) — built synchronously in `load()` rather than
    /// read from the view's environment, so the sheet always has real content the moment it's
    /// presented.
    func makeMoversDetailFactory() -> MoversDetailViewModelFactory {
        let socialStripFactory = makeSocialStripFactory()
        return MoversDetailViewModelFactory { [repository] mover in
            let fetchEvent = FetchEventUseCase(repository: repository)
            return MoversDetailViewModel(
                mover: mover,
                fetchEvent: { try await fetchEvent.execute(slug: $0) },
                makeSocialStrip: { eventID, conditionId, markets in
                    socialStripFactory(eventID: eventID, conditionId: conditionId, markets: markets)
                }
            )
        }
    }

    /// A factory for the team/fighter profile screen, opened when a `GameCard`'s
    /// team logo is tapped. Reuses the same event sample + team directory use
    /// cases the Sports hub and World Cup hub already have.
    func makeTeamProfileFactory() -> TeamProfileViewModelFactory {
        let fetchAllEvents = makeFetchAllEventsUseCase()
        let fetchTeams = FetchTeamsUseCase(repository: repository)
        return TeamProfileViewModelFactory { target in
            TeamProfileViewModel(target: target, fetchAllEvents: fetchAllEvents, fetchTeams: fetchTeams)
        }
    }

    /// Builds the view model for the World Cup hub screen (bracket, map, results, teams).
    /// - Returns: A view model wired with every use case the hub's sub-tabs need.
    func makeWorldCupHubViewModel() -> WorldCupHubViewModel {
        WorldCupHubViewModel(
            fetchSeriesEvents: FetchSeriesEventsUseCase(repository: repository),
            fetchGameResults: FetchGameResultsUseCase(repository: repository),
            fetchEvents: FetchEventsUseCase(repository: repository),
            fetchEvent: FetchEventUseCase(repository: repository),
            fetchTeams: FetchTeamsUseCase(repository: repository),
            fetchCompleted: FetchCompletedEventsUseCase(repository: repository)
        )
    }

    /// Builds the view model backing the market search screen.
    /// - Returns: A view model that runs text searches against the market repository.
    func makeSearchViewModel() -> SearchViewModel {
        SearchViewModel(searchEvents: SearchEventsUseCase(repository: repository))
    }

    /// Builds the view model for the portfolio screen (open and closed positions).
    /// - Returns: A view model that loads the user's current and historical positions.
    func makePortfolioViewModel() -> PortfolioViewModel {
        PortfolioViewModel(
            fetchPortfolio: FetchPortfolioUseCase(repository: portfolioRepository),
            fetchClosed: FetchClosedPositionsUseCase(repository: portfolioRepository)
        )
    }

    /// Builds the view model for the leaderboard screen (top traders by profit/volume).
    /// - Returns: A view model that loads leaderboard rankings.
    func makeLeaderboardViewModel() -> LeaderboardViewModel {
        LeaderboardViewModel(fetchLeaderboard: FetchLeaderboardUseCase(repository: portfolioRepository))
    }

    func makePublicProfileRepository() -> any PublicProfileRepository {
        publicProfileRepository
    }

    /// A factory function used by screens that show market detail.
    /// It delays creating the live market view model until the screen knows the asset ID.
    func makeMarketLiveFactory() -> MarketLiveViewModelFactory {
        MarketLiveViewModelFactory { [orderbookRepository, marketStream] assetID in
            MarketLiveViewModel(
                assetID: assetID,
                observeBook: ObserveOrderBookUseCase(repository: orderbookRepository, stream: marketStream),
                fetchHistory: FetchPriceHistoryUseCase(repository: orderbookRepository)
            )
        }
    }

    /// A factory for the order book section inside market detail.
    /// The screen can build this view model later when it knows the asset ID.
    func makeOrderbookFactory() -> OrderbookViewModelFactory {
        OrderbookViewModelFactory { [orderbookRepository, marketStream] assetID in
            OrderbookViewModel(assetID: assetID, repository: orderbookRepository, stream: marketStream)
        }
    }

    /// Factory for the Market Detail top-holders section.
    func makeMarketHoldersFactory() -> MarketHoldersViewModelFactory {
        MarketHoldersViewModelFactory { [repository] conditionId in
            HoldersViewModel(conditionId: conditionId, fetchHolders: FetchHoldersUseCase(repository: repository))
        }
    }
    func makePerpetualHoldersFactory() -> PerpetualHoldersViewModelFactory {
        PerpetualHoldersViewModelFactory { [perpetualMarkets] instrumentID in
            PerpetualHoldersViewModel(instrumentID: instrumentID) { id in
                try await perpetualMarkets.largestPositions(instrumentID: id)
            }
        }
    }

    /// A factory for the event detail social strip (comments, holders, trades, etc.).
    /// It creates the social strip view model when the screen knows the event details.
    func makeSocialStripFactory() -> SocialStripViewModelFactory {
        SocialStripViewModelFactory { [repository] eventID, conditionId, markets in
            SocialStripViewModel(
                eventID: eventID,
                conditionId: conditionId,
                markets: markets,
                fetchComments: FetchCommentsUseCase(repository: repository),
                fetchHolders: FetchHoldersUseCase(repository: repository),
                fetchActivity: FetchActivityTradesUseCase(repository: repository),
                fetchCommenterPositions: FetchCommenterPositionsUseCase(repository: repository),
                fetchMarketPositions: { conditionId, filter, ascending in
                    try await repository.marketPositions(conditionId: conditionId, filter: filter, ascending: ascending)
                }
            )
        }
    }

    /// Factory injected into the environment so the home feed's BTC card can open the
    /// BTC 5-minute live screen (candles, server-clock countdown, quick-bet).
    func makeBTCLiveFactory() -> BTCLiveViewModelFactory {
        BTCLiveViewModelFactory { [orderbookRepository, marketStream, apiClient, repository] context, onQuickBet in
            let prices = PolymarketCryptoPriceRepository(client: apiClient, twapLookbackSeconds: context.twapLookbackSeconds, variant: context.priceVariant)
            let spot = PublicCryptoSpotPriceObserver(
                repository: prices,
                twapLookbackSeconds: context.twapLookbackSeconds,
                usesBinance: context.usesBinance
            )
            return BTCLiveViewModel(
                assetID: context.assetID,
                tradeAssetIDs: context.tradeAssetIDs,
                conditionID: context.conditionID,
                eventID: context.eventID,
                windowEnd: context.windowEnd,
                title: context.title,
                iconURL: context.iconURL,
                symbol: context.symbol,
                windowInterval: context.windowInterval,
                fetchHistory: FetchPriceHistoryUseCase(repository: orderbookRepository),
                fetchServerTime: FetchServerTimeUseCase(repository: orderbookRepository),
                fetchRecentTrades: FetchRecentTradesUseCase(repository: orderbookRepository),
                observeBook: ObserveOrderBookUseCase(repository: orderbookRepository, stream: marketStream),
                observeSpotPrice: spot,
                fetchPriceWindow: FetchCryptoPriceWindowUseCase(repository: prices),
                fetchCandles: FetchCryptoCandlesUseCase(repository: prices),
                fetchSettlement: {
                    guard let slug = context.eventSlug else { return nil }
                    let event = try await repository.fetchEvent(slug: slug)
                    guard event.id == context.eventID,
                          let market = event.markets.first(where: { context.marketID == $0.id || $0.outcomes.contains(where: { $0.id == context.assetID }) }),
                          market.outcomes.contains(where: { $0.id == context.assetID }),
                          let winner = market.confirmedWinningOutcome else { return nil }
                    return winner.id == context.assetID ? .up : .down
                },
                onQuickBet: onQuickBet
            )
        }
    }

    /// Compatibility adapter for callers using the old submitter API. TradeSheet fills
    /// through the shared persistent paper account; this adapter refuses view-only prices.
    func makeTradeSubmitter() -> TradeSubmitting {
        SimulatedTradeSubmitter()
    }

    /// Resolves whether the user's region may open a position, gating the trade sheet.
    ///
    /// DEBUG builds route through `launchArgumentDriven` so `-simulateGeoblock` and
    /// `-allowTradingInBlockedRegion` can drive the gate in the simulator; release builds
    /// get the plain service with no escape hatches compiled in.
    func makeTradingAccessViewModel() -> TradingAccessViewModel {
        #if DEBUG
        return .launchArgumentDriven(service: geoblockService)
        #else
        return TradingAccessViewModel(service: geoblockService)
        #endif
    }

    /// Live sports-stats streamer injected into the environment so the Live sub-tab can
    /// subscribe without importing the Data layer.
    func makeSportsStreamer() -> any SportsStateStreaming {
        sportsStream
    }

    /// Provider injected into the environment so feature screens can build price-history
    /// charts without importing the Data layer.
    func makeProbabilityStream() -> any ProbabilityStreaming {
        probabilityStream
    }

    func makeMarketExecutions() -> ObserveMarketExecutions {
        ObserveMarketExecutions(stream: marketStream)
    }

    func makeRecentMarketTrades() -> FetchRecentTradesUseCase {
        FetchRecentTradesUseCase(repository: orderbookRepository)
    }

    func makePriceHistoryProvider() -> PriceHistoryProvider {
        let useCase = FetchPriceHistoryUseCase(repository: orderbookRepository)
        return PriceHistoryProvider(progressive: { assetID, interval, onPartial in
            try await useCase.execute(assetID: assetID, interval: interval, onPartial: onPartial)
        })
    }

    func makeLiveActivityCoordinator() -> LiveActivityCoordinator {
        LiveActivityCoordinator(
            fetchEvent: FetchEventUseCase(repository: repository),
            fetchLiveWindow: FetchLiveWindowUseCase(repository: repository),
            fetchGameResults: FetchGameResultsUseCase(repository: repository),
            sportsStreamer: sportsStream,
            probabilityStream: makeProbabilityStream(),
            sportsTeamDirectory: sportsTeamDirectoryProvider,
            btcLiveFactory: makeBTCLiveFactory()
        )
    }
}
