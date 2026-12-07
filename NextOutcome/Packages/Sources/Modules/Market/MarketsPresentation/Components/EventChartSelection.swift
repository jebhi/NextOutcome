import Foundation
import MarketsDomain

/// The legend, chart and trade rows share stable CLOB outcome identities.
enum EventChartSelection {
    struct BuyTradeScope: Equatable {
        let assetIDs: [String]
        let conditionIDs: [String]

        init(_ entries: [Entry]) {
            let markets = entries.map(\.market).filter { $0.isActive && !$0.isResolved }
            assetIDs = Set(markets.flatMap { $0.outcomes.map(\.id) }.filter { !$0.isEmpty }).sorted()
            conditionIDs = Set(markets.map(\.conditionId).filter { !$0.isEmpty }).sorted()
        }
    }

    struct Entry: Identifiable {
        let market: Market
        let outcome: Outcome
        let title: String
        var id: String { outcome.id }
        var side: Side? {
            guard let pair = market.binaryOutcomes else { return nil }
            if outcome.id == pair.first.id { return .yes }
            if outcome.id == pair.second.id { return .no }
            return nil
        }
    }

    static func outcomes(for markets: [Market], includesAllOutcomes: Bool) -> [Entry] {
        let entries: [Entry]
        if includesAllOutcomes, let market = markets.first {
            entries = market.outcomes.map { .init(market: market, outcome: $0, title: $0.title) }
        } else {
            entries = markets.compactMap { market in
                guard let outcome = market.primaryOutcome ?? market.outcomes.first else { return nil }
                let isAffirmative = outcome.id == market.yesOutcome?.id
                return .init(market: market, outcome: outcome,
                             title: isAffirmative ? market.groupItemTitle ?? market.question : outcome.title)
            }
        }
        var seen = Set<String>()
        return entries.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }
}
