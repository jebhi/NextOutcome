import SwiftUI

/// Keeps the shared two-sided token subscription mounted while the crypto chart changes modes or ranges.
struct CryptoTradeFlurryOverlay: View {
    let model: BTCLiveViewModel
    let contextID: String
    let active: Bool
    var body: some View {
        MarketBuyTradeOverlay(
            assetIDs: model.tradeAssetIDs,
            contextID: contextID,
            isActive: active && !model.hasWindowClosed,
            snapshot: model.recentTrades,
            referenceTime: model.estimatedServerTime?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
        )
    }
}
