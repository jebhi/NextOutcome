import Foundation
import MarketsDomain
import DesignSystem

/// Selection is independent of layout: an empty/invalid quote has an unavailable row,
/// while a non-Yes binary outcome still has its real quote. Multi-choice contracts are
/// readable but are not routed through the two-sided paper trade API.
struct EventQuotePreviewRow: Identifiable {
    let market: Market
    let outcome: Outcome?
    var id: String { market.id + ":" + (outcome?.id ?? "unavailable") }
    var quote: PredictionProbabilityQuote { .init(price: outcome?.price) }
    var side: Side? {
        guard let outcome, let pair = market.binaryOutcomes else { return nil }
        if outcome.id == pair.first.id { return .yes }
        if outcome.id == pair.second.id { return .no }
        return nil
    }
    var canPurchase: Bool {
        guard market.isOpenForTrading, side != nil,
              let probability = quote.probability else { return false }
        return probability > 0 && probability < 1
    }
}

enum QuotePreviewSelection {
    static func rows(in event: Event) -> [EventQuotePreviewRow] {
        let active = event.markets.filter(\.isOpenForTrading)
        // Keep catalogue rank stable through socket ticks; repricing happens after selection.
        let markets = (active.isEmpty ? event.markets : active).sorted {
            let lhs = PredictionProbabilityQuote(price: ($0.primaryOutcome ?? $0.outcomes.first)?.price).probability ?? -1
            let rhs = PredictionProbabilityQuote(price: ($1.primaryOutcome ?? $1.outcomes.first)?.price).probability ?? -1
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
        let rows = markets.flatMap { market in
            if market.outcomes.count > 2 {
                return market.outcomes.map { EventQuotePreviewRow(market: market, outcome: $0) }
            }
            return [EventQuotePreviewRow(market: market, outcome: market.primaryOutcome ?? market.outcomes.first)]
        }
        return rows.enumerated().sorted { lhs, rhs in
            let leftProbability = lhs.element.quote.probability ?? -1
            let rightProbability = rhs.element.quote.probability ?? -1
            return leftProbability == rightProbability
                ? lhs.offset < rhs.offset
                : leftProbability > rightProbability
        }.map(\.element)
    }

    /// A Gamma market ID identifies the contract within the event, never a CLOB asset.
    /// Do not fall back to an unrelated first market when the catalogue lacks that ID.
    static func market(for mover: Mover, in event: Event) -> Market? {
        event.markets.first { $0.id == mover.id }
    }
}
