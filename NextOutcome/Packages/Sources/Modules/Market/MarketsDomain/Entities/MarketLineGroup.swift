import Foundation

/// Alternate thresholds for one participant/statistic/period share a single row.
public struct MarketLineGroup: Identifiable {
    public let id: String
    public let title: String?
    public let markets: [Market]

    public var preferredMarket: Market? {
        let active = markets.filter { $0.isActive && !$0.isResolved }
        return (active.isEmpty ? markets : active).max {
            if $0.volume != $1.volume { return $0.volume < $1.volume }
            return $0.id > $1.id
        }
    }

    public static func groups(for markets: [Market]) -> [Self] {
        var order: [String] = [], buckets: [String: [Market]] = [:]
        for market in markets {
            let descriptor = SportsMarketDescriptor(market: market)
            let id = descriptor.hasSelectableLine ? descriptor.lineGroupID : market.id
            if buckets[id] == nil { order.append(id) }
            buckets[id, default: []].append(market)
        }
        return order.compactMap { id in
            guard let values = buckets[id], let first = values.first else { return nil }
            let descriptor = SportsMarketDescriptor(market: first)
            return Self(id: id, title: descriptor.participant, markets: values.sorted {
                if let a = $0.line, let b = $1.line, a != b { return a < b }
                return $0.id < $1.id
            })
        }
    }
}

/// A real map/period bucket within a family. Series-level contracts do not acquire map identity.
public struct MarketPeriodGroup: Identifiable {
    public let id: String
    public let title: String
    public let markets: [Market]

    public static func groups(for markets: [Market]) -> [Self] {
        var order: [String] = [], buckets: [String: [Market]] = [:]
        for market in markets {
            let descriptor = SportsMarketDescriptor(market: market)
            let id = "\(descriptor.period.id)|\(descriptor.mapNumber.map(String.init) ?? "series")"
            if buckets[id] == nil { order.append(id) }
            buckets[id, default: []].append(market)
        }
        return order.compactMap { id in
            guard let values = buckets[id], let first = values.first else { return nil }
            let descriptor = SportsMarketDescriptor(market: first)
            let title = descriptor.mapNumber.map { "Map \($0)" } ?? descriptor.period.title
            return Self(id: id, title: title, markets: values)
        }
    }
}

/// Pins a concrete contract after initial selection; repricing/reordering cannot change its rules/side.
public struct MarketLineSelection {
    public private(set) var marketIDs: [String: String] = [:]
    public init() {}
    public func market(in group: MarketLineGroup) -> Market? {
        group.markets.first { $0.id == marketIDs[group.id] } ?? group.preferredMarket
    }
    public mutating func select(marketID: String, in group: MarketLineGroup) {
        guard group.markets.contains(where: { $0.id == marketID }) else { return }
        marketIDs[group.id] = marketID
    }
    public mutating func reconcile(_ groups: [MarketLineGroup]) {
        let ids = Set(groups.map(\.id))
        marketIDs = marketIDs.filter { ids.contains($0.key) }
        for group in groups {
            if let selected = market(in: group) { marketIDs[group.id] = selected.id }
        }
    }
}
