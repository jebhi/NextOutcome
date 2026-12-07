//
//  GameResult.swift
//  NextOutcome
//
//  Created by Sok Pich on 04/07/2026.
//

import Foundation

/// One side of a game from Gamma's `/events/results` sports feed.
public struct GameTeam: Hashable, Sendable {
    /// The official Gamma team identity, when supplied.
    public let id: String?
    /// The Gamma league slug; names and abbreviations are only unique within a league.
    public let league: String?
    /// The team's full name.
    public let name: String
    /// The team's short abbreviation, if any.
    public let abbreviation: String?
    /// The official short name supplied by Gamma /teams, e.g. Arsenal for Arsenal FC.
    public let alias: String?
    /// The team's logo image, if any.
    public let logoURL: URL?
    /// The team's brand colour as a hex string, if any.
    public let colorHex: String?
    /// "home" or "away" per Gamma's `ordering`.
    public let ordering: String
    /// The team/fighter's win-loss record (e.g. "27-9-0"), if known.
    public let record: String?

    /// Creates a game team.
    public init(name: String, abbreviation: String?, logoURL: URL?, colorHex: String?, ordering: String, record: String? = nil, id: String? = nil, league: String? = nil, alias: String? = nil) {
        self.id = id
        self.league = league
        self.name = name
        self.abbreviation = abbreviation
        self.alias = alias
        self.logoURL = logoURL
        self.colorHex = colorHex
        self.ordering = ordering
        self.record = record
    }
}

/// Live/final state of a sports game event from `/events/results`: score, period, and teams.
public struct GameResult: Hashable, Sendable {
    public enum ScoreOrder: Hashable, Sendable { case homeAway, listedTeams }
    /// The event id this result belongs to.
    public let eventID: String
    /// The score in feed team order, e.g. "3-2". Nil when the game hasn't started.
    public let score: String?
    /// Elapsed-time label (e.g. "72'"), if provided.
    public let elapsed: String?
    /// The current period label, if provided.
    public let period: String?
    /// Whether the game is currently live.
    public let live: Bool
    /// Whether the game has ended.
    public let ended: Bool
    /// The teams playing (home and away).
    public let teams: [GameTeam]
    public let scoreOrder: ScoreOrder
    public let status: String?

    /// Creates a game result.
    public init(eventID: String, score: String?, elapsed: String?, period: String?, live: Bool, ended: Bool, teams: [GameTeam],
                scoreOrder: ScoreOrder = .listedTeams, status: String? = nil) {
        self.eventID = eventID
        self.score = score
        self.elapsed = elapsed
        self.period = period
        self.live = live
        self.ended = ended
        self.teams = teams
        self.scoreOrder = scoreOrder
        self.status = status
    }

    /// The home team, if present.
    public var homeTeam: GameTeam? { teams.first { $0.ordering == "home" } }
    /// The away team, if present.
    public var awayTeam: GameTeam? { teams.first { $0.ordering == "away" } }

    /// The home team's score parsed from `score`, or `nil` if unavailable.
    public var homeScore: Int? { scoreComponents?.home }
    /// The away team's score parsed from `score`, or `nil` if unavailable.
    public var awayScore: Int? { scoreComponents?.away }

    /// Both home-first and away-first fixtures use the order of the feed's team array.
    private var scoreComponents: (home: Int, away: Int)? {
        guard let score else { return nil }
        let parts = score.split(separator: "-")
        guard parts.count == 2, let first = Int(parts[0]), let second = Int(parts[1]) else { return nil }
        if scoreOrder == .listedTeams, teams.count == 2, teams[0].ordering == "away", teams[1].ordering == "home" {
            return (home: second, away: first)
        }
        return (home: first, away: second)
    }
}
