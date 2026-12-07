import Foundation

/// Expand immediately; shrink only after a stable interval, without refitting every frame.
struct LivePriceChartScale: Equatable {
    private(set) var domain: ClosedRange<Double>?
    private var shrinkSince: Date?

    @discardableResult
    mutating func absorb(prices: [Double], target: Double?, now: Date) -> Bool {
        let values = (prices + (target.map { [$0] } ?? [])).filter { $0.isFinite && $0 > 0 }
        guard let low = values.min(), let high = values.max() else { return false }
        let padding = max((high - low) * 0.14, high * 0.00002, 0.000001)
        let step = CandleChartScale.niceStep((high - low + 2 * padding) / 4)
        let lower = max(0, floor((low - padding) / step) * step)
        let upper = max(lower + step, ceil((high + padding) / step) * step)
        let candidate = lower...upper
        guard let current = domain else { domain = candidate; return true }
        if low < current.lowerBound || high > current.upperBound {
            domain = min(current.lowerBound, candidate.lowerBound)...max(current.upperBound, candidate.upperBound)
            shrinkSince = nil
            return true
        }
        guard upper - lower < (current.upperBound - current.lowerBound) * CandleChartScale.shrinkThreshold else {
            shrinkSince = nil
            return false
        }
        guard let since = shrinkSince else { shrinkSince = now; return false }
        guard now.timeIntervalSince(since) >= 3 else { return false }
        let nextLow = current.lowerBound + (lower - current.lowerBound) * 0.15
        let nextHigh = current.upperBound + (upper - current.upperBound) * 0.15
        domain = nextLow...nextHigh
        return domain != current
    }
}
