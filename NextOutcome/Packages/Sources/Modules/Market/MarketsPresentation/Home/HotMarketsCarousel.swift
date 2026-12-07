import SwiftUI
import MarketsDomain
import DesignSystem

/// Highest-volume active markets, with centered, bidirectional loop targets.
struct HotMarketsCarousel: View {
    let events: [Event]
    var title: String? = nil
    var showsMatchCards = false
    var usesSportsCardLayout = false
    var leagueForEvent: ((Event) -> String?)?
    @ScaledMetric(relativeTo: .body) private var carouselHeight: CGFloat = 204
    @ScaledMetric(relativeTo: .body) private var accessibleCarouselHeight: CGFloat = 280
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedID: String?
    @State private var isScrolling = false
    @State private var sportsColors = CarouselSportsColors()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    private var ids: [String] { events.map(\.id) }
    private var canAdvance: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-disableHotCarouselAutoplay") { return false }
        #endif
        return isHomeFeedActive && !reduceMotion && !voiceOver && !isScrolling && scenePhase == .active && ids.count > 1
    }

    var body: some View {
        MarketCarouselRail(items: events, height: railHeight, selection: $selectedID,
                           onPageChange: { sportsColors.page = $0 },
                           onPhaseChange: { isScrolling = $0 != .idle },
                           preferredCardWidth: { $0 - 40 },
                           loops: true,
                           autoplays: canAdvance,
                           fitsCardHeight: true) { event in
            card(for: event)
                .environment(sportsColors)
                .accessibilityIdentifier("home.hotBet.\(event.id)")
        }
        .onChange(of: ids, initial: true) { _, new in
            sportsColors.updateEvents(new)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(LocalizedStringKey(title ?? "Hot markets")))
        .accessibilityValue(ids.isEmpty ? Text("No markets") : Text("Market \((ids.firstIndex(of: selectedID ?? "") ?? 0) + 1) of \(ids.count)"))
        .accessibilityActions {
            if ids.count > 1, let index = ids.firstIndex(of: selectedID ?? "") {
                Button("Previous market") {
                    let previousIndex = (index - 1 + ids.count) % ids.count
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { selectedID = ids[previousIndex] }
                }
                Button("Next market") {
                    let nextIndex = (index + 1) % ids.count
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { selectedID = ids[nextIndex] }
                }
            }
        }
        .accessibilityIdentifier("home.hotMarketsCarousel")
    }

    private var railHeight: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? accessibleCarouselHeight : carouselHeight
    }

    @ViewBuilder
    private func card(for event: Event) -> some View {
        let isGameCard = EventSportsIdentity.isMatch(event) || HomeCardKind.classify(event) == .game
        let isEsports = EsportsCatalog.isEsportsMatch(event)
        if isEsports || isGameCard || (showsMatchCards && event.hasTeams && event.gameStartTime != nil) {
            GameCard(event: event, moneylines: event.markets, leagueSlug: leagueForEvent?(event), fillsCard: true)
                .environment(\.showSpreadsAndTotals, false)
        } else {
            HotMarketCard(event: event, showsRemainingCount: !usesSportsCardLayout && !event.hasTeams)
        }
    }
}

private struct HotMarketCard: View {
    let event: Event
    let showsRemainingCount: Bool
    @State private var directoryTeams: [GameTeam] = []
    @Environment(\.sportsTeamDirectory) private var teamDirectory
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    private var matchupColors: SportsCardColors? {
        let supplied = event.initialResult?.teams ?? []
        let matched = SportsMatchParticipants.teams(for: event, directory: directoryTeams)
        let teams = supplied.count == 2 ? supplied : matched
        guard teams.count == 2 else { return nil }

        func color(for team: GameTeam) -> Color? {
            let reference = SportsTeamMatcher.match(label: team.abbreviation ?? team.name, id: team.id,
                                                    league: team.league, teams: directoryTeams)
            return Color(hexString: team.colorHex) ?? Color(hexString: reference?.colorHex)
        }
        return SportsCardColors(leading: color(for: teams[0]), trailing: color(for: teams[1]))
    }
    var body: some View {
        card
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                if let colors = matchupColors {
                    SportsCardAmbient(eventID: event.id, colors: colors)
                }
            }
            .task(id: "\(event.id)-\(isHomeFeedActive)") {
                guard isHomeFeedActive, HomeCardKind.isSports(event) || event.gameID != nil else { return }
                let teams = (try? await teamDirectory?.teams(for: event)) ?? []
                guard !Task.isCancelled else { return }
                directoryTeams = teams
            }
    }
    @ViewBuilder private var card: some View {
        if HomeCardKind.classify(event) == .liveUpDown {
            UpDownQuoteCard(source: event, showsBackground: false).padding(.horizontal, 16)
                .accessibilityIdentifier("home.liveWindow.\(event.id)")
        } else {
            EventQuoteCard(source: event, outcomeLimit: 2, showsBackground: false, compact: true,
                           showsRemainingCount: showsRemainingCount)
        }
    }
}
