//
//  FuturesOddsCard.swift
//  NextOutcome
//
//  Created by Sok Pich on 06/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// One Futures market's ranked outcome breakdown (e.g. "NBA Champion"): each candidate's
/// probability as a percent-scaled bar, highest first, with a "Show More" expander past 5.
struct FuturesOddsCard: View {
    /// The futures event (e.g. "NBA Champion", "NBA MVP").
    private let sourceEvent: Event
    @State private var liveQuotes: [String: Decimal] = [:]
    @State private var directoryTeams: [GameTeam] = []
    @Environment(\.sportsTeamDirectory) private var teamDirectory
    @Environment(\.oddsFormat) private var oddsFormat
    @Environment(\.previewPurchase) private var purchase
    private var event: Event { sourceEvent.repriced(liveQuotes) }
    private var watchedMarkets: [Market] { isExpanded ? sourceEvent.markets : Array(sourceEvent.markets.sorted { ($0.primaryOutcome?.price ?? 0) > ($1.primaryOutcome?.price ?? 0) }.prefix(5)) }

    @State private var isExpanded = false

    private var ranked: [Market] {
        event.markets.sorted { ($0.primaryOutcome?.price ?? 0) > ($1.primaryOutcome?.price ?? 0) }
    }

    init(event: Event) { self.sourceEvent = event }

    var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            HostedNavigationLink(value: event) {
                HStack {
                    EventNameMarquee(title: event.title, font: DSFont.title3.bold())
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            let visible = isExpanded ? ranked : Array(ranked.prefix(5))
            ForEach(visible) { market in
                row(market)
                    .frame(minHeight: 44)
                Divider()
            }

            if ranked.count > 5 {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(isExpanded ? "Show Less" : "Show More")
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    }
                    .font(DSFont.caption.bold())
                    .foregroundStyle(DSColor.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .livePrices(markets: watchedMarkets, prices: $liveQuotes)
        .task(id: sourceEvent.id) { directoryTeams = (try? await teamDirectory?.teams(for: sourceEvent)) ?? [] }
    }

    /// One ranked row: label, percent, and a bar scaled to the outcome's probability.
    private func row(_ market: Market) -> some View {
        let price = market.primaryOutcome?.price
        let color = market.primaryOutcome.map { MarketQuoteColor.color(market: market, outcome: $0, representsCandidate: true, teamColorHex: team(for: market)?.colorHex) } ?? DSColor.textSecondary
        let row = EventQuotePreviewRow(market: market, outcome: market.primaryOutcome)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: DSLayout.spacingSmall) {
                HostedNavigationLink(value: MarketNavigationTarget(market: market, eventID: event.id, representsCandidate: true, teamColorHex: team(for: market)?.colorHex)) {
                    Text(market.groupItemTitle ?? market.question)
                        .font(DSFont.subheadline)
                        .foregroundStyle(DSColor.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                SportsProbabilityQuote(price: price, color: color, format: oddsFormat,
                                       onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                    .accessibilityIdentifier("preview.buy.futures.\(market.id)")
            }
            HostedNavigationLink(value: MarketNavigationTarget(market: market, eventID: event.id, representsCandidate: true, teamColorHex: team(for: market)?.colorHex)) {
                PreviewProbabilityBar(fraction: PredictionProbabilityQuote(price: price).probability, color: color)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    private func team(for market: Market) -> GameTeam? {
        SportsTeamMatcher.match(label: market.groupItemTitle ?? market.question, teams: directoryTeams)
    }
}
