import SwiftUI
import MarketsDomain
import DesignSystem

/// Up/Down choices keep their direction colors; probabilities use the same opaque keys.
struct UpDownQuoteCard: View {
    let source: Event
    var showsBackground = true
    @State private var quotes: [String: Decimal] = [:]
    @Environment(\.previewPurchase) private var purchase
    private var event: Event { source.repriced(quotes) }
    private var market: Market? { event.markets.first }
    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 10) {
            detailLink {
                HStack(spacing: 7) {
                    CardIcon(url: event.imageURL, size: 24).padding(.trailing, 6)
                    if let date = market?.eventStartTime, date > now {
                        Text("Starts in").foregroundStyle(DSColor.textSecondary)
                        Text(timerInterval: now...date, countsDown: true, showsHours: date.timeIntervalSince(now) >= 3600)
                            .monospacedDigit().fixedSize().foregroundStyle(DSColor.textSecondary)
                        Text("·").foregroundStyle(DSColor.textSecondary)
                    } else if let date = event.endDate ?? market?.endDate, date > now {
                        Circle().fill(DSColor.negative).frame(width: 5, height: 5)
                            .padding(2).background(DSColor.negative.opacity(0.16), in: Circle())
                        Text(timerInterval: now...date, countsDown: true, showsHours: date.timeIntervalSince(now) >= 3600)
                            .monospacedDigit().fixedSize().foregroundStyle(DSColor.negative)
                        Text("·").foregroundStyle(DSColor.textSecondary)
                    }
                    EventNameMarquee(
                        title: event.seriesTitle ?? event.title,
                        font: .subheadline.weight(.semibold),
                        color: DSColor.textSecondary
                    )
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .padding(.bottom, 2)
            if let market {
                ForEach(market.outcomes) { outcome in
                    let up = outcome.title.lowercased() == "up"
                    let color: Color = up ? DSColor.cryptoUp : DSColor.cryptoDown
                    let row = EventQuotePreviewRow(market: market, outcome: outcome)
                    HStack(spacing: 12) {
                        detailLink {
                            HStack(spacing: 12) {
                                Image(systemName: up ? "arrow.up" : "arrow.down").font(.body.weight(.semibold))
                                    .foregroundStyle(color).frame(width: 24, height: 24)
                                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(LocalizedStringKey(outcome.title)).font(.headline).foregroundStyle(DSColor.textPrimary)
                                    PreviewProbabilityBar(fraction: PredictionProbabilityQuote(price: outcome.price).probability, color: color)
                                        .accessibilityHidden(true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        ProbabilityQuoteColumns(price: outcome.price, solidColor: color,
                                                onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                            .disabled(purchase == nil || !row.canPurchase)
                            .accessibilityIdentifier("preview.buy.upDown.\(outcome.id)")
                    }
                }
            }
        }
        .padding(.vertical, 16)
        .background(showsBackground ? DSColor.background : .clear)
        .overlay(alignment: .bottom) {
            if showsBackground { Rectangle().fill(DSColor.separator).frame(height: 0.5) }
        }
        .livePrices(markets: Array(source.markets.prefix(1)), prices: $quotes)
    }

    @ViewBuilder
    private func detailLink<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        if let target = CryptoUpDownNavigationTarget(event: event) {
            HostedNavigationLink(value: target, label: label).buttonStyle(.plain)
        } else {
            HostedNavigationLink(value: event, label: label).buttonStyle(.plain)
        }
    }
}
