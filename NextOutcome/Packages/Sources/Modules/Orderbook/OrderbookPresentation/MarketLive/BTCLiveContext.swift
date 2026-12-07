import Foundation

public enum BTCLiveCountdownPhase: Equatable, Sendable {
    case normal
    case warning
    case critical
}

/// The ordinary header pill uses whole seconds rounded up and a one-second ring target.
public struct BTCLiveCountdown: Equatable, Sendable {
    public let remainingSeconds: Int
    public let progress: Double
    public let predictedProgress: Double
    public let phase: BTCLiveCountdownPhase?
    public let isEnded: Bool

    public init(start: Date, end: Date, now: Date) {
        let remaining = end.timeIntervalSince(now)
        isEnded = !(remaining > 0)
        remainingSeconds = remaining.isFinite && remaining > 0
            ? Int(min(ceil(remaining), Double(Int.max / 2))) : 0
        let duration = end.timeIntervalSince(start)
        let ratio = duration.isFinite && duration > 0 ? remaining / duration : 0
        progress = isEnded ? 0 : min(1, max(0, ratio))
        predictedProgress = !isEnded && duration.isFinite && duration > 0
            ? min(1, max(0, (remaining - 1) / duration)) : 0
        phase = isEnded ? nil : ratio > 0.5 ? .normal : ratio > 0.25 ? .warning : .critical
    }

    public var text: String {
        if isEnded { return "Ended" }
        if remainingSeconds >= 3_600 {
            return "\(remainingSeconds / 3_600)h \((remainingSeconds % 3_600) / 60)m"
        }
        return String(format: "%02d:%02d", remainingSeconds / 60, remainingSeconds % 60)
    }
}

/// Parameters needed to open the crypto Up/Down live screen for a resolved event.
public struct BTCLiveContext: Sendable {
    /// The CLOB token id for the "Up" outcome.
    public let assetID: String     // CLOB token id for the "Up" outcome
    /// All outcome tokens for this market. Defaults to the primary asset for legacy callers.
    public let tradeAssetIDs: [String]
    /// The Gamma/CLOB condition used for the bounded recent-trades snapshot.
    public let conditionID: String?
    /// The Gamma event id used for a scoped REST fallback when conditionID is unavailable.
    public let eventID: String     // gamma event id (for the /v2/trades ticker)
    /// When the current window closes (drives the countdown).
    public let windowEnd: Date
    /// The market's name for the header, e.g. "BTC Up or Down 5m". Supplied by the caller
    /// because the series title lives on the Markets slice's `Event`, which this screen
    /// deliberately doesn't import.
    public let title: String
    /// The market's icon (the coin logo) for the header.
    public let iconURL: URL?
    /// The underlying crypto asset's ticker symbol (e.g. "BTC", "ETH"), used to query
    /// the real dollar spot-price feed. This screen isn't BTC-only — the Crypto hub
    /// opens it for any Up/Down coin — so this must reflect the actual event's asset,
    /// not be assumed.
    public let symbol: String
    /// How long the window runs, in seconds. Like `symbol`, this must reflect the actual
    /// event: the hub opens this screen for every Up/Down cadence (5m through daily), and
    /// the window open — the price to beat, the spot-price range, the chart title — is
    /// `windowEnd` minus this. Defaults to the 5-minute series.
    public let windowInterval: TimeInterval
    public let twapLookbackSeconds: Int?
    public let marketID: String?
    public let eventSlug: String?
    public let priceVariant: String?
    public let usesBinance: Bool

    /// Creates the context needed to open the live screen.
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
        twapLookbackSeconds: Int? = nil,
        marketID: String? = nil,
        eventSlug: String? = nil,
        priceVariant: String? = nil,
        usesBinance: Bool = false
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
        self.twapLookbackSeconds = twapLookbackSeconds
        self.marketID = marketID
        self.eventSlug = eventSlug
        self.priceVariant = priceVariant
        self.usesBinance = usesBinance
    }
}

