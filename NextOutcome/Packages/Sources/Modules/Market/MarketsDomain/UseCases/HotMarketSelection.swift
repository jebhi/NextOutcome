import Foundation

/// Ranks the available real, tradable events by reported trailing-day volume.
public enum HotMarketSelection {
    public static func events(_ candidates: [Event], limit: Int = 6) -> [Event] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        return candidates.filter {
            $0.hasOpenTrading
                && $0.volume24hr.isFinite && $0.volume24hr > 0
                && seen.insert($0.id).inserted
        }.sorted {
            $0.volume24hr == $1.volume24hr ? $0.id < $1.id : $0.volume24hr > $1.volume24hr
        }.prefix(limit).map { $0 }
    }

    public static func perpetuals(_ candidates: [PerpetualMarket], limit: Int = 6) -> [PerpetualMarket] {
        guard limit > 0 else { return [] }
        var seen = Set<Int>()
        return candidates.filter {
            guard let volume = $0.volume24h, volume.isFinite, volume > 0 else { return false }
            return seen.insert($0.id).inserted
        }.sorted {
            let left = $0.volume24h ?? 0, right = $1.volume24h ?? 0
            return left == right ? $0.id < $1.id : left > right
        }.prefix(limit).map { $0 }
    }
}
