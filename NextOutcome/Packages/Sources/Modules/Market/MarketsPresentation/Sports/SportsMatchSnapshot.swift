import Foundation
import MarketsDomain
import LiveStatsDomain

/// Keeps complete snapshots and the REST seed in the sports socket's home-first order.
enum SportsMatchSnapshot {
    static func initial(_ result: GameResult?, gameID: String) -> MatchState? {
        guard let result else { return nil }
        let score = EsportsSeriesScore.homeFirstRawScore(result: result)
        return MatchState(gameID: gameID, rawScore: score, league: result.teams.compactMap(\.league).first,
                          period: result.period, isLive: result.live && !result.ended, ended: result.ended,
                          home: .init(goals: result.homeScore ?? 0), away: .init(goals: result.awayScore ?? 0),
                          elapsed: result.elapsed, status: result.status, homeTeam: result.homeTeam?.name, awayTeam: result.awayTeam?.name)
    }

    /// Sparse score-only frames cannot erase player/period/lineup/timeline data already received.
    static func merge(_ live: MatchState, previous: MatchState?) -> MatchState {
        guard let previous, previous.gameID == live.gameID else { return live }
        var copy = live.preservingMissingDetails(from: previous)
        copy.rawScore = live.rawScore ?? previous.rawScore
        copy.league = live.league ?? previous.league
        copy.homeTeam = live.homeTeam ?? previous.homeTeam
        copy.awayTeam = live.awayTeam ?? previous.awayTeam
        copy.period = live.period ?? previous.period
        let samePeriod = live.period == nil || live.period == previous.period
        copy.elapsed = live.elapsed ?? (samePeriod ? previous.elapsed : nil)
        copy.clockMinute = live.clockMinute ?? (samePeriod ? previous.clockMinute : nil)
        copy.status = live.status ?? previous.status
        copy.turn = live.turn ?? previous.turn
        if live.events.isEmpty { copy.events = previous.events }
        if live.rawScore == nil {
            copy.home.goals = previous.home.goals
            copy.away.goals = previous.away.goals
        }
        copy.isLive = live.isLive && !live.ended
        return copy
    }

    static func result(eventID: String, seed: GameResult?, live: MatchState) -> GameResult {
        var teams = seed?.teams ?? []
        for (name, side) in [(live.homeTeam, "home"), (live.awayTeam, "away")] {
            if let name, !teams.contains(where: { $0.ordering == side }) {
                teams.append(GameTeam(name: name, abbreviation: nil, logoURL: nil, colorHex: nil,
                                      ordering: side, league: live.league))
            }
        }
        let elapsed = live.elapsed ?? (live.period == nil || live.period == seed?.period ? seed?.elapsed : nil)
        return GameResult(eventID: eventID, score: live.rawScore ?? seed?.score, elapsed: elapsed,
                          period: live.period ?? seed?.period, live: live.isLive && !live.ended, ended: live.ended, teams: teams,
                          scoreOrder: live.rawScore == nil ? seed?.scoreOrder ?? .homeAway : .homeAway,
                          status: live.status ?? seed?.status)
    }
}
