import Foundation
import MarketsDomain

/// Public /v1/info/largest-positions: account identities and ranked open positions, no auth.
struct PerpetualHolderResponseDTO: Decodable {
    let instrumentId: Int
    let symbol: String
    let timestamp: Double
    let total: Int
    let entries: [PerpetualHolderRowDTO]
    var snapshot: PerpetualHolderSnapshot {
        var unique: [String: PerpetualHolder] = [:]
        for entry in entries where entry.holder.size != 0 {
            let holder = entry.holder
            if unique[holder.id].map({ $0.rank <= holder.rank }) != true { unique[holder.id] = holder }
        }
        return .init(instrumentID: instrumentId, symbol: symbol, timestamp: .init(timeIntervalSince1970: timestamp / 1000), total: total,
            holders: unique.values.sorted { $0.rank < $1.rank })
    }
}
struct PerpetualHolderRowDTO: Decodable {
    let holder: PerpetualHolder
    enum CodingKeys: String, CodingKey { case rank, account, side, size, entryPrice, notional, unrealizedPnl, leverage }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rank = try c.decode(Int.self, forKey: .rank)
        let account = try c.decode(String.self, forKey: .account)
        let sideName = try c.decode(String.self, forKey: .side)
        guard let side = PublicPerpetualSide(rawValue: sideName.lowercased()), !account.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .side, in: c, debugDescription: "Invalid public position identity or side")
        }
        func number(_ key: CodingKeys) throws -> Decimal {
            if let string = try? c.decode(String.self, forKey: key), let value = Decimal(string: string, locale: Locale(identifier: "en_US_POSIX")) { return value }
            return try c.decode(Decimal.self, forKey: key)
        }
        let size = try number(.size), entry = try number(.entryPrice), notional = try number(.notional), leverage = try number(.leverage)
        guard rank > 0, entry > 0, notional >= 0, leverage > 0, side == .long ? size >= 0 : size <= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .size, in: c, debugDescription: "Invalid public position values")
        }
        holder = try .init(rank: rank, account: account, side: side, size: size, entryPrice: entry, notional: notional,
            unrealizedPnL: number(.unrealizedPnl), leverage: leverage)
    }
}
