//
//  BTCLiveViewModel.swift
//  NextOutcome
//
//  Created by Sok Pich on 03/07/2026.
//

import Foundation
import Observation
import OrderbookDomain
import SharedDomain
import DesignSystem

/// One block of the header's split countdown — a two-digit value and the unit under it,
/// e.g. `01` / `MIN`. The web renders the clock as two of these rather than one `1:33`
/// string, and the split is what lets each block roll its own digits.
public struct CountdownUnit: Equatable, Sendable {
    /// The zero-padded two-digit value, e.g. `"01"`.
    public let value: String
    /// The unit label under it: `"HRS"`, `"MIN"` or `"SECS"`.
    public let label: String

    /// Creates a countdown block.
    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

/// Drives the BTC 5-minute live screen: OHLC/line chart, price-to-beat, a server-clock
/// countdown, live quick-bet cents, and a recent-trades ticker.
///
/// Time handling: the authoritative server time is fetched **once** (`serverTime()`),
/// then the countdown ticks forward using a monotonic `ContinuousClock` offset — never
/// the device wall clock (which can drift) and never a refetch of `/time` per tick.
@MainActor
@Observable
public final class BTCLiveViewModel {
    /// Which chart representation to show. `.price`/`.candles` are real dollar spot
    /// prices; `.chance` is the CLOB contract-probability series (0…1).
    public enum ChartMode: Hashable, Sendable { case price, chance, candles }
    /// Which side a quick-bet tap represents.
    public enum BetSide: Sendable, Equatable { case up, down }

    /// The contract-probability series (0…1) backing the "Chance" chart mode, kept live
    /// by appending the order book's display probability as new snapshots arrive (see `streamBook`).
    public private(set) var state: LoadState<[PriceHistoryPoint]> = .idle
    /// The real dollar BTC spot-price series backing the "Price" and "Candles" chart
    /// modes, seeded from REST history then kept live by folding in RTDS socket ticks
    /// (see `streamSpotPrice`).
    public private(set) var spotState: LoadState<[CryptoSpotPricePoint]> = .idle
    /// Latest quote from this market's oracle, including quotes before its window opens.
    public private(set) var spotQuote: CryptoSpotPricePoint?
    /// Historical inspection affects the header only. Trading uses the live quote.
    public var inspectedSpotPrice: Decimal?
    /// The window's dollar open/close snapshot — the source of `priceToBeat`.
    public private(set) var priceWindow: CryptoPriceWindow?
    public private(set) var confirmedSettlement: Settlement?
    public private(set) var clockFailure: String?
    /// The chart mode the user has selected.
    public private(set) var chartHistoryRange: PriceHistoryInterval = .oneHour
    public func selectHistoryRange(_ range: PriceHistoryInterval) {
        guard chartHistoryRange != range else { return }
        chartHistoryRange = range
        candlesTask?.cancel()
        candleSeries = []
        refreshCandleDomain()
        candlesTask = Task { [weak self] in await self?.loadCandles() }
    }
    /// A frozen history request does not mutate the live candle feed.
    public func chartHistoryCandles(range: PriceHistoryInterval) async throws -> [Candle] {
        let interval: CandleInterval = range == .oneDay ? .fifteenMinute : .fiveMinute
        let pages = range == .oneDay ? 4 : 2
        var values: [Candle] = []
        var before: Date?
        for _ in 0..<pages {
            let page = try await fetchCandles.execute(symbol: symbol, interval: interval, before: before)
            try Task.checkCancellation()
            values = page + values
            guard page.count >= FetchCryptoCandlesUseCase.pageSize, let oldest = page.first else { break }
            before = oldest.start
        }
        return values
    }
    public func chartHistoryProbabilities(range: PriceHistoryInterval) async throws -> [PriceHistoryPoint] {
        try await fetchHistory.execute(assetID: assetID, interval: range)
    }
    public var chartMode: ChartMode = .price
    /// Whether older candle pages may still exist server-side — `false` once a page
    /// comes back short, which is the feed's "end of history" signal.
    public private(set) var hasMoreCandles = false
    /// Whether a `loadMoreCandles()` page fetch is currently in flight (drives the
    /// chart's left-edge loading affordance and debounces scroll-triggered loads).
    public private(set) var isLoadingMoreCandles = false
    /// The formatted countdown string (e.g. "3:47") shown in the header.
    public private(set) var countdown: String = "--:--"
    /// Seconds left until the window closes, per the server-anchored clock.
    public private(set) var remainingSeconds: Int = 0
    public private(set) var countdownPillText = "--:--"
    public private(set) var countdownProgress: Double = 0
    public private(set) var countdownPredictedProgress: Double = 0
    public private(set) var countdownPhase: BTCLiveCountdownPhase?
    public private(set) var showsCountdownRing = false
    public private(set) var hasReportedCountdownEnd = false
    @ObservationIgnored public var onCountdownEnded: (@MainActor () -> Void)?
    /// Published by the monotonic countdown driver, including when price ticks stop.
    public private(set) var estimatedServerTime: Date?
    /// The recent trades for this round's outcome tokens, refreshed by one REST poll.
    public private(set) var recentTrades: [RecentTrade] = []
    /// The latest order book, used for the live Up/Down cents.
    public private(set) var book: OrderBook?
    /// The side the amount tiles quote and bet on. Opens on Up, like the web: the tiles
    /// always show a payout, so there is no unselected state to design around.
    public private(set) var selectedSide: BetSide = .up

    /// The market's own name, e.g. "BTC Up or Down 5m" — the header's headline. Passed in
    /// rather than derived: the series title belongs to the Markets slice's `Event`, which
    /// this screen deliberately doesn't import.
    public let title: String
    /// The market's icon (the coin logo), shown beside `title`.
    public let iconURL: URL?

    /// The betting window's length, used to derive its open (`windowEnd - windowInterval`)
    /// and therefore the price to beat, the spot-price range, the candle width and the
    /// chart's title. Supplied by the caller: this screen opens for every Up/Down cadence,
    /// so assuming 5 minutes charted a BTC 5m window under an ETH daily market's header.
    public let windowInterval: TimeInterval
    public var windowStart: Date { windowEnd.addingTimeInterval(-windowInterval) }

    /// The chart card's title: the asset and its cadence, e.g. "BTC 5m" or "ETH Daily".
    public var chartTitle: String { "\(symbol) \(Self.cadenceLabel(windowInterval))" }

    /// The cadence half of `chartTitle`, for the window lengths Polymarket actually runs.
    /// Anything else falls back to a rounded minute/hour count rather than a wrong label.
    static func cadenceLabel(_ interval: TimeInterval) -> String {
        switch interval {
        case 300: return "5m"
        case 900: return "15m"
        case 3_600: return "1h"
        case 14_400: return "4h"
        case 86_400: return "Daily"
        case 604_800: return "Weekly"
        case ..<3_600: return "\(Int((interval / 60).rounded()))m"
        default: return "\(Int((interval / 3_600).rounded()))h"
        }
    }

    /// The "Up" outcome token being charted/traded.
    public let assetID: String
    /// All actual outcome tokens for the market, including both Up and Down.
    public let tradeAssetIDs: [String]
    /// The single condition used to scope recent-trade snapshots when available.
    public let conditionID: String?
    /// The event id used to scope the compatibility snapshot when conditionID is absent.
    public let eventID: String
    /// When the current 5-minute window closes.
    public let windowEnd: Date
    /// The underlying crypto asset's ticker symbol (e.g. "BTC", "ETH"), used to query
    /// the real dollar spot-price feed — this screen opens for any Up/Down coin, not
    /// just Bitcoin.
    let symbol: String
    /// Use case that loads the price series.
    private let fetchHistory: FetchPriceHistoryUseCase
    /// Use case that fetches authoritative server time (fetched once).
    private let fetchServerTime: FetchServerTimeUseCase
    /// Use case that polls recent trades.
    private let fetchRecentTrades: FetchRecentTradesUseCase
    /// How often the socket-fed feeds may republish into `@Observable` state.
    /// See `LiveFeedRate.display`.
    private let updateInterval: Duration
    /// Use case that streams the live book.
    private let observeBook: ObserveOrderBookUseCase
    /// Use case that streams the live dollar spot-price series: seeds via REST, then folds
    /// live RTDS socket ticks. Replaces the former 5-second spot-price poll so "Current
    /// Price" ticks in real time, matching web.
    private let observeSpotPrice: any CryptoSpotPriceObserving
    public let usesUSReferencePrice: Bool
    /// Use case that polls the window's dollar open/close snapshot.
    private let fetchPriceWindow: FetchCryptoPriceWindowUseCase
    /// Use case that pages the real OHLC candle history (the chainlink-candles feed).
    private let fetchCandles: FetchCryptoCandlesUseCase
    /// Callback invoked when the user taps an amount tile: the selected side plus the
    /// whole-dollar stake, which the host carries into its trade flow.
    private let onQuickBet: @MainActor (BetSide, Int) -> Void
    private let fetchSettlement: @Sendable () async throws -> Settlement?

    /// Drives the once-per-second countdown refresh.
    private var tickTask: Task<Void, Never>?
    var isCountdownTimerRunning: Bool { tickTask != nil }
    /// Consumes the live book stream.
    private var bookTask: Task<Void, Never>?
    /// Polls recent trades on a timer.
    private var tradesTask: Task<Void, Never>?
    /// Runs the initial history + server-time load.
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0
    /// Consumes the live dollar spot-price stream.
    private var spotTask: Task<Void, Never>?
    private var spotGeneration = 0
    private var spotStartedAt: ContinuousClock.Instant?
    /// Polls the window's dollar open/close snapshot on a timer (it isn't on the live tick
    /// feed, so it stays a low-frequency poll).
    private var windowTask: Task<Void, Never>?
    /// Loads the initial candle-history page.
    private var candlesTask: Task<Void, Never>?
    /// The real candle history from the chainlink-candles feed, oldest first, with the
    /// forming (newest) candle kept live by folding in RTDS ticks. Empty until the seed
    /// page arrives (or forever, if the feed fails — `candles` then falls back to
    /// bucketing the window-scoped spot series).
    private var candleSeries: [Candle] = []
    /// Set once `stop()` runs; guards against a late-completing `load()` resurrecting
    /// the countdown ticker (or spawning other work) after teardown.
    private(set) var isStopped = false

    /// A monotonic clock that never jumps (unlike wall-clock `Date`), used to advance the
    /// countdown from the server anchor.
    private let monoClock = ContinuousClock()
    /// The server time captured at load, the anchor the countdown counts from.
    private var serverAnchor: Date?
    /// The monotonic instant captured at the same moment as `serverAnchor`.
    private var monoAnchor: ContinuousClock.Instant?

    /// Creates the view model. Usually built via `BTCLiveViewModelFactory`, not directly.
    /// - Parameters:
    ///   - assetID: The "Up" outcome token.
    ///   - eventID: The event id for the trades ticker.
    ///   - windowEnd: When the window closes.
    ///   - title: The market's name for the header, e.g. "BTC Up or Down 5m".
    ///   - iconURL: The market's icon (coin logo) for the header.
    ///   - symbol: The underlying crypto asset's ticker symbol (e.g. "BTC", "ETH").
    ///   - windowInterval: How long the window runs, in seconds (defaults to the 5m series).
    ///   - fetchHistory: Loads the price series.
    ///   - fetchServerTime: Fetches authoritative server time (once).
    ///   - fetchRecentTrades: Polls recent trades.
    ///   - observeBook: Streams the live book.
    ///   - observeSpotPrice: Streams the live dollar spot-price series (seed + socket).
    ///   - fetchPriceWindow: Polls the window's dollar open/close snapshot.
    ///   - fetchCandles: Pages the real OHLC candle history.
    ///   - updateInterval: How often the live feeds may republish into SwiftUI. Pass
    ///     `.zero` to disable throttling — tests drive the feeds through cooperative
    ///     scheduling and can't wait out a wall-clock cooldown.
    ///   - onQuickBet: Called with the selected side and stake when an amount tile is tapped.
    public init(
        assetID: String,
        tradeAssetIDs: [String] = [],
        conditionID: String? = nil,
        eventID: String,
        windowEnd: Date,
        title: String,
        iconURL: URL?,
        symbol: String,
        windowInterval: TimeInterval = 300,
        fetchHistory: FetchPriceHistoryUseCase,
        fetchServerTime: FetchServerTimeUseCase,
        fetchRecentTrades: FetchRecentTradesUseCase,
        observeBook: ObserveOrderBookUseCase,
        observeSpotPrice: any CryptoSpotPriceObserving,
        usesUSReferencePrice: Bool = false,
        fetchPriceWindow: FetchCryptoPriceWindowUseCase,
        fetchCandles: FetchCryptoCandlesUseCase,
        updateInterval: Duration = LiveFeedRate.display,
        fetchSettlement: @escaping @Sendable () async throws -> Settlement? = { nil },
        onQuickBet: @escaping @MainActor (BetSide, Int) -> Void
    ) {
        self.assetID = assetID
        var seenAssetIDs = Set<String>()
        self.tradeAssetIDs = ([assetID] + tradeAssetIDs).compactMap { value in
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, seenAssetIDs.insert(value).inserted else { return nil }
            return value
        }
        let trimmedConditionID = conditionID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.conditionID = trimmedConditionID?.isEmpty == false ? trimmedConditionID : nil
        self.eventID = eventID
        self.windowEnd = windowEnd
        self.title = title
        self.iconURL = iconURL
        self.symbol = symbol
        self.windowInterval = windowInterval
        self.fetchHistory = fetchHistory
        self.fetchServerTime = fetchServerTime
        self.fetchRecentTrades = fetchRecentTrades
        self.observeBook = observeBook
        self.observeSpotPrice = observeSpotPrice
        self.usesUSReferencePrice = usesUSReferencePrice
        self.fetchPriceWindow = fetchPriceWindow
        self.fetchCandles = fetchCandles
        self.updateInterval = updateInterval
        self.onQuickBet = onQuickBet
        self.fetchSettlement = fetchSettlement
    }

    // MARK: Derived

    /// Dollar OHLC candles for the "Candles" chart mode, oldest first.
    ///
    /// **One candle per `candleInterval`**, matching the web: the primary
    /// source is the chainlink-candles feed, which serves real multi-hour history and
    /// pages arbitrarily far back (`loadMoreCandles`). The newest candle is the window
    /// currently forming; live RTDS ticks fold into it in place (close tracks the tick,
    /// high/low stretch, colour flips as close crosses open) — see `streamSpotPrice`.
    ///
    /// Until the feed's seed page arrives — or if it fails outright — this falls back to
    /// bucketing the window-scoped spot series, which can never reach further back than the
    /// window itself (that feed returns nothing outside it, so asking for two hours of a
    /// 5-minute market still yields ~300s of samples).
    ///
    /// The fallback buckets at `candleInterval`, the same width the feed serves, so the two
    /// sources can't disagree about where a candle starts when the seed page lands.
    ///
    /// Stored rather than computed: the chart body reads this on every render, and the
    /// fallback path sorts and buckets the whole spot series — an O(n log n) pass that ran
    /// per frame, per tick, and again inside `refreshCandleDomain`. `refreshCandles()`
    /// recomputes it exactly when its inputs change.
    public private(set) var candles: [Candle] = []

    /// Re-derives `candles` from whichever source is currently authoritative.
    ///
    /// Assigns only on change: `@Observable` republishes on every setter call, so an
    /// unguarded write re-rendered the chart even for a tick that moved nothing.
    private func refreshCandles() {
        let series = derivedCandles()
        if candles != series { candles = series }
    }

    /// The candle series for the current state, feed-backed if the seed page has landed.
    private func derivedCandles() -> [Candle] {
        if !candleSeries.isEmpty { return candleSeries }
        guard !usesUSReferencePrice, case let .loaded(points) = spotState, !points.isEmpty else { return [] }
        return Self.bucket(points.sorted { $0.date < $1.date }, interval: candleInterval.seconds)
    }

    /// The stabilised dollar y-range for the candle chart, or `nil` before any candles
    /// have loaded (the view then falls back to fitting the data directly).
    ///
    /// Lives here rather than in the view because it is *stateful*: the band only moves
    /// when the price actually leaves it, and that hysteresis — the thing that stops the
    /// chart rescaling on every RTDS tick — is the part worth unit-testing. See
    /// `CandleChartScale`.
    public private(set) var candleDomain: ClosedRange<Double>?

    /// The hysteresis state behind `candleDomain`.
    private var candleScale = CandleChartScale()

    /// How many candles fit in the visible chart frame at once. Sized to match the web's default zoom.
    public static let visibleCandleCount = 24

    /// The slice of history the chart is currently showing, as the view's scroll position
    /// and pinch zoom last reported it. `nil` until the chart appears, and while it is
    /// `nil` the domain fits the newest `visibleCandleCount` candles.
    private var visibleCandleRange: ClosedRange<Date>?

    /// Whether the visible slice still includes the forming candle at the right-hand edge.
    /// Only then do the live price and the window's open belong in the y-range: scrolled
    /// hours back, folding today's price into a historical band flattens those candles.
    private var isViewingLiveEdge = true

    /// Tells the model which slice of history the chart is showing, so the y-range can
    /// re-fit when the user scrolls back into hours that traded at a different level.
    ///
    /// Called from the chart's scroll and zoom handlers rather than computed in its body:
    /// fitting the range means filtering the whole archive, and doing that inline ran it on
    /// every frame *and* let every tick nudge the domain, which resizes the axis gutter,
    /// which resizes the plot, which slides every candle sideways.
    /// - Parameters:
    ///   - range: The time span currently on screen.
    ///   - includesLiveEdge: Whether the newest, still-forming candle is in view.
    public func updateVisibleCandleRange(_ range: ClosedRange<Date>, includesLiveEdge: Bool) {
        guard visibleCandleRange != range || isViewingLiveEdge != includesLiveEdge else { return }
        visibleCandleRange = range
        isViewingLiveEdge = includesLiveEdge
        refreshCandleDomain()
    }

    /// Re-derives `candleDomain` from the visible candle slice, current price, and price to beat.
    ///
    /// Using the visible window rather than the entire multi-hour archive keeps the
    /// dynamic Y-range compact, allowing individual candles to render with prominent vertical
    /// height and clear wicks/bodies instead of flattening into tiny slivers.
    ///
    /// Publishes only when the band actually moved, so a tick that lands inside the
    /// existing band costs the chart nothing at all.
    ///
    /// Refreshes `candles` on the way through: the two share every input, and the domain is
    /// derived from the series, so re-deriving them together keeps them from disagreeing.
    private func refreshCandleDomain() {
        refreshCandles()
        let series = candles
        guard !series.isEmpty else { return }
        let visible = visibleCandleRange.map { range in
            series.filter { range.contains($0.start) }
        } ?? []
        let recent = visible.isEmpty ? Array(series.suffix(Self.visibleCandleCount)) : visible
        var lo = recent.map { Self.double($0.low) }.min() ?? 0
        var hi = recent.map { Self.double($0.high) }.max() ?? 1

        // Fold in the live spot price so ticks at extremes dynamically adapt the scale —
        // but only while the live edge is on screen (see `isViewingLiveEdge`).
        if isViewingLiveEdge, !usesUSReferencePrice, let current = currentPrice {
            let value = Self.double(current)
            lo = Swift.min(lo, value)
            hi = Swift.max(hi, value)
        }

        // Fold in the confirmed dollar open so the target stays visible at the live edge.
        if isViewingLiveEdge, let open = priceToBeat {
            let value = Self.double(open)
            lo = Swift.min(lo, value)
            hi = Swift.max(hi, value)
        }
        if candleScale.absorb(low: lo, high: hi) { candleDomain = candleScale.domain }
    }

    /// Converts a dollar `Decimal` to a `Double` for the chart's y-axis.
    nonisolated static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    /// The candle width to request, derived from this market's window length.
    private var candleInterval: CandleInterval {
        chartHistoryRange == .oneDay ? .fifteenMinute : .fiveMinute
    }

    /// How wide one candle in `candles` is, in seconds — what the chart's x-axis must be
    /// scaled by.
    ///
    /// Emphatically **not** `windowInterval`: the two are only equal for the 5-minute
    /// series. A daily market's candles are 15 minutes wide, not 24 hours, so a chart that
    /// sized its visible domain by the betting window laid 22 hours of history out across
    /// 24 *days* and crushed every candle into the left edge of the plot.
    public var candleWidth: TimeInterval { candleInterval.seconds }

    /// Groups a price series into fixed-width buckets, one candle each.
    ///
    /// Buckets are anchored to absolute time (`floor(t / interval)`), not to the first
    /// sample, so a candle keeps its boundaries as the series grows — otherwise every new
    /// point would shift every bar.
    /// - Parameters:
    ///   - points: The price series, ascending by date.
    ///   - interval: The bucket width in seconds.
    /// - Returns: One candle per non-empty bucket, ascending.
    nonisolated static func bucket(_ points: [CryptoSpotPricePoint], interval: TimeInterval) -> [Candle] {
        guard interval > 0 else { return [] }
        var candles: [Candle] = []
        var bucketStart: Date?
        var open: Decimal = 0, high: Decimal = 0, low: Decimal = 0, close: Decimal = 0

        for point in points {
            let slot = (point.date.timeIntervalSince1970 / interval).rounded(.down) * interval
            let start = Date(timeIntervalSince1970: slot)
            if start != bucketStart {
                if let bucketStart {
                    candles.append(Candle(open: open, high: high, low: low, close: close, start: bucketStart))
                }
                bucketStart = start
                open = point.price
                high = point.price
                low = point.price
            } else {
                high = Swift.max(high, point.price)
                low = Swift.min(low, point.price)
            }
            close = point.price
        }
        if let bucketStart {
            candles.append(Candle(open: open, high: high, low: low, close: close, start: bucketStart))
        }
        return candles
    }

    /// The market's confirmed dollar opening price.
    public var priceToBeat: Decimal? {
        guard let open = priceWindow?.openPrice, open > 0 else { return nil }
        return open
    }

    /// The latest real dollar BTC price, for the "Current Price" header row.
    public var currentPrice: Decimal? {
        if !usesUSReferencePrice, hasWindowClosed, let close = priceWindow?.closePrice, close > 0 { return close }
        if !hasWindowClosed, let spotQuote { return spotQuote.price }
        guard case let .loaded(points) = spotState else { return nil }
        return points.last?.price
    }

    public var isSpotPriceStale: Bool {
        guard !hasWindowClosed, let now = estimatedServerTime, let last = spotQuote else { return false }
        return now.timeIntervalSince(last.date) > 15
    }

    public var needsSpotPriceRetry: Bool {
        guard !isStopped, !hasWindowClosed else { return false }
        if isSpotPriceStale { return true }
        guard estimatedServerTime != nil, spotQuote == nil, let spotStartedAt else { return false }
        return spotStartedAt.duration(to: monoClock.now) >= .seconds(15)
    }

    public var displayedSpotPoints: [CryptoSpotPricePoint] {
        let existing: [CryptoSpotPricePoint]
        if case .loaded(let points) = spotState { existing = points } else { existing = [] }
        guard !usesUSReferencePrice, priceWindow?.completed == true, let close = priceWindow?.closePrice, close > 0 else { return existing }
        let final = CryptoSpotPricePoint(date: windowEnd, price: close)
        return existing.filter { $0.date < windowEnd } + [final]
    }

    /// `currentPrice - priceToBeat`, for the green/red delta shown next to "Current Price".
    public var priceDelta: Decimal? {
        guard !usesUSReferencePrice, let currentPrice, let priceToBeat else { return nil }
        return currentPrice - priceToBeat
    }

    /// The raw displayed Up probability, using the shared narrow/wide book rule.
    public var upProbability: Decimal? { book?.displayProbability }

    /// The raw displayed Down probability is the complement of Up.
    public var downProbability: Decimal? { upProbability.map { 1 - $0 } }

    public var upCents: Int? { upProbability.map(cents) }
    public var downCents: Int? { downProbability.map(cents) }

    /// Countdown turns urgent (red) under a minute remaining. The red styling itself is
    /// applied in the view via a DS token — this flag only carries the intent.
    public var isCountdownUrgent: Bool { remainingSeconds > 0 && remainingSeconds < 60 }

    /// The countdown as the header's two blocks, e.g. `01 MIN` / `30 SECS`.
    public var countdownUnits: [CountdownUnit] {
        let seconds = isPending ? currentServerTime.map { max(0, Int(windowStart.timeIntervalSince($0))) } ?? 0 : remainingSeconds
        return Self.countdownUnits(remainingSeconds: seconds)
    }

    /// Splits a remaining duration into its two most significant blocks.
    ///
    /// Minutes and seconds under an hour, hours and minutes above — a daily window has
    /// twenty-odd hours left, and "1320 MIN" is a number, not a countdown. Values are
    /// zero-padded to two digits so the blocks never change width as they tick.
    /// - Parameter remainingSeconds: Seconds left in the window; negatives clamp to zero.
    public nonisolated static func countdownUnits(remainingSeconds: Int) -> [CountdownUnit] {
        let total = max(0, remainingSeconds)
        if total >= 3_600 {
            return [
                CountdownUnit(value: pad(total / 3_600), label: "HRS"),
                CountdownUnit(value: pad((total % 3_600) / 60), label: "MIN")
            ]
        }
        return [
            CountdownUnit(value: pad(total / 60), label: "MIN"),
            CountdownUnit(value: pad(total % 60), label: "SECS")
        ]
    }

    /// Zero-pads a countdown value to two digits (three-digit hour counts pass through
    /// rather than truncate — a weekly window runs to 168 HRS).
    private nonisolated static func pad(_ value: Int) -> String { String(format: "%02d", value) }

    /// The window's clock range under the title, e.g. "Aug 18, 8:25–8:30 AM".
    public var windowRange: String {
        Self.windowRange(start: windowEnd.addingTimeInterval(-windowInterval), end: windowEnd)
    }

    /// Formats a window's open and close as one range label.
    ///
    /// Shows the date once and the meridiem once where it's unambiguous ("Aug 18,
    /// 8:25–8:30 AM"), and spells both ends out when the window crosses noon or midnight.
    /// Rendered in the device's own time zone rather than the web's ET, matching every
    /// other date in the app.
    ///
    /// The formatters are pinned to `en_US_POSIX`: this is a fixed-shape label whose parts
    /// get sliced back apart to drop the repeated meridiem, which a locale-dependent time
    /// format (24-hour, meridiem-first) would break.
    /// - Parameters:
    ///   - start: When the window opened.
    ///   - end: When it closes.
    ///   - timeZone: The zone to read both instants in; defaults to the device's.
    public nonisolated static func windowRange(start: Date, end: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = rangeFormatter("MMM d", timeZone)
        let time = rangeFormatter("h:mm a", timeZone)

        // A window that crosses midnight needs both dates spelled out.
        guard calendar.isDate(start, inSameDayAs: end) else {
            return "\(day.string(from: start)), \(time.string(from: start))–\(day.string(from: end)), \(time.string(from: end))"
        }
        let startTime = time.string(from: start)
        let endTime = time.string(from: end)
        // Same meridiem on both ends: print it once, on the end, as the web does.
        if let meridiem = startTime.split(separator: " ").last, endTime.hasSuffix(meridiem) {
            let startWithoutMeridiem = startTime.dropLast(meridiem.count + 1)
            return "\(day.string(from: start)), \(startWithoutMeridiem)–\(endTime)"
        }
        return "\(day.string(from: start)), \(startTime)–\(endTime)"
    }

    /// A fixed-format date formatter for `windowRange`'s parts.
    private nonisolated static func rangeFormatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    public var selectedProbability: Decimal? {
        selectedSide == .up ? upProbability : downProbability
    }

    /// The live cents for whichever side the amount tiles are quoting.
    public var selectedCents: Int? {
        switch selectedSide {
        case .up: return upCents
        case .down: return downCents
        }
    }

    /// What a stake would pay out on the selected side, or `nil` before a book arrives —
    /// the tile then shows the stake alone rather than a made-up payout.
    /// - Parameter dollars: The tile's whole-dollar stake.
    public func potentialWin(dollars: Int) -> Decimal? {
        guard let selectedProbability, selectedProbability > 0, selectedProbability < 1 else { return nil }
        return PayoutCalculator.potential(
            amountUSD: Decimal(dollars), priceCents: selectedProbability * 100
        ).payoutUSD
    }

    /// `shares = stake / price`, each share settling at $1 — the same `PayoutCalculator`
    /// the trade sheet quotes, so the tile and the sheet it opens can't disagree.
    /// - Parameters:
    ///   - dollars: The whole-dollar stake.
    ///   - cents: The side's price in cents (1…99).
    public nonisolated static func potentialWin(dollars: Int, cents: Int) -> Decimal {
        PayoutCalculator.potential(amountUSD: Decimal(dollars), priceCents: Decimal(cents)).payoutUSD
    }

    /// How a closed window turned out.
    public enum Settlement: Equatable, Sendable {
        /// The price finished above where it started.
        case up
        /// The price finished at or below where it started.
        case down
        /// The window is closed but we never learned enough prices to say which.
        case undetermined
    }

    public var hasWindowClosed: Bool {
        hasReportedCountdownEnd || priceWindow?.completed == true
            || (estimatedServerTime != nil && currentServerTime.map { $0 >= windowEnd } == true)
    }
    public var hasSettled: Bool { confirmedSettlement == .up || confirmedSettlement == .down }
    public var isClockSynchronized: Bool { estimatedServerTime != nil }
    public var isPending: Bool { estimatedServerTime.map { $0 < windowStart } == true }
    public var canTrade: Bool { !isStopped && !hasWindowClosed && !isPending && isClockSynchronized && priceToBeat != nil }

    /// Check the raw quote so valid near-boundary prices still open the trade flow.
    public func canTrade(_ side: BetSide) -> Bool {
        guard let probability = side == .up ? upProbability : downProbability else { return false }
        return canTrade && probability > 0 && probability < 1
    }

    /// A clock or the last RTDS tick can never announce a confirmed winner.
    public var settlement: Settlement? { hasWindowClosed ? confirmedSettlement ?? .undetermined : nil }

    /// The current server time, computed as `serverAnchor + elapsed monotonic time`.
    /// `nil` until the anchors are set by the initial load.
    private var currentServerTime: Date? {
        guard let serverAnchor, let monoAnchor else { return nil }
        let elapsed = monoAnchor.duration(to: monoClock.now)
        return serverAnchor.addingTimeInterval(seconds(from: elapsed))
    }

    // MARK: Lifecycle

    /// Starts all the screen's concurrent work: the initial load, the book stream, and the
    /// trades poll. No-op if already running.
    public func start() {
        guard tickTask == nil, bookTask == nil else { return }
        isStopped = false
        let generation = loadGeneration
        // Resume from the monotonic anchor while the network clock recalibrates.
        if currentServerTime != nil {
            refreshCountdown()
            // The end callback can stop or restart this model before returning.
            guard !isStopped, generation == loadGeneration, bookTask == nil else { return }
            startTicking()
        }
        spotStartedAt = monoClock.now
        loadTask = Task { await load() }
        bookTask = Task { [weak self] in await self?.streamBook() }
        if !hasWindowClosed, hasRecentTradeScope {
            tradesTask = Task { [weak self] in await self?.pollTrades() }
        }
        startSpotPrice()
        windowTask = Task { [weak self] in await self?.pollPriceWindow() }
        candlesTask = Task { [weak self] in await self?.loadCandles() }
    }

    /// Cancels every running task and marks the model stopped. Call from the view's teardown.
    public func stop() {
        loadGeneration += 1
        isStopped = true
        inspectedSpotPrice = nil
        loadTask?.cancel(); loadTask = nil
        tickTask?.cancel(); tickTask = nil
        bookTask?.cancel(); bookTask = nil
        tradesTask?.cancel(); tradesTask = nil
        spotGeneration += 1
        spotTask?.cancel(); spotTask = nil
        windowTask?.cancel(); windowTask = nil
        candlesTask?.cancel(); candlesTask = nil
    }

    /// Seeds the replacement chart while the existing event remains visible.
    /// Activation and the end callback belong to `start()` after the host commits it.
    public func prepareForPresentation() async throws {
        try Task.checkCancellation()
        guard !isStopped else { throw CancellationError() }
        async let content: Void = load(startsCountdown: false)
        async let spot: Void = prepareSpotPriceWithTimeout()
        async let checkpoint: Void = retryPriceWindow()
        _ = await (content, spot, checkpoint)
        try Task.checkCancellation()
        guard !isStopped else { throw CancellationError() }
        guard isClockSynchronized else { throw PresentationPreparationError.clockUnavailable }
    }

    public func matches(_ context: BTCLiveContext) -> Bool {
        eventID == context.eventID && assetID == context.assetID
            && tradeAssetIDs == context.tradeAssetIDs
            && conditionID == context.conditionID
            && windowEnd == context.windowEnd && windowInterval == context.windowInterval
            && symbol == context.symbol
    }

    private enum PresentationPreparationError: Error {
        case clockUnavailable
        case spotUnavailable
    }

    /// Inline retry for the price-series/server-time load.
    public func retry() async {
        state = .idle
        if !isStopped {
            spotGeneration += 1
            spotTask?.cancel()
            spotTask = nil
            startSpotPrice()
        }
        async let content: Void = load()
        async let checkpoint: Void = retryPriceWindow()
        _ = await (content, checkpoint)
    }

    private func retryPriceWindow() async {
        do { try await refreshPriceWindow() } catch { /* The periodic checkpoint task can retry. */ }
    }

    /// Picks the side the amount tiles quote and bet on. Selecting alone places nothing —
    /// the tile does that — so this is safe to fire on every tap.
    /// - Parameter side: The side the user tapped.
    public func select(_ side: BetSide) {
        guard selectedSide != side else { return }
        selectedSide = side
    }

    /// Forwards an amount tile's tap to the host, which opens its trade flow on the
    /// selected side with this stake already entered.
    /// - Parameter dollars: The tile's whole-dollar stake.
    public func placeBet(dollars: Int) {
        guard canTrade(selectedSide) else { return }
        onQuickBet(selectedSide, dollars)
    }

    /// Opens the trade flow on the specified side, optionally with a pre-filled dollar amount.
    /// - Parameters:
    ///   - side: The outcome side (Up or Down) to trade.
    ///   - dollars: An optional pre-filled dollar amount (or `nil` for empty keypad entry).
    public func trade(_ side: BetSide, dollars: Int? = nil) {
        guard canTrade(side) else { return }
        select(side)
        onQuickBet(side, dollars ?? 0)
    }

    // MARK: Loading

    /// Loads the price series and server time in parallel, sets the countdown anchors, and
    /// starts the ticking clock. Distinguishes a cancelled load (→ `.idle`) from a real
    /// failure (→ `.failed`).
    private func load(startsCountdown: Bool = true) async {
        loadGeneration += 1
        let generation = loadGeneration
        async let history: Void = loadProbabilityHistory(generation: generation)
        async let clock: Void = synchronizeClock(generation: generation, startsCountdown: startsCountdown)
        _ = await (history, clock)
    }

    private func loadProbabilityHistory(generation: Int) async {
        if case .loaded = state {} else { state = .loading }
        do {
            let points = try await fetchHistory.execute(assetID: assetID, interval: .oneHour)
            guard !Task.isCancelled, !isStopped, generation == loadGeneration else { return }
            state = points.isEmpty ? .empty : .loaded(points)
            if let book { appendChancePoint(from: book) }
        } catch {
            guard !Task.isCancelled, !isStopped, generation == loadGeneration else { return }
            if !isCancellation(error) { state = .failed(message: "Couldn't load the live market. Check your connection and try again.") }
        }
    }

    private func synchronizeClock(generation: Int, startsCountdown: Bool) async {
        do {
            let serverNow = try await fetchServerTime.execute()
            guard !Task.isCancelled, !isStopped, generation == loadGeneration else { return }
            serverAnchor = serverNow
            monoAnchor = monoClock.now
            clockFailure = nil
            refreshCountdown(reportsEnd: startsCountdown)
            if startsCountdown { startTicking() }
        } catch {
            guard !Task.isCancelled, !isStopped, generation == loadGeneration, !isCancellation(error) else { return }
            clockFailure = "Couldn't synchronize market time. Try again."
        }
    }

    /// Starts a task that refreshes the countdown once per second until cancelled/stopped.
    private func startTicking() {
        guard tickTask == nil, !isStopped, !hasReportedCountdownEnd else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.isStopped else { return }
                guard let now = self.currentServerTime else { return }
                let epoch = now.timeIntervalSince1970
                let delay = max(0.001, ceil(epoch) - epoch)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled, !self.isStopped else { return }
                self.refreshCountdown()
            }
        }
    }

    /// Recomputes `remainingSeconds` and `countdown` from the server-anchored clock.
    ///
    /// Assigns only on change: the `@Observable` macro republishes on *every* setter call,
    /// not only when the value differs, so unguarded writes here invalidated the whole
    /// screen — candle chart included — once a second even when the string was identical.
    func refreshCountdown(reportsEnd: Bool = true) {
        guard let now = currentServerTime else { return }
        estimatedServerTime = now
        stopTradePollingIfClosed()
        let countdownTime = hasReportedCountdownEnd ? max(now, windowEnd) : now
        let presentation = BTCLiveCountdown(start: windowStart, end: windowEnd, now: countdownTime)
        if presentation.isEnded {
            tickTask?.cancel()
            tickTask = nil
        }
        let seconds = presentation.remainingSeconds
        if remainingSeconds != seconds { remainingSeconds = seconds }
        let text = CountdownFormatter.string(until: windowEnd, now: countdownTime)
        if countdown != text { countdown = text }
        if countdownPillText != presentation.text { countdownPillText = presentation.text }
        if countdownProgress != presentation.progress { countdownProgress = presentation.progress }
        if countdownPredictedProgress != presentation.predictedProgress { countdownPredictedProgress = presentation.predictedProgress }
        if countdownPhase != presentation.phase { countdownPhase = presentation.phase }
        let showsRing = !presentation.isEnded && !hasReportedCountdownEnd
        if showsCountdownRing != showsRing { showsCountdownRing = showsRing }
        guard presentation.isEnded, reportsEnd, !hasReportedCountdownEnd else { return }
        hasReportedCountdownEnd = true
        onCountdownEnded?()
    }

    /// Consumes the live book stream, updating `book` on each new snapshot and appending
    /// a fresh sample to the "Chance" probability series so that chart mode stays live too
    /// (this is the only feed for `state`; there's no separate re-fetch of price history).
    /// Throttled to `LiveFeedRate.display`: `execute` yields a *fully reconciled* book per
    /// socket frame, so dropping intermediates during a burst loses nothing — the next
    /// snapshot already contains every change the skipped ones carried.
    private func streamBook() async {
        for await book in observeBook.execute(assetID: assetID).throttled(for: updateInterval) {
            guard !Task.isCancelled, !isStopped else { return }
            self.book = book
            appendChancePoint(from: book)
        }
    }

    /// Appends the book's display probability as a new probability sample, trimming samples
    /// older than the rolling window so the series stays bounded.
    private func appendChancePoint(from book: OrderBook) {
        guard let price = book.displayProbability else { return }
        var points: [PriceHistoryPoint] = []
        if case .loaded(let existing) = state { points = existing }
        let now = currentServerTime ?? Date()
        if let last = points.last, now <= last.date { return }
        points.append(PriceHistoryPoint(date: now, price: price))
        let cutoff = now.addingTimeInterval(-max(3600, windowInterval))
        points.removeAll { $0.date < cutoff }
        state = .loaded(Array(points.suffix(5000)))
    }

    /// Refreshes a larger REST snapshot every ~5 seconds for the trade overlay's initial
    /// state and reconnect recovery. The overlay consumes new fills over WebSocket.
    private func pollTrades() async {
        let assets = Set(tradeAssetIDs)
        guard !assets.isEmpty, hasRecentTradeScope else { return }
        while !Task.isCancelled, !isStopped, !hasWindowClosed {
            do {
                let trades: [RecentTrade]
                if let conditionID {
                    trades = try await fetchRecentTrades.execute(
                        conditionIDs: [conditionID], assetIDs: tradeAssetIDs, limit: 50
                    )
                } else {
                    trades = try await fetchRecentTrades.execute(eventID: eventID, limit: 50)
                }
                guard !Task.isCancelled, !isStopped, !hasWindowClosed else { return }
                recentTrades = trades.filter { trade in
                    guard let assetID = trade.assetID else { return false }
                    return assets.contains(assetID)
                }
            } catch {
                if isCancellation(error) { return }
                // Non-fatal for the ticker: keep the last good list and retry next tick.
            }
            guard !Task.isCancelled, !isStopped, !hasWindowClosed else { return }
            try? await Task.sleep(nanoseconds: 20_000_000_000)
        }
    }

    private var hasRecentTradeScope: Bool {
        conditionID != nil || !eventID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func stopTradePollingIfClosed() {
        guard hasWindowClosed else { return }
        tradesTask?.cancel()
        tradesTask = nil
    }

    /// Consumes the live dollar spot-price stream, updating `spotState` as the series grows.
    /// The use case seeds with the REST history (so the chart isn't blank on entry) and then
    /// folds live RTDS ticks in, so `currentPrice` follows the market in real time instead of
    /// lagging up to 5s behind a poll.
    ///
    /// Throttled to `LiveFeedRate.display`: each emission is the whole series, so a skipped
    /// one is strictly contained in the next. Untangled, RTDS bursts pushed 50+ series a
    /// second through `@Observable`, and every one of them re-ran the candle fold, the
    /// domain hysteresis and the header's roll animations.
    /// The source owns socket reconnects and history recovery while its subscription stays open.
    private func startSpotPrice() {
        guard spotTask == nil, !isStopped else { return }
        spotGeneration += 1
        let generation = spotGeneration
        spotTask = Task { [weak self] in await self?.streamSpotPrice(generation: generation) }
    }

    /// Seeds an initial spot snapshot without blocking rollover indefinitely if the new
    /// round's first price sample has not been published yet.
    private func prepareSpotPriceWithTimeout(timeout: Duration = .seconds(2.5)) async {
        let observe = observeSpotPrice
        let sym = symbol
        let start = windowStart
        let end = windowEnd
        let snapshot: CryptoSpotPriceSnapshot? = await withTaskGroup(of: CryptoSpotPriceSnapshot?.self) { group in
            group.addTask {
                for await snapshot in observe.snapshots(symbol: sym, eventStart: start, eventEnd: end) {
                    guard !Task.isCancelled else { return nil }
                    return snapshot
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard !Task.isCancelled, !isStopped, let snapshot else { return }
        applySpotSnapshot(snapshot)
    }

    private func applySpotSnapshot(_ snapshot: CryptoSpotPriceSnapshot) {
        if let quote = snapshot.latest, spotQuote.map({ quote.date >= $0.date }) ?? true {
            if quote != spotQuote { spotQuote = quote }
        }
        let existing: [CryptoSpotPricePoint]
        if case .loaded(let current) = spotState { existing = current } else { existing = [] }
        let merged = CryptoSpotSeriesMerge.merge(existing: existing, incoming: snapshot.points,
                                                start: windowStart, end: windowEnd)
        if case .loaded = spotState, merged == existing { return }
        spotState = merged.isEmpty ? .empty : .loaded(merged)
        if !usesUSReferencePrice, !candleSeries.isEmpty, let tick = merged.last {
            candleSeries = CandleAggregator.folding(candleSeries, with: tick, interval: candleInterval.seconds)
        }
        refreshCandleDomain()
    }

    private func streamSpotPrice(generation: Int) async {
        defer {
            if generation == spotGeneration { spotTask = nil }
        }
        repeat {
            for await snapshot in observeSpotPrice.snapshots(
                symbol: symbol, eventStart: windowStart, eventEnd: windowEnd
            ).throttled(for: updateInterval) {
                guard !Task.isCancelled, !isStopped, generation == spotGeneration else { return }
                applySpotSnapshot(snapshot)
            }
            guard !Task.isCancelled, !isStopped, generation == spotGeneration, !hasWindowClosed else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        } while !Task.isCancelled && !isStopped && generation == spotGeneration && !hasWindowClosed
    }

    /// How many candle pages the seed load fetches (30 candles each), giving the chart
    /// several hours of scroll-back history up front. History depth is fixed at load
    /// rather than paged in as the user scrolls: driving pagination off the chart's
    /// scroll-position binding proved unreliable — Swift Charts desyncs that binding
    /// from its real viewport under live-tick updates, teleporting the view when a page
    /// was prepended (the "glitching" candle chart).
    public static let seedCandlePages = 3

    /// Loads the newest candle-history page, then pages backwards until the history
    /// budget (`seedCandlePages`) is spent or the feed runs short. Any ticks that
    /// arrived while the fetch was in flight re-fold on the next stream emission.
    private func loadCandles() async {
        let interval = candleInterval
        let selectedRange = chartHistoryRange
        let pages = selectedRange == .oneDay ? 4 : Self.seedCandlePages
        do {
            var all: [Candle] = []
            var before: Date?
            var more = false
            for _ in 0..<pages {
                let page = try await fetchCandles.execute(symbol: symbol, interval: interval, before: before)
                guard !Task.isCancelled, !isStopped, selectedRange == chartHistoryRange else { return }
                all = page + all
                more = page.count >= FetchCryptoCandlesUseCase.pageSize
                guard more, let oldest = page.first else { break }
                before = oldest.start
            }
            candleSeries = all
            hasMoreCandles = more
            if !usesUSReferencePrice, !all.isEmpty, case .loaded(let ticks) = spotState, let tick = ticks.last {
                candleSeries = CandleAggregator.folding(candleSeries, with: tick, interval: interval.seconds)
            }
            refreshCandleDomain()
        } catch { }
    }

    /// Pages one screen of older candles onto the front of the series. A short page
    /// marks the end of history; a failed page keeps `hasMoreCandles` so a later call
    /// can retry.
    public func loadMoreCandles() async {
        guard hasMoreCandles, !isLoadingMoreCandles, let oldest = candleSeries.first else { return }
        isLoadingMoreCandles = true
        defer { isLoadingMoreCandles = false }
        do {
            let page = try await fetchCandles.execute(
                symbol: symbol, interval: candleInterval, before: oldest.start
            )
            guard !Task.isCancelled, !isStopped else { return }
            // The cursor is exclusive server-side, but never trust it blindly: a candle
            // at/after the oldest we already have would corrupt the series' ordering.
            candleSeries = page.filter { $0.start < oldest.start } + candleSeries
            hasMoreCandles = page.count >= FetchCryptoCandlesUseCase.pageSize
            refreshCandleDomain()
        } catch {
            // Non-fatal: keep hasMoreCandles as-is so a later call can retry.
        }
    }

    /// Polls the window's dollar open/close snapshot (the "price to beat") every ~5 seconds.
    /// Unlike the spot price, this isn't carried on the live tick feed — it's a checkpointed
    /// open/close derived server-side — so, like `pollTrades`, it stays a timer poll that
    /// keeps the last good value on transient errors.
    private func pollPriceWindow() async {
        while !Task.isCancelled, !isStopped {
            do {
                try await refreshPriceWindow()
            } catch {
                if isCancellation(error) { return }
            }
            if hasWindowClosed, !hasSettled {
                if let result = try? await fetchSettlement(), !Task.isCancelled, !isStopped, result != .undetermined {
                    confirmedSettlement = result
                }
            }
            if hasSettled, priceWindow?.completed == true { return }
            let pollInterval: Int = (hasWindowClosed && !hasSettled) ? 5 : 15
            do { try await Task.sleep(for: .seconds(pollInterval)) } catch { return }
        }
    }

    private func refreshPriceWindow() async throws {
        let window = try await fetchPriceWindow.execute(symbol: symbol, eventStart: windowStart, eventEnd: windowEnd)
        guard !Task.isCancelled, !isStopped else { throw CancellationError() }
        if priceWindow == nil || window.timestamp >= priceWindow!.timestamp {
            if priceWindow?.completed != true || window.completed { priceWindow = window }
            stopTradePollingIfClosed()
            refreshCandleDomain()
        }
    }

    // MARK: Helpers

    /// Converts a 0…1 probability into a whole-cent price (0…100), clamping out-of-range
    /// inputs first.
    private func cents(_ fraction: Decimal) -> Int {
        let clamped = min(1, max(0, fraction))
        return Int((NSDecimalNumber(decimal: clamped).doubleValue * 100).rounded())
    }

    /// Converts a `Duration` into a fractional number of seconds.
    private func seconds(from duration: Duration) -> Double {
        let c = duration.components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }

    /// A cancelled task during teardown is not a failure — mirror the SocialStrip pattern.
    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if (error as? URLError)?.code == .cancelled { return true }
        return Task.isCancelled
    }
}
