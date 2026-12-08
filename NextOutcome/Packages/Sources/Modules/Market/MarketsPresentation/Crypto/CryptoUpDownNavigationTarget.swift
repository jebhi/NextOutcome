import Foundation
import MarketsDomain
import OrderbookPresentation

/// Navigation payload for opening the rich `BTCLiveView` screen from the Crypto hub.
/// Bundles what `BTCLiveContext` needs (asset id, event id, window end) plus the
/// underlying `Market`, which `BTCLiveContext` alone doesn't carry but the destination
/// needs in order to open a `TradeSheet` on quick-bet.
public struct CryptoUpDownNavigationTarget: Hashable {
    /// The CLOB token id for the "Up" outcome.
    public let assetID: String
    /// The Gamma event id.
    public let eventID: String
    /// When the current window closes (drives the countdown).
    public let windowEnd: Date
    /// The underlying crypto asset's ticker symbol (e.g. "BTC", "ETH"), used to query
    /// the real dollar spot-price feed — this screen opens for any Up/Down coin.
    public let symbol: String
    /// How long this event's window runs, in seconds. The hub opens the live screen for
    /// every Up/Down cadence, not just the 5-minute one, and the destination derives the
    /// window open (and therefore the price to beat, the spot-price range and the chart's
    /// title) from `windowEnd` minus this — so a wrong value shows the wrong market.
    public let windowInterval: TimeInterval
    /// The series name for the live screen's header, e.g. "BTC Up or Down 5m". Carried
    /// here because it lives on the `Event`, which the Orderbook slice can't see.
    public let title: String
    /// The market's icon (the coin logo) for that header.
    public let iconURL: URL?
    /// The underlying market, needed to open a `TradeSheet` on quick-bet.
    public let market: Market
    public let commentScope: CommentScope
    /// Gamma series identifier for rolling non-epoch slugs (e.g. 1h / daily markets).
    public let seriesID: String?
    /// Gamma recurrence series slug (e.g. `btc-up-or-down-hourly`).
    public let recurrence: String?

    /// Creates the navigation target.
    public init(
        assetID: String,
        eventID: String,
        windowEnd: Date,
        symbol: String,
        windowInterval: TimeInterval,
        title: String,
        iconURL: URL?,
        market: Market,
        commentScope: CommentScope? = nil,
        seriesID: String? = nil,
        recurrence: String? = nil
    ) {
        self.assetID = assetID
        self.eventID = eventID
        self.windowEnd = windowEnd
        self.symbol = symbol
        self.windowInterval = windowInterval
        self.title = title
        self.iconURL = iconURL
        self.market = market
        self.commentScope = commentScope ?? .event(id: eventID)
        self.seriesID = seriesID
        self.recurrence = recurrence
    }

    /// Builds the target for an Up/Down window event, or `nil` when the event has no
    /// market or no "Up" outcome — there is then nothing to chart or trade, so there is
    /// nothing to push.
    ///
    /// Lives here rather than in `CryptoUpDownCard` because the card is no longer the only
    /// way a window is opened: advancing a settled window to the next one builds a target
    /// from a freshly fetched event, and the two must agree on every field.
    /// - Parameter event: The window event, as Gamma serves it.
    public init?(event: Event) {
        guard let market = event.markets.first, market.outcomes.count == 2,
              market.outcomes.contains(where: { $0.title.lowercased() == "down" && !$0.id.isEmpty }),
              let up = market.outcomes.first(where: { $0.title.lowercased() == "up" }), !up.id.isEmpty,
              let end = market.endDate ?? event.endDate,
              let symbol = Self.coinSymbol(for: event), let interval = Self.windowInterval(for: event),
              interval.isFinite, interval > 0, end.timeIntervalSince1970.isFinite else { return nil }
        if market.cryptoMarketConfig?.twapEnabled == true,
           ![30, 60].contains(market.cryptoMarketConfig?.twapLookbackSeconds ?? 0) { return nil }
        if let start = market.eventStartTime, let duration = market.cryptoMarketConfig?.duration,
           abs(end.timeIntervalSince(start) - duration) > 0.5 { return nil }
        self.init(assetID: up.id, eventID: event.id, windowEnd: end, symbol: symbol, windowInterval: interval,
                  title: event.seriesTitle ?? event.title, iconURL: event.imageURL,
                  market: market.contextualized(eventSlug: event.slug, resolutionSource: event.resolutionSource),
                  commentScope: event.discussionScope, seriesID: event.seriesID, recurrence: event.recurrence)

    }

    /// Gamma may list Down before Up. Trade the named token, rather than assuming array order.
    func tradeSide(for side: BTCLiveViewModel.BetSide) -> Side? {
        guard let pair = market.binaryOutcomes else { return nil }
        let title = side == .up ? "up" : "down"
        guard let token = market.outcomes.first(where: { $0.title.lowercased() == title }) else { return nil }
        if pair.first.id == token.id { return .yes }
        if pair.second.id == token.id { return .no }
        return nil
    }

    /// The series this window belongs to, recovered from its own slug, so "what is live
    /// now?" can be asked about *this* coin and cadence rather than a hardcoded series.
    /// `nil` for an event whose slug isn't a grid slug (a one-off market).
    public var series: ClockGriddedSeries? {
        ClockGriddedSeries(windowSlug: market.slug, windowSeconds: Int(windowInterval))
            ?? market.eventSlug.flatMap { ClockGriddedSeries(windowSlug: $0, windowSeconds: Int(windowInterval)) }
    }

    public var canRollOver: Bool {
        series != nil || seriesID != nil || recurrence != nil
    }

    /// Ticker symbols for `polymarket.com/api/crypto/*` (the real dollar spot-price feed),
    /// matched against `event.tags`. This screen isn't BTC-only, so the symbol sent to that
    /// feed must reflect the actual event.
    private static let coinSymbols: [String: String] = [
        "bitcoin": "BTC", "ethereum": "ETH", "solana": "SOL",
        "xrp": "XRP", "dogecoin": "DOGE", "bnb": "BNB",
        "hedera": "HBAR", "hbar": "HBAR", "cardano": "ADA",
        "sui": "SUI", "avalanche": "AVAX", "chainlink": "LINK",
        "litecoin": "LTC", "zcash": "ZEC", "hyperliquid": "HYPE",
    ]

    private static let knownTickerSymbols: Set<String> = [
        "BTC", "ETH", "SOL", "XRP", "DOGE", "BNB", "HBAR", "ZEC", "HYPE", "ADA", "SUI", "AVAX", "LINK", "LTC",
    ]

    /// The coin ticker symbol for the spot-price feed, derived from the event's tags.
    /// Unknown asset metadata stays unresolved instead of requesting BTC prices.
    static func coinSymbol(for event: Event) -> String? {
        if let rawAsset = event.markets.first?.cryptoMarketConfig?.asset?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawAsset.isEmpty {
            let asset = rawAsset.uppercased()
            if asset.count <= 10, asset.allSatisfy(\.isLetter) { return asset }
        }
        for tag in event.tags {
            if let symbol = coinSymbols[tag.slug.lowercased()] { return symbol }
        }
        let prefix = event.slug.split(separator: "-").first?.uppercased()
        if let prefix, let symbol = coinSymbols[prefix.lowercased()] { return symbol }
        return prefix.flatMap { knownTickerSymbols.contains($0) ? $0 : nil }
    }

    /// How long this event's betting window runs, from the cadence its series slug encodes.
    ///
    /// The destination derives the window *open* — and with it the price to beat, the
    /// spot-price range and the chart's title — from `windowEnd` minus this, so a daily
    /// market handed the 5-minute default charts the last five minutes of a 24-hour window.
    /// Unknown cadence stays unresolved instead of assuming five minutes.
    static func windowInterval(for event: Event) -> TimeInterval? {
        if let market = event.markets.first, let start = market.eventStartTime, let end = market.endDate ?? event.endDate {
            let duration = end.timeIntervalSince(start)
            return duration > 0 && duration.isFinite ? duration : nil
        }
        return event.markets.first?.cryptoMarketConfig?.duration ?? RecurrenceCadence(seriesSlug: event.recurrence)?.windowSeconds
    }

    private var priceVariant: String? {
        switch Int(windowInterval.rounded()) {
        case 300: return "fiveminute"
        case 900: return "fifteen"
        case 3600: return market.cryptoMarketConfig == nil ? "hourly" : "onehour"
        case 14400: return "fourhour"
        case 86400: return market.cryptoMarketConfig == nil ? "daily" : "oneday"
        default: return nil
        }
    }

    /// The `BTCLiveContext` this target carries, for building the live view model.
    public var liveContext: BTCLiveContext {
        let source = market.resolutionSource?.lowercased() ?? ""
        let config = market.cryptoMarketConfig
        let twap: Int?
        if config?.twapEnabled == true { twap = config?.twapLookbackSeconds }
        else if config?.twapEnabled == false { twap = nil }
        else { twap = [30, 60].first { source.contains("-twap-\($0)s-") } }
        return BTCLiveContext(
            assetID: assetID, tradeAssetIDs: market.outcomes.map(\.id), conditionID: market.conditionId,
            eventID: eventID, windowEnd: windowEnd,
            title: title, iconURL: iconURL,
            symbol: symbol, windowInterval: windowInterval, twapLookbackSeconds: twap,
            marketID: market.id, eventSlug: market.eventSlug, priceVariant: priceVariant,
            usesBinance: twap == nil && URL(string: source)?.host.map { $0 == "binance.com" || $0.hasSuffix(".binance.com") } == true
        )
    }
}
