//
//  LiveTabView.swift
//  NextOutcome
//
//  Created by Sok Pich on 03/07/2026.
//

import SwiftUI
import DesignSystem
import LiveStatsDomain

/// The chip-nav Live sub-tab: a pinned `ScoreHero` above a `ChipRow` of sections, each
/// rendered from the latest `MatchState`. Sections the feed does not populate show the
/// "Not available for this match" placeholder. The socket is injected via environment so
/// this view carries no Data-layer dependency.
public struct LiveTabView: View {
    /// The game to show live stats for.
    private let gameID: String
    private let initialMatch: MatchState?
    private let showsDetails: Bool
    private let sportKind: SportKind?
    /// The streamer injected from the environment; `nil` in previews/tests.
    @Environment(\.sportsStreamer) private var streamer
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    /// The view model, created lazily once a streamer is available.
    @State private var vm: LiveTabViewModel?

    /// Creates the Live tab for a specific game.
    /// - Parameter gameID: The game's feed identifier.
    public init(gameID: String, initialMatch: MatchState? = nil, showsDetails: Bool = true, sportKind: SportKind? = nil) {
        self.gameID = gameID
        self.initialMatch = initialMatch
        self.showsDetails = showsDetails
        self.sportKind = sportKind
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            if let vm {
                content(vm)
            } else {
                if let initialMatch, initialMatch.displayStatus != nil { ScoreHero(match: initialMatch, showsTimeline: showsDetails) }
                if showsDetails { SportDetailsPanel(match: initialMatch, kind: sportKind) }
            }
        }
        .task(id: activeGameID) {
            guard let activeGameID, let streamer else { return }
            let model = LiveTabViewModel(gameID: activeGameID, streamer: streamer)
            vm = model
            await model.observe()
        }
    }

    private var activeGameID: String? {
        scenePhase == .active && isHomeFeedActive && initialMatch?.ended != true && !gameID.isEmpty ? gameID : nil
    }

    /// Builds the loaded content: the score hero, then either an error+retry block or the
    /// section chip row and the selected section's view.
    /// - Parameter vm: The active view model to read state from.
    @ViewBuilder
    private func content(_ vm: LiveTabViewModel) -> some View {
        let match = displayedMatch(vm.match)
        if showsDetails || match?.displayStatus != nil {
            ScoreHero(match: match, connection: showsDetails ? vm.connection : .live,
                      hasReceivedSnapshot: vm.match != nil, showsTimeline: showsDetails)
        }

        if showsDetails, case let .failed(message) = vm.state {
            VStack(spacing: DSLayout.spacingSmall) {
                Text(message).font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                Button("Retry") { vm.retry() }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DSLayout.spacingLarge)
        } else if showsDetails {
            SportDetailsPanel(match: match, kind: sportKind)
        }
    }

    private func displayedMatch(_ live: MatchState?) -> MatchState? {
        guard var live else { return initialMatch }
        live.rawScore = live.rawScore ?? initialMatch?.rawScore
        live.league = live.league ?? initialMatch?.league ?? sportKind?.rawValue
        live.homeTeam = initialMatch?.homeTeam ?? live.homeTeam
        live.awayTeam = initialMatch?.awayTeam ?? live.awayTeam
        return live.preservingMissingDetails(from: initialMatch)
    }

}
