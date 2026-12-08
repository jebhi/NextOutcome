import SwiftUI
import MarketsDomain
import OrderbookDomain
import OrderbookPresentation
import DesignSystem

/// A card owns its quotes, so a tick does not invalidate the whole feed.
struct LivePricesModifier: ViewModifier {
    let markets: [Market]
    @Binding var prices: [String: Decimal]
    @Environment(\.probabilityStream) private var stream
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.isLowDataMode) private var isLowDataMode
    private var assets: [String] {
        guard isHomeFeedActive, scenePhase == .active, !isLowDataMode else { return [] }
        return Array(Set(markets.filter { $0.isActive && !$0.isResolved }
            .flatMap(\.outcomes).map(\.id).filter { !$0.isEmpty })).sorted()
    }
    func body(content: Content) -> some View {
        content.task(id: assets) {
            guard !Task.isCancelled, let stream else { return }
            let ids = assets
            await withTaskGroup(of: Void.self) { group in
                for id in ids {
                    group.addTask { @MainActor in
                        for await price in stream.prices(assetID: id) {
                            guard !Task.isCancelled else { break }
                            if prices[id] != price { prices[id] = price }
                        }
                    }
                }
                await group.waitForAll()
            }
        }
    }
}
extension View {
    func livePrices(markets: [Market], prices: Binding<[String: Decimal]>) -> some View {
        modifier(LivePricesModifier(markets: markets, prices: prices))
    }
}

struct LiveMarketContent<Content: View>: View {
    let market: Market
    @ViewBuilder let content: (Market) -> Content
    @State private var prices: [String: Decimal] = [:]
    var body: some View {
        content(market.repriced(prices))
            .livePrices(markets: [market], prices: $prices)
    }
}
