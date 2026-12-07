import SwiftUI
import MarketsDomain
import TradingDomain
import TradingPresentation

/// Keep high-frequency account marks outside the root tab hierarchy's observation scope.
struct PaperRiskObserver: View {
    let account: PaperAccountModel
    let stream: any PerpetualStreaming
    @Environment(\.scenePhase) private var scenePhase
    private var assets: [Int] {
        Array(Set((account.account?.positions ?? []).filter { $0.perpetual != nil }
            .compactMap { Int($0.instrument.assetID) })).sorted()
    }
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .task(id: "\(scenePhase == .active)-\(assets.map(String.init).joined(separator: ","))") {
                guard scenePhase == .active else { return }
                let ids = assets
                await withTaskGroup(of: Void.self) { group in
                    for id in ids {
                        group.addTask { @MainActor in
                            for await event in stream.liveUpdates(instrumentID: id, candleInterval: "1m") {
                                guard !Task.isCancelled else { return }
                                if case .ticker(let quote) = event, let price = quote.markPrice, let timestamp = quote.timestamp {
                                    await account.processPerpetualMarks([.init(assetID: String(id), price: price, timestamp: timestamp)])
                                }
                            }
                        }
                    }
                    await group.waitForAll()
                }
            }
    }
}
