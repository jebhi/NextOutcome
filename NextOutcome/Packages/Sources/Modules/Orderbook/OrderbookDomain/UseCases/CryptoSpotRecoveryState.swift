import Foundation

/// Recovery follows advancing source timestamps, even when the market price is unchanged.
actor CryptoSpotRecoveryState {
    private var newestTime: Date?
    private var receivedAt: ContinuousClock.Instant?
    private var finished = false

    func record(_ date: Date, at now: ContinuousClock.Instant = .now) {
        guard newestTime.map({ date > $0 }) ?? true else { return }
        newestTime = date
        receivedAt = now
    }

    func finish() { finished = true }

    func needsRecovery(at now: ContinuousClock.Instant = .now, staleAfter: Duration) -> Bool {
        !finished && (receivedAt.map { $0.duration(to: now) >= staleAfter } ?? true)
    }
}
