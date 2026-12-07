import Foundation
import OrderbookDomain

/// Keep each pixel bucket's real extrema; never invent historical prices.
struct LivePriceSampleReducer {
    static func samples(_ points: [CryptoSpotPricePoint], limit: Int = 360) -> [CryptoSpotPricePoint] {
        guard points.count > limit, limit >= 4 else { return points }
        let width = max(1, Int(ceil(Double(points.count) / Double(limit / 2))))
        var selected: [Date: CryptoSpotPricePoint] = [:]
        if let first = points.first { selected[first.date] = first }
        if let last = points.last { selected[last.date] = last }
        for start in stride(from: 0, to: points.count, by: width) {
            let bucket = points[start..<min(points.count, start + width)]
            if let low = bucket.min(by: { $0.price < $1.price }) { selected[low.date] = low }
            if let high = bucket.max(by: { $0.price < $1.price }) { selected[high.date] = high }
        }
        return selected.values.sorted { $0.date < $1.date }
    }
}
