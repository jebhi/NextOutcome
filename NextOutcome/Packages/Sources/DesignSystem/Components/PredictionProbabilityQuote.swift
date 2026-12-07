import Foundation

/// A winning share pays one dollar. The multiple is total returned cash, including
/// the stake, and is only computable from a finite probability strictly above zero.
public struct PredictionProbabilityQuote: Sendable, Equatable {
    public let probability: Double?
    public let totalPayoutMultiplier: Double?
    public init(_ probability: Double?) {
        guard let probability, probability.isFinite, (0...1).contains(probability) else {
            self.probability = nil; totalPayoutMultiplier = nil; return
        }
        self.probability = probability
        let multiple = probability > 0 ? 1 / probability : .infinity
        totalPayoutMultiplier = multiple.isFinite ? multiple : nil
    }
    public init(price: Decimal?) { self.init(price.map { NSDecimalNumber(decimal: $0).doubleValue }) }
    /// Whole percentages for presentation. Endpoint guards preserve the distinction
    /// between near-zero/near-one quotes and resolved outcomes. Trading uses raw p.
    public var percentText: String {
        guard let probability else { return "—" }
        if probability == 0 { return "0%" }
        if probability == 1 { return "100%" }
        let percent = probability * 100
        if percent < 1 { return "1%" }
        if percent > 99 { return "99%" }
        return GlyphNumberFormat.percentage.string(percent)
    }
    public var multiplierText: String {
        totalPayoutMultiplier.map { GlyphNumberFormat.multiplier.string($0) } ?? "—"
    }
    public var accessibilityValue: String {
        guard probability != nil else { return "Unavailable probability and total payout" }
        let payout = totalPayoutMultiplier == nil ? "Total payout unavailable" : "\(multiplierText) total payout"
        return "\(payout), \(percentText) probability"
    }
}
