import Foundation

/// Preserves observed history while a replacement subscription is loading its seed.
public enum CryptoSpotSeriesMerge {
    public static func merge(existing: [CryptoSpotPricePoint], incoming: [CryptoSpotPricePoint],
                             start: Date, end: Date) -> [CryptoSpotPricePoint] {
        var observations: [Date: CryptoSpotPricePoint] = [:]
        for point in existing + incoming where point.date >= start && point.date <= end && point.price > 0 {
            observations[point.date] = point
        }
        return Array(observations.values.sorted { $0.date < $1.date }.suffix(5000))
    }
}
