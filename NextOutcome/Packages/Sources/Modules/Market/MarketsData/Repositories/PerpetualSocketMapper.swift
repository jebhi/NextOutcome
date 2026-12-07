import Foundation
import MarketsDomain

struct PerpetualPublicTrade: Sendable {
    let id: Int64
    let instrumentID: Int
    let price: Decimal
    let quantity: Decimal
    let date: Date
    var isBuy: Bool? = nil
}
struct PerpetualPublicFrame: Sendable {
    let channel: String
    let sequence: UInt64?
    let ticker: PerpetualQuote?
    let trades: [PerpetualPublicTrade]
}
enum PerpetualSocketMapper {
    static func subscription(_ channels: [String], subscribe: Bool) -> Data {
        try! JSONSerialization.data(withJSONObject: ["req": subscribe ? "sub" : "unsub", "id": 2, "chs": channels])
    }
    static func decode(_ data: Data) -> PerpetualPublicFrame? {
        guard let frame = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let channel = frame["ch"] as? String else { return nil }
        let sequence = (frame["sq"] as? NSNumber)?.uint64Value
        let timestamp = (frame["ets"] as? NSNumber)?.doubleValue ?? (frame["ts"] as? NSNumber)?.doubleValue
        if channel.hasPrefix("tickers::"), let row = frame["data"] as? [String: Any], let iid = (row["iid"] as? NSNumber)?.intValue {
            guard let timestamp, timestamp.isFinite, let mark = decimal(row["mark"]), mark > 0 else { return nil }
            let quote = PerpetualQuote(instrumentID: iid, markPrice: mark, indexPrice: decimal(row["idx"]),
                                      fundingRate: decimal(row["fr"]), openInterest: decimal(row["oi"]), timestamp: Date(timeIntervalSince1970: timestamp / 1000))
            return .init(channel: channel, sequence: sequence, ticker: quote, trades: [])
        }
        if channel.hasPrefix("trades::"), let rows = frame["data"] as? [[String: Any]] {
            let trades = rows.compactMap { row -> PerpetualPublicTrade? in
                guard let iid = (row["iid"] as? NSNumber)?.intValue, let tid = (row["tid"] as? NSNumber)?.int64Value,
                      let price = decimal(row["p"]), price > 0, let quantity = decimal(row["qty"]), quantity > 0,
                      let time = (row["ts"] as? NSNumber)?.doubleValue, time.isFinite,
                      row["settlement"] as? Bool != true else { return nil }
                return .init(id: tid, instrumentID: iid, price: price, quantity: quantity, date: Date(timeIntervalSince1970: time / 1000), isBuy: tradeSide(row))
            }
            return .init(channel: channel, sequence: sequence, ticker: nil, trades: trades.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date })
        }
        return nil
    }
    private static func tradeSide(_ row: [String: Any]) -> Bool? {
        if let isBuy = row["buyside"] as? Bool { return isBuy }
        guard let side = (row["s"] as? String ?? row["side"] as? String)?.lowercased() else { return nil }
        switch side {
        case "long", "buy", "b": return true
        case "short", "sell", "s": return false
        default: return nil
        }
    }
    private static func decimal(_ value: Any?) -> Decimal? {
        let raw = value as? String ?? (value as? NSNumber)?.stringValue
        guard let raw, let number = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")), !number.isNaN else { return nil }
        return number
    }
}

/// OHLC is built from executed public trades, never from mark or index prices.
struct PerpetualTradeBucket: Sendable {
    private(set) var candle: PerpetualCandle
    private var firstDate: Date
    private var lastDate: Date
    init(trade: PerpetualPublicTrade, interval: TimeInterval) {
        let start = floor(trade.date.timeIntervalSince1970 / interval) * interval
        let price = NSDecimalNumber(decimal: trade.price).doubleValue
        candle = .init(date: Date(timeIntervalSince1970: start), open: price, high: price, low: price, close: price,
                       volume: NSDecimalNumber(decimal: trade.quantity).doubleValue, updatedAt: trade.date)
        firstDate = trade.date; lastDate = trade.date
    }
    mutating func append(_ trade: PerpetualPublicTrade) {
        let price = NSDecimalNumber(decimal: trade.price).doubleValue
        candle = .init(date: candle.date, open: trade.date < firstDate ? price : candle.open,
                       high: max(candle.high, price), low: min(candle.low, price),
                       close: trade.date >= lastDate ? price : candle.close,
                       volume: candle.volume + NSDecimalNumber(decimal: trade.quantity).doubleValue,
                       updatedAt: max(lastDate, trade.date))
        firstDate = min(firstDate, trade.date); lastDate = max(lastDate, trade.date)
    }
}
