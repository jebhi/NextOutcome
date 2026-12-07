import SwiftUI
import MarketsDomain
import DesignSystem

/// Event-driven browse preview using exactly the same mapping/reducer/native path
/// kernel as the detail charts. The cached projection contains no synthetic ticks,
/// rolling clock, separate renderer, subscription, or continuous animation driver.
struct PerpetualSparkline: View {
    let preview: PerpetualPreviewSeries
    let tint: Color
    var fillsArea = false
    var contextID = "perpetual-preview"
    var isActive = true

    var body: some View {
        RealtimeLineChart(series: [.init(id: contextID, name: "USD", samples: preview.samples,
                                        pointsVersion: preview.version)],
            configuration: preview.configuration(fillsArea: fillsArea), contextID: contextID,
            time: preview.time, isActive: isActive, colors: [contextID: tint],
            accessibilityIdentifier: contextID,
            axisValueFormatter: { value, precision in
                value.formatted(.number.precision(.fractionLength(min(6, max(0, precision)))))
            }, tooltipValueFormatter: { value in
                value.formatted(.currency(code: "USD").precision(.fractionLength(2...6)))
            })
    }
}
