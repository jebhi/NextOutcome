import SwiftUI
import OrderbookDomain
import DesignSystem

/// Exact source samples remain readable without touching a thin chart line.
struct CryptoChartDataTable: View {
    var prices: [CryptoSpotPricePoint] = []
    var probabilities: [PriceHistoryPoint] = []
    var candles: [Candle] = []

    var body: some View {
        DisclosureGroup("Chart data") {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(prices, id: \.date) { point in
                    row(point.date, value: LiveFormat.usd(point.price))
                }
                ForEach(probabilities, id: \.date) { point in
                    row(point.date, value: PredictionProbabilityQuote(price: point.price).percentText)
                }
                ForEach(candles, id: \.start) { candle in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(candle.start, format: .dateTime.month().day().hour().minute())
                            .foregroundStyle(DSColor.textSecondary)
                        HStack { metric("Open", candle.open); metric("High", candle.high) }
                        HStack { metric("Low", candle.low); metric("Close", candle.close) }
                    }.font(.caption).accessibilityElement(children: .combine)
                    Divider()
                }
            }.padding(.top, 10)
        }
        .font(.caption).tint(DSColor.textSecondary)
        .accessibilityIdentifier("crypto.chartData")
    }

    private func row(_ date: Date, value: String) -> some View {
        HStack {
            Text(date, format: .dateTime.month().day().hour().minute().second()).foregroundStyle(DSColor.textSecondary)
            Spacer()
            Text(value).foregroundStyle(DSColor.textPrimary).monospacedDigit()
        }.font(.caption).accessibilityElement(children: .combine)
    }
    private func metric(_ title: LocalizedStringKey, _ value: Decimal) -> some View {
        HStack { Text(title).foregroundStyle(DSColor.textSecondary); Spacer(); Text(LiveFormat.usd(value)).monospacedDigit() }
            .frame(maxWidth: .infinity)
    }
}
