import Foundation

/// Global user preference for reducing network frequency, payload size, preloading, and
/// image resolution across the app. Thread-safe (`UserDefaults.standard` reads) so actors
/// and background tasks can check it without hopping to `@MainActor`.
public enum LowDataMode: Sendable {
    public nonisolated static let preferenceKey = "app.lowDataMode"

    public static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: preferenceKey)
    }
}

/// Centralized data-saving knobs driven by `LowDataMode.isEnabled`.
public enum LowDataPolicy: Sendable {
    public static var isLowData: Bool { LowDataMode.isEnabled }

    // MARK: - Realtime Streams & Sockets

    /// Minimum interval between republished probability/price ticks into SwiftUI.
    public static var displayThrottle: Duration {
        isLowData ? .seconds(1) : .milliseconds(50)
    }

    /// Minimum interval between republished order-book ladder updates into SwiftUI.
    public static var ladderThrottle: Duration {
        isLowData ? .seconds(2) : .milliseconds(100)
    }

    /// Minimum spacing between emitted probability stream quotes when Low Data Mode is on.
    public static var probabilityStreamEmitInterval: TimeInterval {
        isLowData ? 2.5 : 0
    }

    /// Delay before `LiveProbabilityStream` falls back to REST `GET /book` if WS snapshot hasn't arrived.
    public static var bookFallbackDelay: Duration {
        isLowData ? .seconds(5) : .milliseconds(2500)
    }

    /// CLOB WebSocket heartbeat interval.
    public static var marketSocketHeartbeat: Duration {
        isLowData ? .seconds(25) : .seconds(10)
    }

    /// CLOB WebSocket stale connection timeout.
    public static var marketSocketStaleTimeout: Duration {
        isLowData ? .seconds(60) : .seconds(35)
    }

    /// Polling interval for Polymarket US 1s TWAP crypto history endpoint.
    public static var cryptoUSPollInterval: Duration {
        isLowData ? .seconds(4) : .milliseconds(500)
    }

    /// Minimum spacing between emitted live crypto ticks from Coinbase/Binance WebSockets.
    public static var cryptoLiveEmitInterval: TimeInterval {
        isLowData ? 2.0 : 0
    }

    /// Perpetual REST full-market quote polling interval.
    public static var perpetualPollInterval: Duration {
        isLowData ? .seconds(60) : .seconds(20)
    }

    /// Perpetual browse coalescing interval.
    public static var perpetualBrowseInterval: Duration {
        isLowData ? .seconds(2) : .milliseconds(150)
    }

    /// Perpetual WebSocket heartbeat interval.
    public static var perpetualHeartbeat: Duration {
        isLowData ? .seconds(25) : .seconds(10)
    }

    // MARK: - Feed, Cache & Pagination

    /// First-page category cache TTL in `EventPageCache`.
    public static var eventPageCacheTTL: TimeInterval {
        isLowData ? 180 : 30
    }

    /// Hot movers limit in `GammaMarketRepository`.
    public static var hotMoversLimit: Int {
        isLowData ? 10 : 25
    }

    /// Whether to skip prefetching adjacent Home category tabs.
    public static var disablesAdjacentTabPreload: Bool { isLowData }

    /// Whether to skip live WebSocket subscriptions on list/feed cards (keeping detail & trade sheets live).
    public static var disablesFeedCardLivePrices: Bool { isLowData }

    /// Whether to skip the background trade-flurry REST polling overlay on charts.
    public static var disablesTradeOverlayPolling: Bool { isLowData }

    /// Whether to skip the second fine-grained `.max` history fetch in `ClobOrderbookRepository`.
    public static var skipsFineMaxHistory: Bool { isLowData }

    /// Multiplier for chart history bucket seconds (`1x` normal, `2x` low data).
    public static var historyBucketMultiplier: Int {
        isLowData ? 2 : 1
    }

    // MARK: - Live Activity

    /// Background `BGAppRefreshTask` earliest begin interval.
    public static var backgroundRefreshInterval: TimeInterval {
        isLowData ? 300 : 60
    }

    /// Foreground loop sleep for Up/Down Live Activity.
    public static var upDownActivityTick: Duration {
        isLowData ? .seconds(5) : .seconds(1)
    }

    /// REST refetch interval for standard event Live Activity.
    public static var eventActivityPoll: Duration {
        isLowData ? .seconds(90) : .seconds(30)
    }

    /// REST refetch interval for sports Live Activity.
    public static var sportsActivityPoll: Duration {
        isLowData ? .seconds(60) : .seconds(15)
    }

    /// Maximum multi-outcome assets watched over WebSocket for Event Live Activity.
    public static var eventActivityWatchedAssetsLimit: Int {
        isLowData ? 4 : 10
    }

    // MARK: - General Screen Polling

    /// Periodic refresh multiplier for secondary screens (Breaking, Perps, Account, Holders, Activity).
    public static func pollSeconds(normal: Int, lowData: Int) -> Duration {
        .seconds(isLowData ? lowData : normal)
    }
}
