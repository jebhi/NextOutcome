import SwiftUI
import LiveStatsDomain
import DesignSystem

/// Native detail sections, supplied only with statistics a real provider returned.
public struct SportDetailsPanel: View {
    private let match: MatchState?
    private let kind: SportKind
    @State private var selectedSection = 0

    private enum Section: CaseIterable {
        case stats, players, lineups, timeline
        var title: String {
            switch self {
            case .stats: "Stats"
            case .players: "Player statistics"
            case .lineups: "Lineups"
            case .timeline: "Timeline"
            }
        }
    }

    public init(match: MatchState?, kind: SportKind? = nil) {
        self.match = match
        self.kind = kind ?? match?.sportKind ?? .unknown
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            HStack {
                Text(LocalizedStringKey(kind.title)).font(.subheadline.bold())
                Spacer()
                if let league = match?.league { Text(league.uppercased()).font(.caption).foregroundStyle(DSColor.textSecondary) }
            }
            ChipRow(items: Section.allCases.map(\.title), selection: $selectedSection)
            switch Section.allCases[min(selectedSection, Section.allCases.count - 1)] {
            case .stats:
                periodScores
                StatsSection(match: match, kind: kind)
            case .players:
                playerStatistics
            case .lineups:
                LineupsSection(match: match)
                if kind == .leagueOfLegends || kind == .dota {
                    Text("Picks and bans are unavailable from this match feed.")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                }
            case .timeline:
                if kind == .soccer, let match, !match.events.isEmpty {
                    MinuteTimelineBar(clockMinute: match.clockMinute, events: match.events)
                }
                TimelineSection(match: match)
            }
            Text("Detailed statistics, player data and lineups appear only when the public feed provides them.")
                .font(.caption2).foregroundStyle(DSColor.textSecondary)
        }
        .accessibilityIdentifier("sports.details")
    }

    @ViewBuilder private var periodScores: some View {
        if let table = SportDetailsProjection.periodScores(match: match, kind: kind) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Score by period").font(.caption.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
                SportStatsTable(table: table)
            }
            .accessibilityIdentifier("sports.stats.periods")
        }
    }

    @ViewBuilder private var playerStatistics: some View {
        if let players = match?.playerStatistics, !players.isEmpty {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(players) { player in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(player.name).font(.subheadline.weight(.semibold))
                            Spacer()
                            if let team = player.team { Text(team).font(.caption).foregroundStyle(DSColor.textSecondary) }
                        }
                        ForEach(player.values.keys.sorted(), id: \.self) { key in
                            HStack {
                                Text(LocalizedStringKey(kind.metrics.first { $0.id == key }?.title ?? key))
                                    .foregroundStyle(DSColor.textSecondary)
                                Spacer()
                                Text(player.values[key].map(String.init) ?? "—").monospacedDigit()
                            }.font(.caption).accessibilityElement(children: .combine)
                        }
                    }
                    Divider()
                }
            }
        } else {
            UnavailableRow()
        }
    }
}
