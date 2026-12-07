import Foundation
import SwiftUI
import OrderbookDomain
import DesignSystem

/// Asset semantics stay here; the reusable native chart owns paths and motion.
struct NativeAssetPriceChart: View {
    let points: [CryptoSpotPricePoint]
    let target: Decimal?
    let start: Date
    let end: Date
    let liveDuration: TimeInterval?
    var liveWindow: TimeInterval? = nil
    var liveStart: TimeInterval? = nil
    var liveEnd: TimeInterval? = nil
    var penTraceDelay: TimeInterval? = nil
    let referenceTime: Date?
    let closed: Bool
    let active: Bool
    let reduceMotion: Bool
    var assetContext: String = "spot"
    var symbol: String?
    var rangeContext: String?
    var historicalSamples: [RealtimeChartSample]?
    var dataUpdateAnimation: RealtimeChartDataUpdateAnimation?
    var onInspectionChanged: ((Bool) -> Void)? = nil
    var onSelectedPrice: ((Decimal?) -> Void)? = nil

    var body: some View {
        let samples = historicalSamples ?? CryptoRealtimeChartProjection.samples(points)
        let penTraceSamples = historicalSamples == nil
            ? CryptoRealtimeChartProjection.penTraceProjection(samples, liveWindow: liveWindow,
                liveStart: liveStart, liveEnd: liveEnd, delay: penTraceDelay)
            : nil
        var configuration = self.configuration(for: samples)
        configuration.easesLiveTip = configuration.isLive && penTraceSamples == nil
        let time = historicalSamples == nil
            ? CryptoRealtimeChartProjection.time(last: points.last?.date, reference: referenceTime, end: end, closed: closed)
            : samples.last?.timestamp ?? 0
        return RealtimeLineChart(series: [.init(id: assetContext, name: "USD", samples: samples,
                                                penTraceSamples: penTraceSamples)],
                          configuration: configuration,
                          contextID: "crypto-price:\(assetContext):\(start.timeIntervalSince1970):\(end.timeIntervalSince1970):\(rangeContext ?? String(liveDuration ?? 0))",
                          time: time, isActive: active, colors: [assetContext: DSColor.cryptoPriceLine],
                          accessibilityIdentifier: historicalSamples == nil ? "crypto.nativePriceChart" : "crypto.priceHistoryChart",
                          axisValueFormatter: { value, precision in
                              (historicalSamples == nil ? "$" : "") + value.formatted(.number.precision(.fractionLength(min(10, max(0, precision)))))
                          },
                          tooltipValueFormatter: { value in
                              let range = abs(value) < 0.01 ? 6...8 : 2...6
                              return value.formatted(.currency(code: "USD").precision(.fractionLength(range)))
                          },
                          onInspectionChanged: { inspection in
                              onInspectionChanged?(inspection != nil)
                              onSelectedPrice?(inspection?.values.first?.sample.map { Decimal($0.value) })
                          },
                          reduceMotionOverride: reduceMotion,
                          playsInspectionHaptics: true)
    }

    private func configuration(for samples: [RealtimeChartSample]) -> RealtimeChartConfiguration {
        var result: RealtimeChartConfiguration
        if historicalSamples != nil {
            let first = samples.first?.timestamp ?? 0
            let last = samples.last?.timestamp ?? first
            result = .init(window: .fixed(start: first, end: max(first + 1, last)),
                           axis: .automatic(.init(minimumRelativeSpan: 0.00004)), isLive: false, showsLegend: false)
        } else {
            let baseline = target.map { NSDecimalNumber(decimal: $0).doubleValue }
                .flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let isLive = !closed && !CryptoRealtimeChartProjection.isStale(last: points.last?.date, reference: referenceTime)
            let rollingSpot = liveDuration != nil && end.timeIntervalSince(start) == 300
            result = CryptoRealtimeChartProjection.priceConfiguration(
                start: start, end: end, liveDuration: liveDuration, isLive: isLive,
                baseline: baseline, baselineLabel: rollingSpot ? "TARGET" : String(localized: "Target"), symbol: symbol)
        }
        result.dataUpdateAnimation = dataUpdateAnimation
        return result
    }
}
