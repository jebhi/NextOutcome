//
//  MarketCard.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// A card summarizing one market: icon, question, Yes/No price pills, and a volume +
/// countdown footer. Used in feed lists.
public struct MarketCard: View {
    /// The market to render.
    private let sourceMarket: Market
    @State private var liveQuotes: [String: Decimal] = [:]
    @Environment(\.previewPurchase) private var purchase
    private var market: Market { sourceMarket.repriced(liveQuotes) }

    /// Creates the card.
    /// - Parameter market: The market to display.
    public init(market: Market) {
        self.sourceMarket = market
    }

    public var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                HStack(alignment: .top, spacing: DSLayout.spacing) {
                    icon
                    EventNameMarquee(title: market.question, font: DSFont.subheadline)
                }

                if let primary = market.primaryOutcome ?? market.outcomes.first {
                    let row = EventQuotePreviewRow(market: market, outcome: primary)
                    HStack {
                        Text("Probability").font(.subheadline)
                        Spacer()
                        ProbabilityButton(price: primary.price, color: MarketQuoteColor.color(market: market, outcome: primary),
                                          action: quotePreviewPurchaseAction(for: row, purchase: purchase))
                            .disabled(purchase == nil || !row.canPurchase)
                            .accessibilityIdentifier("preview.buy.market.\(market.id)")
                    }.foregroundStyle(DSColor.textPrimary)
                    PreviewProbabilityBar(fraction: MarketFormatting.fraction(primary.price), color: MarketQuoteColor.color(market: market, outcome: primary))
                }

                HStack {
                    Text("\(MarketFormatting.compactUSD(market.volume)) Vol")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                        .rollingNumber(market.volume)
                    Spacer()
                    if let countdown = MarketFormatting.countdown(to: market.endDate) {
                        Text(countdown)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
            }
        }
        .livePrices(markets: [sourceMarket], prices: $liveQuotes)
    }

    /// The market icon, loaded async with a placeholder, or a plain rounded rectangle when
    /// there's no image URL.
    @ViewBuilder
    private var icon: some View {
        if let url = market.imageURL {
            CachedRemoteImage(url: url, maxPointSize: DSLayout.iconsize) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                DSColor.surfaceElevated
            }
            .frame(width: DSLayout.iconsize, height: DSLayout.iconsize)
            .clipShape(RoundedRectangle(cornerRadius: DSLayout.chipRadius))
        } else {
            RoundedRectangle(cornerRadius: DSLayout.chipRadius)
                .fill(DSColor.surfaceElevated)
                .frame(width: DSLayout.iconsize, height: DSLayout.iconsize)
        }
    }
}
