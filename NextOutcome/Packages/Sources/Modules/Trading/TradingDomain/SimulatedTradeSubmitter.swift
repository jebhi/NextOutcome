import Foundation

/// Compatibility adapter for old call sites. A price supplied by a view is not an executable
/// quote, so this adapter refuses to claim an unpersisted fill. TradeSheet uses PaperTrading.
public struct SimulatedTradeSubmitter: TradeSubmitting {
    public init() {}
    public func submit(marketID: String, side: TradeSide, amountUSD: Decimal, priceCents: Decimal) async throws -> TradeReceipt {
        throw PaperTradingError.quoteUnavailable
    }
}
