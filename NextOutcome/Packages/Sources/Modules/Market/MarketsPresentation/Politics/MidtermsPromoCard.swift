//
//  MidtermsPromoCard.swift
//  NextOutcome
//
//  Created by Sok Pich on 05/07/2026.
//

import SwiftUI
import DesignSystem

/// Navigation marker pushed when the "2026 Midterms Predictions" promo card is tapped in the
/// Politics feed — the one entry point into the full `PoliticsHubView` detail screen.
struct MidtermsHubDestination: Hashable {}

/// The "2026 Midterms Predictions" promo card shown at the top of the Politics feed — a
/// title plus a live mini state-lean map thumbnail. Tapping it (via the caller's
/// `NavigationLink(value: MidtermsHubDestination())`) is the only way into the full hub.
struct MidtermsPromoCard: View {
    let viewModel: PoliticsHubViewModel

    var body: some View {
        MarketFeedRow {
            HStack(spacing: DSLayout.spacingSmall) {
                USStateMapView(colors: viewModel.leanByState(for: .senate).mapValues(\.color))
                    .frame(width: 40, height: 28).allowsHitTesting(false).accessibilityHidden(true)
                Text("2026 Midterms Predictions").font(.subheadline.weight(.semibold))
                    .foregroundStyle(DSColor.textPrimary)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        } trailing: {
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(DSColor.textSecondary)
        }
    }
}
