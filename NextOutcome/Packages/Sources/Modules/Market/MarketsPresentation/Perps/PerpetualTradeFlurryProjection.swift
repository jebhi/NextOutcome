import Foundation
import DesignSystem
import MarketsDomain

enum PerpetualTradeFlurryProjection {
    static func event(for trade: PerpetualExecutedTrade, instrumentID: Int) -> RealtimeTradeFlurryEvent? {
        let timestamp = trade.timestamp.timeIntervalSince1970
        guard trade.instrumentID == instrumentID,
              trade.isBuy == true,
              timestamp.isFinite,
              timestamp > 0,
              !trade.price.isNaN,
              !trade.quantity.isNaN,
              trade.price > 0,
              trade.quantity > 0 else { return nil }

        let notional = trade.price * trade.quantity
        guard !notional.isNaN, notional >= 1 else { return nil }

        let amountUSD = NSDecimalNumber(decimal: notional).doubleValue
        guard amountUSD.isFinite, amountUSD > 0 else { return nil }

        return RealtimeTradeFlurryEvent(
            id: String(trade.id),
            timestamp: timestamp,
            amountUSD: amountUSD,
            isBuy: true,
            formattedAmount: RealtimeTradeFlurryEvent.buyAmountText(notional)
        )
    }
}
