//
//  MoverCandidateRow.swift
//  NextOutcome
//
//  Created by Sok Pich on 05/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// One row of a Breaking movers listing: a candidate/deadline's label, its volume, headline
/// chance, and a Buy Yes/No pair. Tapping the label/volume/chance part pushes that specific
/// candidate's own `MarketDetailView` (same Rules/Comments/Top Holders/Positions/Activity
/// treatment, scoped to that one market); tapping a price button fires `onTrade` directly
/// instead of navigating.
struct MoverCandidateRow: View {
    /// The market this row represents (one candidate/deadline of the parent event).
    let market: Market
    /// The parent event id, threaded into the navigation target.
    let eventID: String
    /// Called with the tapped side when Buy Yes/No is pressed.
    let onTrade: (Market, Side) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        LiveMarketContent(market: market) { quoted in
            rowContent(quoted)
        }
    }

    private func rowContent(_ quoted: Market) -> some View {
        let row = EventQuotePreviewRow(market: quoted, outcome: quoted.primaryOutcome ?? quoted.outcomes.first)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSLayout.spacingSmall))
            : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            layout {
                HostedNavigationLink(value: MarketNavigationTarget(market: quoted, eventID: eventID, representsCandidate: true)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(DSFont.headline).foregroundStyle(DSColor.textPrimary)
                        Text("\(MarketFormatting.compactUSD(market.volume)) Vol.")
                            .font(DSFont.caption).foregroundStyle(DSColor.textSecondary).rollingNumber(market.volume)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
                ProbabilityQuoteColumns(price: row.outcome?.price, onSelect: row.side.map { side in
                    { onTrade(quoted, side) }
                })
                .disabled(!row.canPurchase)
                .layoutPriority(1)
                .accessibilityIdentifier("preview.buy.candidate.\(quoted.id)")
            }
            tradeRow(quoted)
        }
        .padding(.vertical, DSLayout.spacingSmall)
    }

    /// The candidate's display label — Gamma already gives these markets a short, display-ready
    /// `groupItemTitle` (a date like "July 6", a country name, or a special case like "Not
    /// released before August"), so it's shown verbatim rather than reformatted.
    private var label: String {
        market.groupItemTitle ?? market.question
    }

    /// Buy Yes / Buy No for this specific candidate's market.
    @ViewBuilder
    private func tradeRow(_ quoted: Market) -> some View {
        if let pair = quoted.binaryOutcomes {
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize { tradeKeys(quoted, pair: pair, vertical: false) }
                tradeKeys(quoted, pair: pair, vertical: true)
            }
        }
    }

    private func tradeKeys(_ quoted: Market, pair: (first: Outcome, second: Outcome), vertical: Bool) -> some View {
        let layout = vertical
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSLayout.spacingSmall))
            : AnyLayout(HStackLayout(spacing: DSLayout.spacingSmall))
        return layout {
            PriceButton(title: "Buy \(pair.first.title)", price: pair.first.price, side: .yes) { onTrade(quoted, .yes) }
                .disabled(!EventQuotePreviewRow(market: quoted, outcome: pair.first).canPurchase)
                .fixedSize(horizontal: !vertical, vertical: false)
                .accessibilityIdentifier("preview.buy.candidate.yes.\(quoted.id)")
            PriceButton(title: "Buy \(pair.second.title)", price: pair.second.price, side: .no) { onTrade(quoted, .no) }
                .disabled(!EventQuotePreviewRow(market: quoted, outcome: pair.second).canPurchase)
                .fixedSize(horizontal: !vertical, vertical: false)
                .accessibilityIdentifier("preview.buy.candidate.no.\(quoted.id)")
        }
    }
}
