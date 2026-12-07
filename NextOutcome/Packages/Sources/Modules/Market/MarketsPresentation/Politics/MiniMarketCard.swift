//
//  MiniMarketCard.swift
//  NextOutcome
//
//  Created by Sok Pich on 05/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The leading side of the first market in a referendum or pivotal race.
struct ElectionMarketRow: View {
    /// The event this card represents (its first market drives the chance/chart/trade).
    let event: Event
    /// Called with the market and side when Trade is tapped.
    let onTrade: (Market, Side) -> Void
    @Environment(\.previewPurchase) private var purchase
    @State private var prices: [String: Decimal] = [:]

    /// The market driving this card's chance/chart/trade — the event's first market.
    private var market: Market? { event.markets.first?.repriced(prices) }

    /// Whether Yes or No is currently favored (drives the headline color and chart tint).
    private var yesLeads: Bool { (market?.yesOutcome?.price ?? 0) >= 0.5 }

    var body: some View {
        MarketFeedRow {
            HostedNavigationLink(value: event) {
                HStack(spacing: 8) {
                    if let portrait = PoliticalPortraitPolicy.headerPortrait(event) {
                        PoliticalCandidatePortrait(url: portrait, size: 34)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        EventNameMarquee(title: event.title, font: .subheadline.weight(.semibold))
                        if let market {
                            Text([market.groupItemTitle, yesLeads ? market.yesOutcome?.title : market.noOutcome?.title]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(DSColor.textSecondary).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        } trailing: {
            if let market { headline(for: market) }
        }
        .livePrices(markets: Array(event.markets.prefix(1)), prices: $prices)
    }

    /// The leading side's percentage and bar.
    private func headline(for market: Market) -> some View {
        let outcome = yesLeads ? market.yesOutcome : market.noOutcome
        let price = outcome?.price
        let row = EventQuotePreviewRow(market: market, outcome: outcome)
        let color = outcome.map { MarketQuoteColor.color(market: market, outcome: $0, representsCandidate: event.markets.count > 1) } ?? DSColor.textSecondary
        return ProbabilityButton(price: price, color: color,
                                 action: quotePreviewPurchaseAction(for: row, purchase: purchase) ?? localPurchaseAction(for: row))
            .disabled(!row.canPurchase)
            .accessibilityIdentifier("preview.buy.politics.\(market.id)")
    }

    private func localPurchaseAction(for row: EventQuotePreviewRow) -> (() -> Void)? {
        guard row.canPurchase, let side = row.side else { return nil }
        return { onTrade(row.market, side) }
    }
}
