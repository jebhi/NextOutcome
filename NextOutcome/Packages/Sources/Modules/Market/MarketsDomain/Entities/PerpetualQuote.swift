import Foundation

public struct PerpetualQuote: Sendable {
    public let instrumentID: Int
    public let markPrice: Decimal?
    public let indexPrice: Decimal?
    public let fundingRate: Decimal?
    public let openInterest: Decimal?
    public let timestamp: Date?
    public init(instrumentID: Int, markPrice: Decimal?, indexPrice: Decimal?, fundingRate: Decimal?, openInterest: Decimal?, timestamp: Date?) {
        self.instrumentID = instrumentID; self.markPrice = markPrice; self.indexPrice = indexPrice
        self.fundingRate = fundingRate; self.openInterest = openInterest; self.timestamp = timestamp
    }
}
public protocol PerpetualStreaming: Sendable {
    func updates() -> AsyncStream<[PerpetualQuote]>
    /// Browse-only latest-value cadence. Detail/risk consumers keep immediate updates().
    func browseUpdates() -> AsyncStream<[PerpetualQuote]>
    func liveUpdates(instrumentID: Int, candleInterval: String) -> AsyncStream<PerpetualLiveEvent>
}
public struct PerpetualExecutedTrade: Equatable, Sendable {
    public let id: Int64
    public let instrumentID: Int
    public let price: Decimal
    public let quantity: Decimal
    public let timestamp: Date
    public let isBuy: Bool?
    public init(id: Int64, instrumentID: Int, price: Decimal, quantity: Decimal, timestamp: Date, isBuy: Bool? = nil) {
        self.id = id; self.instrumentID = instrumentID; self.price = price
        self.quantity = quantity; self.timestamp = timestamp; self.isBuy = isBuy
    }
}
public enum PerpetualLiveEvent: Sendable {
    case trade(PerpetualExecutedTrade)
    case ticker(PerpetualQuote)
    case candle(PerpetualCandle)
    case connection(Bool)
}
public extension PerpetualStreaming {
    func browseUpdates() -> AsyncStream<[PerpetualQuote]> { updates() }
    func liveUpdates(instrumentID: Int, candleInterval: String) -> AsyncStream<PerpetualLiveEvent> {
        AsyncStream { $0.finish() }
    }
}
public extension PerpetualMarket {
    func repriced(_ quote: PerpetualQuote?) -> Self {
        guard let quote, quote.instrumentID == id else { return self }
        if let previous = updatedAt, let next = quote.timestamp, next < previous { return self }
        let nextPrice = quote.markPrice ?? markPrice
        let dayOpen: Decimal? = markPrice.flatMap { old in change24h.flatMap { change in change != -1 ? old / (1 + change) : nil } }
        let nextChange = dayOpen.flatMap { open in nextPrice.flatMap { open > 0 ? ($0 - open) / open : nil } }
        return PerpetualMarket(id: id, symbol: symbol, category: category, markPrice: nextPrice,
            indexPrice: quote.indexPrice ?? indexPrice, change24h: nextChange ?? change24h, volume24h: volume24h,
            fundingRate: quote.fundingRate ?? fundingRate, fundingInterval: fundingInterval,
            openInterest: quote.openInterest ?? openInterest, updatedAt: quote.timestamp ?? updatedAt,
            logoLightURL: logoLightURL, logoDarkURL: logoDarkURL, maxLeverage: maxLeverage,
            priceDecimals: priceDecimals, listedAt: listedAt, featuredRank: featuredRank)
    }
}
