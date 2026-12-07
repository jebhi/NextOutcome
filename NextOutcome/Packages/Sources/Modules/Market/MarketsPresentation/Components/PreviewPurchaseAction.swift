import SwiftUI
import MarketsDomain

/// Preview keys open the same simulated purchase flow as detail keys, without a navigation detour.
public struct PreviewPurchaseAction: Sendable {
    public let buyMarket: @Sendable @MainActor (Market, Side) -> Void
    public let buyMover: @Sendable @MainActor (Mover) -> Void
    public init(market: @escaping @Sendable @MainActor (Market, Side) -> Void,
                mover: @escaping @Sendable @MainActor (Mover) -> Void) {
        buyMarket = market; buyMover = mover
    }
}

@MainActor
func quotePreviewPurchaseAction(for row: EventQuotePreviewRow, purchase: PreviewPurchaseAction?) -> (() -> Void)? {
    guard let purchase, row.canPurchase, let side = row.side else { return nil }
    return { purchase.buyMarket(row.market, side) }
}

private struct PreviewPurchaseKey: EnvironmentKey {
    static let defaultValue: PreviewPurchaseAction? = nil
}
public extension EnvironmentValues {
    var previewPurchase: PreviewPurchaseAction? {
        get { self[PreviewPurchaseKey.self] }
        set { self[PreviewPurchaseKey.self] = newValue }
    }
}
