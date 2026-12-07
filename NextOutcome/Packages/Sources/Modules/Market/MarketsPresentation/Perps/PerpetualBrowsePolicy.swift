import Foundation
import MarketsDomain

enum PerpetualMarketSort: String, CaseIterable {
    case volume = "24h volume", gainers = "Top gainers", losers = "Top losers", price = "Price"
    var listTitle: String {
        switch self {
        case .gainers: "Price change: high to low"
        case .losers: "Price change: low to high"
        case .volume, .price: rawValue
        }
    }
}

enum PerpetualBrowsePolicy {
    struct Orders: Equatable {
        var sorted: [PerpetualMarketSort: [Int]] = [:]
        var gainers: [Int] = []
        var losers: [Int] = []
        var featured: [Int] = []
        var recent: [Int] = []
    }

    static func orders(_ currentMarkets: [PerpetualMarket], now: Date) -> Orders {
        let featured = currentMarkets.filter { $0.featuredRank != nil }.sorted {
            let lhs = $0.featuredRank ?? .max, rhs = $1.featuredRank ?? .max
            return lhs == rhs ? $0.id < $1.id : lhs < rhs
        }
        let recent = currentMarkets.filter { $0.listedAt.map { $0 <= now } == true }.sorted {
            let lhs = $0.listedAt ?? .distantPast, rhs = $1.listedAt ?? .distantPast
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
        return Orders(sorted: Dictionary(uniqueKeysWithValues: PerpetualMarketSort.allCases.map {
            ($0, sorted(currentMarkets, by: $0).map(\.id))
        }), gainers: Array(ranking(currentMarkets, by: .gainers).prefix(4)).map(\.id),
            losers: Array(ranking(currentMarkets, by: .losers).prefix(4)).map(\.id),
            featured: Array((featured.isEmpty ? sorted(currentMarkets, by: .volume) : featured).prefix(5)).map(\.id),
            recent: Array(recent.prefix(4)).map(\.id))
    }

    struct Eligibility: Equatable {
        var rootActive: Bool
        var rootUncovered: Bool
        var pageVisible: Bool
        var sceneActive: Bool
        var discover: Bool
        var searching: Bool
        var browseActive: Bool { rootActive && rootUncovered && pageVisible && sceneActive }
        var previewActive: Bool { browseActive && discover && !searching }
    }

    static func sorted(_ markets: [PerpetualMarket], by order: PerpetualMarketSort) -> [PerpetualMarket] {
        markets.sorted {
            let lhs = value($0, order), rhs = value($1, order)
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
    }
    static func ranking(_ markets: [PerpetualMarket], by order: PerpetualMarketSort) -> [PerpetualMarket] {
        let directional = markets.filter { order == .gainers ? ($0.change24h ?? 0) > 0 : ($0.change24h ?? 0) < 0 }
        return sorted(directional, by: order)
    }
    private static func value(_ market: PerpetualMarket, _ order: PerpetualMarketSort) -> Decimal {
        switch order {
        case .volume: market.volume24h ?? 0
        case .gainers: market.change24h ?? 0
        case .losers: -(market.change24h ?? 0)
        case .price: market.markPrice ?? 0
        }
    }
}
