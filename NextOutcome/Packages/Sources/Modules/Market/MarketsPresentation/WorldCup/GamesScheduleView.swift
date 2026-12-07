//
//  GamesScheduleView.swift
//  NextOutcome
//
//  Created by Sok Pich on 04/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The hub's Games tab: match cards grouped under "Sat, July 4"-style day headers.
struct GamesScheduleView: View {
    /// The games grouped by calendar day, days ascending.
    let gamesByDay: [(day: Date, games: [Event])]
    /// Live/final results keyed by event id.
    let results: [String: GameResult]
    /// The team logo tapped, if any — drives the profile push below.
    @State private var selectedTeam: TeamProfileTarget?
    /// Builds the profile view model when a team logo is tapped.
    @Environment(\.teamProfileFactory) private var teamProfileFactory
    @Environment(\.hostedNavigation) private var navigate

    var body: some View {
        Group {
            if gamesByDay.isEmpty {
                ContentUnavailableView("No games scheduled", systemImage: "sportscourt")
                    .padding(.vertical, DSLayout.spacingXLarge)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(gamesByDay, id: \.day) { day, games in
                        Text(day, format: .dateTime.weekday(.abbreviated).month(.wide).day())
                            .font(DSFont.title3.bold())
                            .foregroundStyle(DSColor.textPrimary)
                            .padding(.top, DSLayout.spacingLarge)
                            .padding(.bottom, DSLayout.spacingSmall)

                        ForEach(games) { game in
                            GameCard(event: game, result: results[game.id], moneylines: WorldCupEventSplitter.moneylineMarkets(for: game),
                                     onTeamTap: { target in
                                         if let navigate { navigate(target) }
                                         else { selectedTeam = target }
                                     }, leagueSlug: WorldCupHubViewModel.league)
                        }
                    }
                }
            }
        }
        .navigationDestination(item: $selectedTeam) { target in
            if let teamProfileFactory {
                TeamProfileView(viewModel: teamProfileFactory(target))
            }
        }
    }
}
