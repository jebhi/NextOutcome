import SwiftUI
import MarketsDomain
import DesignSystem

/// Event header and a preview of its quoted outcomes.
struct EventQuoteCard: View {
    let source: Event
    var outcomeLimit = 3
    var showsBackground = true
    var compact = false
    var showsRemainingCount = true
    @State private var quotes: [String: Decimal] = [:]
    @State private var directoryTeams: [GameTeam] = []
    @Environment(\.sportsTeamDirectory) private var teamDirectory
    private var representsCandidates: Bool { source.markets.count > 1 || (source.markets.first?.outcomes.count ?? 0) > 2 }
    private func team(for market: Market) -> GameTeam? {
        let label = market.groupItemTitle ?? market.question
        let supplied = SportsTeamMatcher.match(label: label, teams: source.initialResult?.teams ?? [])
        if let supplied {
            if supplied.colorHex != nil { return supplied }
            return SportsTeamMatcher.match(label: supplied.abbreviation ?? supplied.name, id: supplied.id, league: supplied.league, teams: directoryTeams) ?? supplied
        }
        return SportsTeamMatcher.match(label: label, teams: directoryTeams)
    }
    var body: some View {
        let event = quotes.isEmpty ? source : source.repriced(quotes)
        let rows = QuotePreviewSelection.rows(in: source)
        let visible = Array(rows.prefix(max(0, outcomeLimit)))
        let remaining = showsRemainingCount ? rows.count - visible.count : 0
        let visibleMarkets = Array(Dictionary(visible.map { ($0.market.id, $0.market) }, uniquingKeysWith: { first, _ in first }).values)
        return VStack(alignment: .leading, spacing: 12) {
            HostedNavigationLink(value: event) {
                HStack(alignment: .top, spacing: 12) {
                    CardIcon(url: event.imageURL, size: 42)
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DSColor.separator, lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 4) {
                        EventNameMarquee(title: event.seriesTitle ?? event.title, font: .subheadline.bold())
                        if let date = event.endDate ?? visible.compactMap(\.market.endDate).min() {
                            Text(date, format: .dateTime.year().month().day())
                                .font(compact ? .caption.weight(.medium) : .subheadline.weight(.medium)).foregroundStyle(DSColor.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityIdentifier("home.event.\(event.id)")
            VStack(spacing: 3) {
                ForEach(visible) { original in
                    let market = original.market.repriced(quotes)
                    let outcome = market.outcomes.first { $0.id == original.outcome?.id }
                    let row = EventQuotePreviewRow(market: market, outcome: outcome)
                    let target = MarketNavigationTarget(market: market, eventID: event.id,
                        representsCandidate: representsCandidates, teamColorHex: team(for: market)?.colorHex)
                    EventQuoteOutcomeRow(row: row, identifier: "preview.buy.\(market.id)",
                                         minimumHeight: compact ? 44 : 0) {
                        HostedNavigationLink(value: target) {
                            HStack(spacing: 8) {
                                Text(market.outcomes.count > 2 ? outcome?.title ?? "Probability" :
                                        market.groupItemTitle ?? (rows.count == 1 ? "Probability" : market.question))
                                    .font(.subheadline.bold()).lineLimit(compact ? 1 : 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityIdentifier("home.market.\(market.id)")
                }
            }
            HStack(spacing: 5) {
                if event.isNew {
                    Text("New")
                }
                if event.isNew && remaining > 0 {
                    Text("·").accessibilityHidden(true)
                }
                if remaining > 0 {
                    HostedNavigationLink(value: event) { Text("\(remaining) more").fontWeight(.semibold) }
                        .buttonStyle(.plain)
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
            }.font(.caption).foregroundStyle(DSColor.textSecondary)
        }
        .padding(.vertical, compact ? 16 : 12)
        .padding(.horizontal, showsBackground ? 0 : 16)
        .background(showsBackground ? DSColor.background : .clear)
        .overlay(alignment: .bottom) {
            if showsBackground {
                Rectangle().fill(DSColor.separator).frame(height: 0.5).allowsHitTesting(false)
            }
        }
        .livePrices(markets: visibleMarkets, prices: $quotes)
        .task(id: source.id) { directoryTeams = (try? await teamDirectory?.teams(for: source)) ?? [] }
    }
}
