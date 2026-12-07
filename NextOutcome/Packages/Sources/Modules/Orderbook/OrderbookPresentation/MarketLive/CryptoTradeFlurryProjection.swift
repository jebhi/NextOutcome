import Foundation
import DesignSystem
import OrderbookDomain

public enum CryptoTradeFlurryProjection {
    /// Projects confirmed fills to the shared chart overlay event model.
    /// Text mode represents completed buys only. Other styles retain the legacy buy/sell feed.
    public static func events(
        _ trades: [RecentTrade],
        locale: Locale = .current,
        style: RealtimeTradeFlurryStyle = .pill
    ) -> [RealtimeTradeFlurryEvent] {
        trades.compactMap { trade in
            guard let notional = trade.amountUSD else { return nil }
            let value = NSDecimalNumber(decimal: notional).doubleValue
            guard value.isFinite, value > 0 else { return nil }

            let label: String
            if style == .text {
                guard trade.side == .buy, let amountText = RealtimeTradeFlurryEvent.buyAmountText(notional) else {
                    return nil
                }
                label = amountText
            } else {
                label = formattedAmount(notional, locale: locale)
            }
            let event = RealtimeTradeFlurryEvent(
                id: trade.id, timestamp: trade.timestamp.timeIntervalSince1970,
                amountUSD: value, isBuy: trade.side == .buy, formattedAmount: label
            )
            return event.isValid ? event : nil
        }
    }

    private static func formattedAmount(_ notional: Decimal, locale: Locale) -> String {
        notional.formatted(.currency(code: "USD").precision(.fractionLength(0...2)).locale(locale))
    }
}
