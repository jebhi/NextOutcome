//
//  MoverRow.swift
//  NextOutcome
//
//  Created by Sok Pich on 05/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// One numbered row in the Breaking movers list: rank, icon, question, the current implied
/// chance (big), and the coloured 24h delta (▲ green up / ▼ red down).
struct MoverRow: View {
    /// The 1-based rank shown on the leading edge.
    let rank: Int
    /// The mover to display.
    let mover: Mover
    @Environment(\.previewPurchase) private var purchase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        LiveMoverContent(mover: mover) { row, price in
            rowContent(row: row, price: price)
        }
    }

    private func rowContent(row: EventQuotePreviewRow?, price: Decimal?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSLayout.spacingSmall))
            : AnyLayout(HStackLayout(spacing: DSLayout.spacingMedium))
        return layout {
            HostedNavigationLink(value: mover) {
                HStack(spacing: DSLayout.spacingMedium) {
                    Text("\(rank)").font(DSFont.subheadline).foregroundStyle(DSColor.textSecondary).frame(minWidth: 18)
                    icon
                    Text(mover.question).font(DSFont.subheadline).foregroundStyle(DSColor.textPrimary).lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.buttonStyle(.plain)
            VStack(alignment: .trailing, spacing: 2) {
                ProbabilityQuoteColumns(price: price, onSelect: moverPurchaseAction(mover: mover, row: row, purchase: purchase))
                    .disabled(purchase == nil || row?.canPurchase == false)
                    .font(DSFont.headline)
                    .accessibilityIdentifier("preview.buy.mover.\(mover.id)")
                delta
            }
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .trailing)

            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: "chevron.right")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .padding(.vertical, DSLayout.spacingSmall)
        .contentShape(Rectangle())
    }

    /// The mover's icon (parent event image), with a neutral placeholder while loading.
    private var icon: some View {
        CachedRemoteImage(url: mover.imageURL, maxPointSize: 40) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            DSColor.surfaceElevated
        }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: DSLayout.spacingXSmall))
    }

    /// The 24h delta pill: an up/down arrow plus the move magnitude, tinted by direction.
    private var delta: some View {
        let points = Int((NSDecimalNumber(decimal: mover.magnitude).doubleValue * 100).rounded())
        let color = mover.isUp ? DSColor.positive : DSColor.negative
        return HStack(spacing: 1) {
            Image(systemName: mover.isUp ? "arrow.up.right" : "arrow.down.right")
            Text("\(points)%")
        }
        .font(DSFont.caption.bold())
        .foregroundStyle(color)
        .accessibilityLabel("\(mover.isUp ? "Up" : "Down") \(points) percent over 24 hours")
    }
}

/// Resolve a real outcome token before using the existing shared live-price modifier.
/// SwiftUI task cancellation owns both catalogue lookup and on-screen subscriptions.
struct LiveMoverContent<Content: View>: View {
    let mover: Mover
    @ViewBuilder let content: (EventQuotePreviewRow?, Decimal?) -> Content
    @State private var resolved: Market?
    @State private var quotes: [String: Decimal] = [:]
    @Environment(\.moversDetailFactory) private var factory
    @Environment(\.isHomeFeedActive) private var feedActive
    @Environment(\.scenePhase) private var scenePhase
    private var active: Bool { feedActive && scenePhase == .active }
    private var market: Market? { resolved?.id == mover.id ? resolved?.repriced(quotes) : nil }

    var body: some View {
        let row = market.map { EventQuotePreviewRow(market: $0, outcome: $0.primaryOutcome ?? $0.outcomes.first) }
        let price = row == nil ? mover.probability : row?.outcome?.price
        content(row, price)
            .livePrices(markets: market.map { [$0] } ?? [], prices: $quotes)
            .task(id: "\(mover.id)-\(mover.eventSlug)-\(active)") {
                guard active, resolved?.id != mover.id, let factory else { return }
                do {
                    let snapshot = try await factory(mover).resolveQuoteMarket()
                    guard !Task.isCancelled else { return }
                    quotes = [:]; resolved = snapshot
                } catch {
                    // The REST mover quote remains readable if catalogue resolution fails.
                    // Without a matching market there is deliberately no CLOB subscription.
                }
            }
    }
}

@MainActor
func moverPurchaseAction(mover: Mover, row: EventQuotePreviewRow?, purchase: PreviewPurchaseAction?) -> (() -> Void)? {
    guard let purchase else { return nil }
    if let row { return quotePreviewPurchaseAction(for: row, purchase: purchase) }
    guard let probability = PredictionProbabilityQuote(price: mover.probability).probability,
          probability > 0, probability < 1 else { return nil }
    return { purchase.buyMover(mover) }
}
