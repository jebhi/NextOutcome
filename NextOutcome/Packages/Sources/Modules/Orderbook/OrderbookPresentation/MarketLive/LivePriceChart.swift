import SwiftUI
import OrderbookDomain
import DesignSystem

/// The same asset adapter is used on every platform; no second tail interpolation.
struct LivePriceChart: View {
    let points: [CryptoSpotPricePoint]
    let target: Decimal?
    let settled: Bool
    let roundStart: Date?
    var roundEnd: Date? = nil
    var liveDuration: TimeInterval? = 60
    var referenceTime: Date? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive

    var body: some View {
        if let first = points.first {
            NativeAssetPriceChart(points: points, target: target, start: roundStart ?? first.date,
                                  end: roundEnd ?? .distantFuture,
                                  liveDuration: liveDuration, referenceTime: referenceTime, closed: settled,
                                  active: scenePhase == .active && isHomeFeedActive, reduceMotion: reduceMotion)
        }
    }
}
