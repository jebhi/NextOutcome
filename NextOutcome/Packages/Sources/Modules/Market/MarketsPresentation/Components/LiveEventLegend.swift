import SwiftUI
import MarketsDomain
import DesignSystem

struct LiveEventLegend: View {
    let markets: [Market]
    let includesAllOutcomes: Bool
    var solidBadges = false
    var compact = false
    @State private var prices: [String: Decimal] = [:]
    var body: some View {
        let repriced = markets.map { $0.repriced(prices) }
        let entries = Array(EventChartSelection.outcomes(for: repriced, includesAllOutcomes: includesAllOutcomes).prefix(4))
        ScrollView(.horizontal) {
            HStack(spacing: compact ? 12 : 16) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    HStack(spacing: 5) {
                        Text(entry.title).font(.system(size: compact ? 12 : 15, weight: .semibold)).lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(verbatim: PredictionProbabilityQuote(price: entry.outcome.price).percentText)
                            .font(.system(size: compact ? 11 : 12, weight: .bold)).monospacedDigit()
                            .foregroundStyle(solidBadges ? .white : DSColor.textPrimary)
                            .padding(.horizontal, compact ? 4 : 6).padding(.vertical, compact ? 1 : 3)
                            .background(LiveProbabilityChart.seriesColor(index).opacity(solidBadges ? 1 : 0.24), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("event.option.\(entry.id)")
                }
            }
        }.scrollIndicators(.hidden)
        .livePrices(markets: markets, prices: $prices)
    }
}
