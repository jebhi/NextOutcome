//
//  MatchState.swift
//  NextOutcome
//
//  Created by Sok Pich on 03/07/2026.
//

import Foundation

/// Live connection lifecycle for the sports feed, observed by the view model.
/// The socket owns all reconnect/backoff timing; consumers only observe.
public enum MatchConnection: Sendable, Equatable {
    /// Connected and receiving live snapshots.
    case live
    /// Not currently connected — the socket is (re)establishing the connection.
    case reconnecting
}

/// The Presentation-facing contract for a live match.
///
/// The public sports feed (`wss://sports-api.polymarket.com/ws`) delivers full-state
/// snapshots carrying only `score`, `period`, `live`, and `ended`. The richer fields
/// (cards, shots, lineups, commentary, ball position, per-event timeline) are modelled
/// here so the Live sub-tab can code against a stable contract, but stay `nil` whenever
/// the feed does not provide them — an in-spec "Not available for this match" degradation,
/// not a bug.
public struct MatchState: Sendable, Equatable {
    /// Per-team statistics. Only `goals` is always present; everything else is optional
    /// because the public feed often omits it (shown as "—" in the UI when `nil`).
    public struct TeamStats: Sendable, Equatable {
        /// Goals scored (always available).
        public var goals: Int
        /// Yellow cards, if reported.
        public var yellowCards: Int?
        /// Red cards, if reported.
        public var redCards: Int?
        /// Shots on target, if reported.
        public var shotsOn: Int?
        /// Shots off target, if reported.
        public var shotsOff: Int?
        /// Shots blocked, if reported.
        public var shotsBlocked: Int?
        /// Corner kicks, if reported.
        public var corners: Int?
        /// Optional sport-specific counts, supplied by a real statistics provider.
        public var metrics: [String: Int]

        /// Creates a team-stats snapshot. Every field except `goals` defaults to
        /// unavailable (`nil`).
        public init(
            goals: Int = 0,
            yellowCards: Int? = nil,
            redCards: Int? = nil,
            shotsOn: Int? = nil,
            shotsOff: Int? = nil,
            shotsBlocked: Int? = nil,
            corners: Int? = nil,
            metrics: [String: Int] = [:]
        ) {
            self.goals = goals
            self.yellowCards = yellowCards
            self.redCards = redCards
            self.shotsOn = shotsOn
            self.shotsOff = shotsOff
            self.shotsBlocked = shotsBlocked
            self.corners = corners
            self.metrics = metrics
        }
    }

    public struct PlayerStatistics: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let team: String?
        public let values: [String: Int]
        public init(id: String, name: String, team: String? = nil, values: [String: Int]) {
            self.id = id; self.name = name; self.team = team; self.values = values
        }
    }

    public struct PeriodScore: Sendable, Equatable, Identifiable {
        public let id: String
        public let home: Int?
        public let away: Int?
        public init(id: String, home: Int?, away: Int?) { self.id = id; self.home = home; self.away = away }
    }

    /// The kinds of timeline event the feed can report.
    public enum EventKind: String, Sendable, Equatable {
        case goal, yellowCard, redCard, substitution
    }

    /// A single event on the match timeline (e.g. a goal in the 34th minute).
    public struct MatchEvent: Sendable, Equatable {
        /// The match minute the event happened at.
        public let minute: Int
        /// What kind of event it was.
        public let kind: EventKind
        /// `true` if it was the home team's event, `false` for the away team.
        public let home: Bool
        /// Creates a timeline event.
        public init(minute: Int, kind: EventKind, home: Bool) {
            self.minute = minute
            self.kind = kind
            self.home = home
        }
    }

    /// Starting formations and starters for both teams, when the feed provides them.
    public struct Lineups: Sendable, Equatable {
        /// The home team's formation string (e.g. "4-3-3"), if known.
        public let homeFormation: String?
        /// The away team's formation string, if known.
        public let awayFormation: String?
        /// The home team's starting player names.
        public let homeStarters: [String]
        /// The away team's starting player names.
        public let awayStarters: [String]
        /// Creates a lineups snapshot; all fields default to empty/unknown.
        public init(
            homeFormation: String? = nil,
            awayFormation: String? = nil,
            homeStarters: [String] = [],
            awayStarters: [String] = []
        ) {
            self.homeFormation = homeFormation
            self.awayFormation = awayFormation
            self.homeStarters = homeStarters
            self.awayStarters = awayStarters
        }
    }

    /// A single line of live text commentary.
    public struct CommentaryItem: Sendable, Equatable {
        /// The match minute the comment refers to, if any.
        public let minute: Int?
        /// The commentary text.
        public let text: String
        /// Creates a commentary item.
        public init(minute: Int?, text: String) {
            self.minute = minute
            self.text = text
        }
    }

    /// The feed's unique identifier for this game.
    public var gameID: String
    /// The feed's raw score string, unparsed. Soccer/basketball send `"1-0"` (also parsed
    /// into `home.goals`/`away.goals`); esports send a composite `"000-000|1-0|Bo3"` that
    /// `parseScore` rejects, so consumers needing the map/series breakdown read this.
    public var rawScore: String?
    /// The competition/league name, if provided.
    public var league: String?
    /// The current period label (e.g. "1H", "HT", "2H"), if provided.
    public var period: String?
    /// Sport-specific clock text (such as "02:56"), exactly as supplied by Polymarket.
    public var elapsed: String?
    public var status: String?
    public var homeTeam: String?
    public var awayTeam: String?
    public var turn: String?
    /// The current match clock minute, if provided.
    public var clockMinute: Int?
    /// Whether the match is currently live.
    public var isLive: Bool
    /// Whether the match has finished.
    public var ended: Bool
    /// The home team's stats.
    public var home: TeamStats
    /// The away team's stats.
    public var away: TeamStats
    /// The timeline of notable events so far.
    public var events: [MatchEvent]
    /// Team lineups, if the feed supplied them.
    public var lineups: Lineups?
    /// Live commentary lines, if the feed supplied them.
    public var commentary: [CommentaryItem]?
    /// Approximate ball position as a 0–100 percentage across the pitch, if provided.
    public var ballPositionPct: Double?
    public var playerStatistics: [PlayerStatistics]?
    public var periodScores: [PeriodScore]?
    public var sportKind: SportKind {
        let kind = SportKind(league: league)
        return kind == .unknown && clockMinute != nil ? .soccer : kind
    }

    /// Creates a match-state snapshot. Every field beyond `gameID` defaults to the
    /// "not available" value so callers can build partial snapshots as the feed fills in.
    public init(
        gameID: String,
        rawScore: String? = nil,
        league: String? = nil,
        period: String? = nil,
        clockMinute: Int? = nil,
        isLive: Bool = false,
        ended: Bool = false,
        home: TeamStats = .init(),
        away: TeamStats = .init(),
        events: [MatchEvent] = [],
        lineups: Lineups? = nil,
        commentary: [CommentaryItem]? = nil,
        ballPositionPct: Double? = nil,
        elapsed: String? = nil,
        status: String? = nil,
        homeTeam: String? = nil,
        awayTeam: String? = nil,
        turn: String? = nil,
        playerStatistics: [PlayerStatistics]? = nil,
        periodScores: [PeriodScore]? = nil
    ) {
        self.gameID = gameID
        self.rawScore = rawScore
        self.league = league
        self.period = period
        self.elapsed = elapsed
        self.status = status
        self.homeTeam = homeTeam
        self.awayTeam = awayTeam
        self.turn = turn
        self.playerStatistics = playerStatistics
        self.periodScores = periodScores
        self.clockMinute = clockMinute
        self.isLive = isLive
        self.ended = ended
        self.home = home
        self.away = away
        self.events = events
        self.lineups = lineups
        self.commentary = commentary
        self.ballPositionPct = ballPositionPct
    }

    public var displayStatus: String? {
        switch status?.lowercased() {
        case "postponed": return "Postponed"
        case "canceled", "cancelled": return "Canceled"
        case "suspended": return "Suspended"
        case "delayed": return "Delayed"
        case "forfeit": return "Forfeit"
        case "break": return "Break"
        case "penaltyshootout": return "Penalty shootout"
        case "final", "finished", "f/ot", "f/so", "awarded": return "Final"
        case "inprogress", "running": return ended ? "Final" : "Live"
        default: return ended ? "Final" : isLive ? "Live" : nil
        }
    }

    /// In football, the feed's turn identifier names the team with possession.
    public var possession: String? {
        guard let league, ["cfb", "nfl"].contains(league.lowercased()), let turn, !turn.isEmpty, isLive, !ended else { return nil }
        return turn
    }

    /// Parses a feed score string like `"127-132"` or `"1-0"` into home/away integers.
    /// Returns `nil` when the string is not a `<int>-<int>` pair.
    public static func parseScore(_ raw: String?) -> (home: Int, away: Int)? {
        guard let raw else { return nil }
        let parts = raw.split(separator: "-", maxSplits: 1)
        guard parts.count == 2,
              let home = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let away = Int(parts[1].trimmingCharacters(in: .whitespaces))
        else { return nil }
        return (home, away)
    }
}

public extension MatchState.TeamStats {
    func value(for metric: String) -> Int? {
        let value: Int?
        switch metric {
        case "shots_on": value = shotsOn
        case "shots_off": value = shotsOff
        case "corners": value = corners
        case "yellow_cards": value = yellowCards
        case "red_cards": value = redCards
        default: value = metrics[metric]
        }
        return value.flatMap { $0 >= 0 ? $0 : nil }
    }
}

public extension MatchState {
    /// The live score stream can be sparse while REST already supplied detailed data.
    func preservingMissingDetails(from seed: MatchState?) -> Self {
        guard let seed else { return self }
        var copy = self
        copy.playerStatistics = playerStatistics ?? seed.playerStatistics
        copy.periodScores = periodScores ?? seed.periodScores
        copy.lineups = lineups ?? seed.lineups
        copy.commentary = commentary ?? seed.commentary
        copy.ballPositionPct = ballPositionPct ?? seed.ballPositionPct
        copy.home = home.preservingMissingDetails(from: seed.home)
        copy.away = away.preservingMissingDetails(from: seed.away)
        return copy
    }
}

private extension MatchState.TeamStats {
    func preservingMissingDetails(from seed: Self) -> Self {
        var copy = self
        copy.yellowCards = yellowCards ?? seed.yellowCards
        copy.redCards = redCards ?? seed.redCards
        copy.shotsOn = shotsOn ?? seed.shotsOn
        copy.shotsOff = shotsOff ?? seed.shotsOff
        copy.shotsBlocked = shotsBlocked ?? seed.shotsBlocked
        copy.corners = corners ?? seed.corners
        copy.metrics = seed.metrics.merging(metrics) { _, live in live }
        return copy
    }
}
