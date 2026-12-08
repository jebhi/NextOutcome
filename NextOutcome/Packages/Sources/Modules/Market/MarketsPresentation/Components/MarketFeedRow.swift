import SwiftUI
import MarketsDomain
import DesignSystem

/// A single event occupies one row. Accessibility text sizes can put its actions below the title.
struct MarketFeedRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    private let showsSeparator: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        showsSeparator: Bool = true,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.showsSeparator = showsSeparator
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            leading().frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .frame(minHeight: 44)
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Divider().allowsHitTesting(false)
            }
        }
    }
}

/// A label, probability line, and quote control for ordinary event cards.
struct EventQuoteOutcomeRow<Leading: View>: View {
    let row: EventQuotePreviewRow
    let identifier: String
    let minimumHeight: CGFloat
    @ViewBuilder let leading: () -> Leading
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.previewPurchase) private var purchase

    init(
        row: EventQuotePreviewRow,
        identifier: String,
        minimumHeight: CGFloat = 44,
        @ViewBuilder leading: @escaping () -> Leading
    ) {
        self.row = row
        self.identifier = identifier
        self.minimumHeight = minimumHeight
        self.leading = leading
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                leading()
                if row.quote.probability == nil {
                    Text("Unavailable")
                        .font(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                } else {
                    PreviewProbabilityBar(fraction: row.quote.probability,
                                          color: DSColor.textSecondary.opacity(0.55), height: 2)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ProbabilityQuoteColumns(price: row.outcome?.price, displaysPlainPercentage: true,
                                    onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                .disabled(purchase == nil || !row.canPurchase)
                .accessibilityIdentifier(identifier)
                .layoutPriority(1)
        }
        .frame(minHeight: minimumHeight)
    }
}

/// A quote and its outcome label stay together when several sides share a row.
struct FeedOutcomeKey: View {
    let label: String
    let row: EventQuotePreviewRow
    var color: Color?
    let identifier: String
    var onLabelTap: (() -> Void)?
    var oddsText: String?
    var showsBorder = true
    @Environment(\.previewPurchase) private var purchase

    var body: some View {
        VStack(spacing: 3) {
            if let onLabelTap {
                Button(action: onLabelTap) { caption.contentShape(Rectangle()) }.buttonStyle(.plain)
            } else {
                caption
            }
            if let oddsText {
                Text(verbatim: oddsText).font(.caption2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(DSColor.textSecondary)
            }
            ProbabilityQuoteColumns(price: row.outcome?.price, solidColor: color, showsMultiplier: false,
                                    displaysPlainPercentage: true, showsBorder: showsBorder,
                                    onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                .disabled(purchase == nil || !row.canPurchase)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
        }
    }

    private var caption: some View {
        Text(label).font(.caption2.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
            .lineLimit(1).frame(maxWidth: CGFloat(ProbabilityKeyGeometry.minimumWidth))
    }
}

/// The containing list owns horizontal margins, matching the sports feed rows.
struct EventMarketFeedRow: View {
    let event: Event
    var isUpDown = false
    @State private var prices: [String: Decimal] = [:]
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if isUpDown {
            upDownRow.livePrices(markets: Array(event.markets.prefix(1)), prices: $prices)
        } else {
            marketPreview.padding(.horizontal, 4)
        }
    }

    private func liveMarkets(for rows: [EventQuotePreviewRow]) -> [Market] {
        var seen = Set<String>()
        return rows.compactMap { seen.insert($0.market.id).inserted ? $0.market : nil }
    }

    @ViewBuilder
    private var marketPreview: some View {
        let allRows = QuotePreviewSelection.rows(in: event)
        let rows = Array(allRows.prefix(3))
        let markets = liveMarkets(for: rows)
        let date = event.endDate ?? markets.compactMap(\.endDate).min()
        let remaining = max(0, allRows.count - rows.count)

        if rows.isEmpty {
            MarketFeedRow { header(date: date) } trailing: { EmptyView() }
        } else {
        VStack(alignment: .leading, spacing: 0) {
            header(date: date)
            ForEach(rows) { original in
                let market = original.market.repriced(prices)
                let outcome = market.outcomes.first { $0.id == original.outcome?.id }
                let row = EventQuotePreviewRow(market: market, outcome: outcome)
                let target = MarketNavigationTarget(market: market, eventID: event.id,
                    representsCandidate: event.markets.count > 1 || market.outcomes.count > 2,
                    commentScope: event.discussionScope)
                EventQuoteOutcomeRow(row: row,
                                     identifier: "preview.buy.\(market.id).\(outcome?.id ?? "unavailable")") {
                    HostedNavigationLink(value: target) {
                        Text(outcomeTitle(market: market, outcome: outcome))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(DSColor.textPrimary)
                            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }

            if remaining > 0 || event.isNew || event.commentCount != nil {
                HStack(spacing: 5) {
                    if remaining > 0 {
                        HostedNavigationLink(value: event) {
                            Text("\(remaining) more").fontWeight(.semibold)
                        }
                        .buttonStyle(.plain)
                    }
                    if event.isNew && remaining > 0 {
                        Text("\u{00B7}").accessibilityHidden(true)
                    }
                    if event.isNew {
                        Text("New")
                    }
                    Spacer(minLength: 4)
                    if let commentCount = event.commentCount {
                        HStack(spacing: 5) {
                            Text(commentCount.formatted(.number.notation(.compactName)))
                                .monospacedDigit()
                            Image(systemName: "bubble.left").accessibilityHidden(true)
                        }
                        .accessibilityLabel("\(commentCount.formatted()) comments")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DSColor.textSecondary)
                .padding(.top, 8)
            }
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DSColor.separator)
                .frame(height: 1 / displayScale)
                .padding(.horizontal, -(DSLayout.margin + 4))
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .livePrices(markets: markets, prices: $prices)
        }
    }

    private func header(date: Date?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            CardIcon(url: event.imageURL, size: 42)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HostedNavigationLink(value: event) { title }
                    .accessibilityIdentifier("home.event.\(event.id)")
                if let date {
                    Text(date, format: .dateTime.year().month().day())
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private var upDownRow: some View {
        let market = event.markets.first?.repriced(prices)
        let cryptoTarget = CryptoUpDownNavigationTarget(event: event)

        return MarketFeedRow {
            HStack(spacing: 9) {
                if let cryptoTarget {
                    HostedNavigationLink(value: cryptoTarget) { icon }
                        .accessibilityHidden(true)
                    HostedNavigationLink(value: cryptoTarget) { title }
                        .accessibilityIdentifier("home.liveWindow.\(event.id)")
                } else {
                    HostedNavigationLink(value: event) { icon }
                        .accessibilityHidden(true)
                    HostedNavigationLink(value: event) { title }
                        .accessibilityIdentifier("home.liveWindow.\(event.id)")
                }
            }
            .buttonStyle(.plain)
        } trailing: {
            if let market {
                HStack(spacing: 5) {
                    ForEach(market.outcomes) { side in
                        FeedOutcomeKey(label: side.title, row: .init(market: market, outcome: side),
                                       color: side.title.lowercased() == "up" ? DSColor.cryptoUp : DSColor.cryptoDown,
                                       identifier: "preview.buy.upDown.\(side.id)")
                    }
                }
            }
        }
    }

    private var title: some View {
        EventNameMarquee(
            title: isUpDown ? event.seriesTitle ?? event.title : event.title,
            font: .subheadline.weight(.semibold)
        )
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private func outcomeTitle(market: Market, outcome: Outcome?) -> String {
        if market.outcomes.count > 2 { return outcome?.title ?? market.question }
        if let title = market.groupItemTitle { return title }
        if event.markets.count > 1 { return market.question }
        return outcome?.title ?? "Market"
    }

    @ViewBuilder private var icon: some View {
        if let portrait = PoliticalPortraitPolicy.headerPortrait(event) {
            PoliticalCandidatePortrait(url: portrait, size: 34)
        } else {
            CardIcon(url: event.imageURL, size: 34)
        }
    }
}
