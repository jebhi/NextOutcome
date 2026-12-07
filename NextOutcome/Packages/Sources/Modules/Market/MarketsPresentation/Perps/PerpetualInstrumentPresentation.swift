import Foundation
import Observation
import MarketsDomain

/// Stable per-instrument observation boundary. Timestamp-only/unchanged quotes do
/// not invalidate the page or reformat every card, and repricing always uses REST's
/// genuine day-open baseline rather than chaining rounded display values.
@Observable
final class PerpetualInstrumentPresentation: Identifiable {
    struct Identity: Equatable {
        let symbol: String
        let ticker: String
        let name: String
        let category: String
        let logoLightURL: URL?
        let logoDarkURL: URL?
        let maxLeverage: Int?
        let priceDecimals: Int?
        let listedAt: Date?
        let featuredRank: Int?

        init(_ market: PerpetualMarket) {
            symbol = market.symbol
            ticker = PerpetualAssetIdentity.ticker(market.symbol)
            name = PerpetualAssetIdentity.name(market.symbol)
            category = market.category
            logoLightURL = market.logoLightURL; logoDarkURL = market.logoDarkURL
            maxLeverage = market.maxLeverage; priceDecimals = market.priceDecimals
            listedAt = market.listedAt; featuredRank = market.featuredRank
        }
    }

    struct Values: Equatable {
        let price: String
        let percent: String
        let change: String
        /// Direction is separate from text, so a rounded zero never changes polarity.
        let direction: Int

        init(_ market: PerpetualMarket) {
            price = Self.price(market.markPrice, decimals: market.priceDecimals)
            percent = Self.percent(market.change24h)
            direction = market.change24h.map { $0 > 0 ? 1 : $0 < 0 ? -1 : 0 } ?? 0
            if let rate = market.change24h, let mark = market.markPrice, rate > -1 {
                let delta = mark - mark / (1 + rate)
                let sign = delta > 0 ? "+" : delta < 0 ? "−" : ""
                let magnitude = abs(rate).formatted(.percent.precision(.fractionLength(2)))
                change = "\(sign)\(Self.price(abs(delta), decimals: market.priceDecimals)) (\(magnitude))"
            } else { change = percent }
        }

        private static func price(_ amount: Decimal?, decimals: Int?) -> String {
            guard let amount else { return "—" }
            let format = Decimal.FormatStyle.Currency(code: "USD")
            if let decimals { return amount.formatted(format.precision(.fractionLength(min(10, max(0, decimals))))) }
            return amount.formatted(format.precision(.fractionLength(2...6)))
        }
        private static func percent(_ rate: Decimal?) -> String {
            guard let rate else { return "—" }
            let value = rate.formatted(.percent.precision(.fractionLength(2)))
            return rate > 0 ? "+" + value : value
        }
    }

    let id: Int
    private(set) var identity: Identity
    private(set) var values: Values
    private(set) var preview = PerpetualPreviewSeries()
    @ObservationIgnored private(set) var market: PerpetualMarket
    @ObservationIgnored private var baseline: PerpetualMarket
    @ObservationIgnored private var quote: PerpetualQuote?
    @ObservationIgnored var previewEpoch: Int?

    init(_ market: PerpetualMarket) {
        id = market.id; baseline = market; self.market = market
        identity = Identity(market); values = Values(market)
        preview.setEndpoint(price: market.markPrice, timestamp: market.updatedAt)
    }

    @discardableResult
    func updateBaseline(_ source: PerpetualMarket) -> Bool {
        guard source.id == id else { return false }
        if let old = baseline.updatedAt, let next = source.updatedAt, next < old { return false }
        // A partial recovery response must not erase the known REST day-open.
        let previousDayOpen = baseline.markPrice.flatMap { mark in
            baseline.change24h.flatMap { rate in rate > -1 ? mark / (1 + rate) : nil }
        }
        let recoveredChange = previousDayOpen.flatMap { open in
            source.markPrice.flatMap { open > 0 ? ($0 - open) / open : nil }
        }
        baseline = PerpetualMarket(id: source.id, symbol: source.symbol, category: source.category,
            markPrice: source.markPrice ?? baseline.markPrice, indexPrice: source.indexPrice ?? baseline.indexPrice,
            change24h: source.change24h ?? recoveredChange ?? baseline.change24h, volume24h: source.volume24h ?? baseline.volume24h,
            fundingRate: source.fundingRate ?? baseline.fundingRate, fundingInterval: source.fundingInterval,
            openInterest: source.openInterest ?? baseline.openInterest, updatedAt: source.updatedAt ?? baseline.updatedAt,
            logoLightURL: source.logoLightURL, logoDarkURL: source.logoDarkURL, maxLeverage: source.maxLeverage,
            priceDecimals: source.priceDecimals, listedAt: source.listedAt, featuredRank: source.featuredRank)
        if let baselineTime = baseline.updatedAt, let quoteTime = quote?.timestamp, quoteTime < baselineTime { quote = nil }
        let nextIdentity = Identity(baseline)
        if nextIdentity != identity { identity = nextIdentity }
        let changed = reprice()
        if let price = source.markPrice, let date = source.updatedAt {
            updatePreviewEndpoint(price: price, timestamp: date)
        }
        return changed
    }

    @discardableResult
    func apply(_ incoming: PerpetualQuote) -> Bool {
        guard incoming.instrumentID == id else { return false }
        let previousTime = [quote?.timestamp, baseline.updatedAt].compactMap { $0 }.max()
        if let previousTime, let time = incoming.timestamp, time < previousTime { return false }
        quote = PerpetualQuote(instrumentID: id, markPrice: incoming.markPrice ?? quote?.markPrice,
            indexPrice: incoming.indexPrice ?? quote?.indexPrice, fundingRate: incoming.fundingRate ?? quote?.fundingRate,
            openInterest: incoming.openInterest ?? quote?.openInterest, timestamp: incoming.timestamp ?? quote?.timestamp)
        let changed = reprice()
        // Only a mark with its own server timestamp is a chart observation. Funding
        // updates cannot manufacture a newer mark at their timestamp.
        if let price = incoming.markPrice, let timestamp = incoming.timestamp {
            updatePreviewEndpoint(price: price, timestamp: timestamp)
        }
        return changed
    }

    func cachePreview(_ history: [PerpetualMarkPoint], epoch: Int) {
        var next = preview
        next.setHistory(history)
        if next != preview { preview = next }
        previewEpoch = epoch
    }

    private func updatePreviewEndpoint(price: Decimal, timestamp: Date) {
        let numeric = NSDecimalNumber(decimal: price).doubleValue
        // Event-driven preview: no time-only advancement when the actual mark is unchanged.
        guard preview.endpoint?.price != numeric
            || (preview.endpoint?.date ?? .distantPast) < (preview.history.last?.date ?? .distantPast) else { return }
        var next = preview
        next.setEndpoint(price: price, timestamp: timestamp)
        if next != preview { preview = next }
    }

    private func reprice() -> Bool {
        let previous = market
        market = baseline.repriced(quote)
        // Formatter work is skipped for raw values that do not affect these fields.
        if previous.markPrice != market.markPrice || previous.change24h != market.change24h
            || previous.priceDecimals != market.priceDecimals {
            let next = Values(market)
            if values != next { values = next }
        }
        return previous.markPrice != market.markPrice || previous.change24h != market.change24h
            || previous.volume24h != market.volume24h
    }
}

/// Page-level state observes catalogue identity and order only. Prices/previews are
/// observed by the individual tile; the decor receives candidates without a SwiftUI
/// page-level quote dictionary or per-tick catalogue body calculation.
@Observable
final class PerpetualBrowsePresentation {
    private(set) var instruments: [PerpetualInstrumentPresentation] = []
    private(set) var orders = PerpetualBrowsePolicy.Orders()
    @ObservationIgnored private var byID: [Int: PerpetualInstrumentPresentation] = [:]
    @ObservationIgnored private var latestQuotes: [Int: PerpetualQuote] = [:]
    @ObservationIgnored private var latestReceivedTimes: [Int: Date] = [:]
    @ObservationIgnored private var isScrolling = false
    @ObservationIgnored private var pendingOrders: PerpetualBrowsePolicy.Orders?
    @ObservationIgnored var candidatesChanged: (([PerpsCharacterFieldModel.QuoteCandidate]) -> Void)?

    func instrument(_ id: Int) -> PerpetualInstrumentPresentation? { byID[id] }
    var currentMarkets: [PerpetualMarket] { byID.values.map(\.market).sorted { $0.id < $1.id } }

    func replaceCatalogue(_ sources: [PerpetualMarket], now: Date = .now) {
        let ids = Set(sources.map(\.id))
        byID = byID.filter { ids.contains($0.key) }
        for source in sources {
            let item = byID[source.id] ?? PerpetualInstrumentPresentation(source)
            item.updateBaseline(source)
            if let quote = latestQuotes[source.id] { item.apply(quote) }
            byID[source.id] = item
        }
        let next = byID.values.sorted { $0.id < $1.id }
        if instruments.map(\.id) != next.map(\.id) { instruments = next }
        updateOrders(now: now)
        updateCandidates()
    }

    func apply(_ quotes: [PerpetualQuote], now: Date = .now) {
        var changesOrder = false
        for incoming in quotes {
            if let old = latestReceivedTimes[incoming.instrumentID], let time = incoming.timestamp, time < old { continue }
            if let time = incoming.timestamp { latestReceivedTimes[incoming.instrumentID] = time }
            let previous = latestQuotes[incoming.instrumentID]
            let merged = PerpetualQuote(instrumentID: incoming.instrumentID,
                markPrice: incoming.markPrice ?? previous?.markPrice, indexPrice: incoming.indexPrice ?? previous?.indexPrice,
                fundingRate: incoming.fundingRate ?? previous?.fundingRate, openInterest: incoming.openInterest ?? previous?.openInterest,
                timestamp: incoming.markPrice != nil ? incoming.timestamp : previous?.timestamp)
            latestQuotes[incoming.instrumentID] = merged
            // Feed the raw partial observation, not a fabricated timestamp/mark pair.
            changesOrder = (byID[incoming.instrumentID]?.apply(incoming) ?? false) || changesOrder
        }
        if changesOrder { updateOrders(now: now); updateCandidates() }
    }

    func setScrolling(_ scrolling: Bool) {
        guard scrolling != isScrolling else { return }
        isScrolling = scrolling
        if !scrolling, let pendingOrders {
            if orders != pendingOrders { orders = pendingOrders }
            self.pendingOrders = nil
        }
    }

    private func updateOrders(now: Date) {
        let next = PerpetualBrowsePolicy.orders(currentMarkets, now: now)
        if isScrolling { pendingOrders = next }
        else if next != orders { orders = next }
    }

    private func updateCandidates() {
        candidatesChanged?(currentMarkets.compactMap { market in
            .init(instrumentID: market.id, ticker: PerpetualAssetIdentity.ticker(market.symbol),
                  markPrice: market.markPrice.map { NSDecimalNumber(decimal: $0).doubleValue },
                  changeRate: market.change24h.map { NSDecimalNumber(decimal: $0).doubleValue })
        })
    }
}
