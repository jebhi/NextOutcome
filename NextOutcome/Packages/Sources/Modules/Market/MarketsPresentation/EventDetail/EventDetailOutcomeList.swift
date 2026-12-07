import SwiftUI
import MarketsDomain
import DesignSystem

/// Main event outcomes use the same identity and side order as the chart legend.
struct EventDetailOutcomeList: View {
    let markets: [Market]
    let includesAllOutcomes: Bool
    let event: Event
    let searchText: String
    let onMarketSelection: (Market) -> Void
    let onSelect: (Market, Side) -> Void
    @State private var prices: [String: Decimal] = [:]
    @State private var isExpanded = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let collapsedLimit = 6

    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var entries: [EventChartSelection.Entry] {
        let repriced = markets.map { $0.repriced(prices) }
        return EventChartSelection.outcomes(for: repriced, includesAllOutcomes: includesAllOutcomes)
            .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
    }

    private var visibleEntries: [EventChartSelection.Entry] {
        isExpanded || !query.isEmpty ? entries : Array(entries.prefix(collapsedLimit))
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(visibleEntries) { entry in
                row(entry)
                Divider().overlay(DSColor.separator)
            }
            if entries.isEmpty, !query.isEmpty {
                Text("No matching outcomes")
                    .font(.subheadline).foregroundStyle(DSColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
            }
            if query.isEmpty, entries.count > collapsedLimit {
                Button {
                    if EventSportsIdentity.isMatch(event) { AppHaptics.emit(.selection) }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(isExpanded ? "Show less" : "Show all outcomes (\(entries.count))")
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("event.outcomes.expand")
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            }
        }
        .livePrices(markets: visibleEntries.map(\.market), prices: $prices)
        .accessibilityIdentifier("event.outcomes.list")
    }

    @ViewBuilder
    private func row(_ entry: EventChartSelection.Entry) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                outcomeName(entry)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        multiplier(entry.outcome.price)
                        probabilityKey(entry)
                    }
                    VStack(alignment: .trailing, spacing: 8) {
                        multiplier(entry.outcome.price)
                        probabilityKey(entry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.vertical, 12)
        } else {
            HStack(spacing: 10) {
                outcomeName(entry)
                multiplier(entry.outcome.price)
                probabilityKey(entry)
            }
            .frame(minHeight: 58)
        }
    }

    private func outcomeName(_ entry: EventChartSelection.Entry) -> some View {
        HostedNavigationLink(value: MarketNavigationTarget(
            market: entry.market, eventID: event.id,
            representsCandidate: !includesAllOutcomes && markets.count > 1,
            sportsEvent: EventSportsIdentity.isMatch(event) ? event : nil,
            commentScope: event.discussionScope
        )) {
            HStack(spacing: 5) {
                Text(entry.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                if entry.market.confirmedWinningOutcome?.id == entry.outcome.id {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(DSColor.positive)
                        .fixedSize().accessibilityLabel("Winning outcome")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded { onMarketSelection(entry.market) })
    }

    private func probabilityKey(_ entry: EventChartSelection.Entry) -> some View {
        let action: (() -> Void)? = entry.side.flatMap { side in
            guard entry.market.isActive && !entry.market.isResolved else { return nil }
            return {
                onMarketSelection(entry.market)
                onSelect(entry.market, side)
            }
        }
        return ProbabilityButton(price: entry.outcome.price, showsMultiplier: false,
                                 hapticsOnRelease: true, action: action)
        .fixedSize()
        .layoutPriority(1)
        .accessibilityIdentifier("market.buy.\(entry.market.id).\(entry.side == .no ? "no" : "yes")")
    }

    private func multiplier(_ price: Decimal) -> some View {
        let quote = PredictionProbabilityQuote(price: price)
        return Group {
            if let multiplier = quote.totalPayoutMultiplier {
                Text(verbatim: multiplier.formatted(.number.precision(.fractionLength(2)).grouping(.never)) + "x")
            } else {
                Text(verbatim: "—")
            }
        }
        .font(.subheadline.weight(.medium)).monospacedDigit()
        .foregroundStyle(DSColor.textSecondary.opacity(0.8))
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: 48, alignment: .trailing).layoutPriority(1)
        .accessibilityLabel("Total payout")
        .accessibilityValue(quote.multiplierText)
    }
}
