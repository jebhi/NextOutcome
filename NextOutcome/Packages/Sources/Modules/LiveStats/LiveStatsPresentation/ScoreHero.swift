import SwiftUI
import DesignSystem
import LiveStatsDomain

/// Score, clock and other fields actually reported by Polymarket.
public struct ScoreHero: View {
    private let match: MatchState?
    private let connection: MatchConnection
    private let hasReceivedSnapshot: Bool
    private let showsTimeline: Bool

    public init(match: MatchState?, connection: MatchConnection = .live,
                hasReceivedSnapshot: Bool = false, showsTimeline: Bool = true) {
        self.match = match
        self.connection = connection
        self.hasReceivedSnapshot = hasReceivedSnapshot
        self.showsTimeline = showsTimeline
    }

    public var body: some View {
        VStack(spacing: DSLayout.spacingSmall) {
            HStack(spacing: 6) {
                if match?.isLive == true {
                    Circle().fill(DSColor.negative).frame(width: 6, height: 6)
                }
                if let status = match?.displayStatus {
                    Text(LocalizedStringKey(status)).fontWeight(.bold)
                }
                if let period = match?.period, !period.isEmpty {
                    Text(LocalizedStringKey(match?.sportKind.periodTitle(period) ?? period))
                }
                if let elapsed = match?.elapsed, !elapsed.isEmpty {
                    Text(elapsed).monospacedDigit()
                }
                Spacer(minLength: 4)
                if let league = match?.league {
                    Text(league.uppercased()).foregroundStyle(DSColor.textSecondary).lineLimit(1)
                }
            }
            .font(DSFont.caption)
            scoreboard
            if let possession = match?.possession {
                Label("Possession: \(possession.uppercased())", systemImage: "football.fill")
                    .font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
            }
            if showsTimeline, let match, match.sportKind == .soccer, match.clockMinute != nil || !match.events.isEmpty {
                MinuteTimelineBar(clockMinute: match.clockMinute, events: match.events)
            }
            if connection == .reconnecting {
                Text(hasReceivedSnapshot ? "Reconnecting…" : "Waiting for live updates")
                    .font(DSFont.caption2).foregroundStyle(DSColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(DSLayout.spacing)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSLayout.cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sports.scoreboard")
    }

    @ViewBuilder private var scoreboard: some View {
        if let match, let score = MatchState.parseScore(match.rawScore),
           let home = match.homeTeam, let away = match.awayTeam {
            HStack(alignment: .top, spacing: 10) {
                team(home, score: score.home)
                Text("–").font(DSFont.largeTitle).foregroundStyle(DSColor.textSecondary)
                team(away, score: score.away)
            }
        } else if let score = match?.rawScore, !score.isEmpty {
            Text(score).font(DSFont.largeTitle).monospacedDigit()
        }
    }

    private func team(_ name: String, score: Int) -> some View {
        VStack(spacing: 4) {
            Text(score, format: .number).font(DSFont.largeTitle).monospacedDigit()
            Text(name).font(DSFont.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}
