import Foundation

/// Tracks advancing live ticks using monotonic time. History, pongs and other assets
/// cannot keep a stalled subscription alive. Initial connection and live silence have
/// separate deadlines so a slow handshake does not delay recovery of an established feed.
actor RTDSPriceActivity {
    private var lastPrice: ContinuousClock.Instant
    private(set) var hasReceivedPrice = false
    private var newestSourceTime: Date?

    init(now: ContinuousClock.Instant = .now) {
        lastPrice = now
    }

    func recordPrice(sourceTime: Date? = nil, now: ContinuousClock.Instant = .now) {
        if let sourceTime {
            guard newestSourceTime.map({ sourceTime > $0 }) ?? true else { return }
            newestSourceTime = sourceTime
        }
        lastPrice = now
        hasReceivedPrice = true
    }

    func isExpired(now: ContinuousClock.Instant = .now, timeout: Duration = .seconds(30),
                   liveTimeout: Duration? = nil) -> Bool {
        let deadline = hasReceivedPrice ? (liveTimeout ?? timeout) : timeout
        return lastPrice.duration(to: now) >= deadline
    }
}
