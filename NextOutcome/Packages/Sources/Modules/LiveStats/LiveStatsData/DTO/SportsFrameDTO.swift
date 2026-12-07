//
//  SportsFrameDTO.swift
//  NextOutcome
//
//  Created by Sok Pich on 03/07/2026.
//
//  Decoded from real frames captured off `wss://sports-api.polymarket.com/ws`, e.g.
//    {"metadataGameId":"id...","leagueAbbreviation":"cricket","score":"156-156",
//     "period":"Scheduled","live":false,"ended":false}
//  Non-state traffic (PING/PONG, frames without `metadataGameId`) decodes tolerantly and
//  is skipped by the mapper rather than throwing.
//

import Foundation
import LiveStatsDomain

/// The raw JSON shape of one WebSocket frame from the sports feed. Every field is
/// optional because the feed mixes per-game state frames with control traffic
/// (PING/PONG) that carries none of these keys.
struct SportsFrameDTO: Decodable {
    /// The game's unique ID on the frames that carry one under this key (soccer, cricket, …).
    let metadataGameId: String?
    /// The game's unique ID on **esports** frames, which name it `gameId` and send it as a
    /// number. Captured verbatim off the feed:
    ///   {"gameId":1616952,"leagueAbbreviation":"cs2","score":"000-000|1-1|Bo3",
    ///    "period":"3/3","live":true,"ended":false}
    let gameId: Int?
    /// The league/competition abbreviation (e.g. "cricket").
    let leagueAbbreviation: String?
    /// The score as a `"home-away"` string (e.g. "156-156"), if present.
    let score: String?
    /// The current period label, if present.
    let period: String?
    let elapsed: String?
    let status: String?
    let homeTeam: String?
    let awayTeam: String?
    let turn: String?
    let sportradarGameId: String?
    /// Whether the match is live, if present.
    let live: Bool?
    /// Whether the match has ended, if present.
    let ended: Bool?
    /// The finish timestamp, if the match has ended.
    let finishedTimestamp: String?
}

extension SportsFrameDTO {
    /// The frame's game identifier, whichever key it arrived under. `nil` means this frame
    /// isn't per-game state (PING/PONG and other control traffic) and should be skipped.
    ///
    /// Esports frames carry only `gameId`; before it was read here, every esports frame was
    /// silently dropped and the esports live socket delivered nothing at all.
    var identifier: String? {
        metadataGameId ?? gameId.map(String.init) ?? sportradarGameId
    }

    var identifiers: Set<String> {
        Set([metadataGameId, gameId.map(String.init), sportradarGameId].compactMap { $0 }.filter { !$0.isEmpty })
    }

    /// Maps a decoded frame to a `MatchState` snapshot, carrying forward fields the feed
    /// does not resend from `previous`. Returns `nil` for frames that are not per-game
    /// state (no identifier) so the socket can skip them.
    func toMatchState(previous: MatchState?) -> MatchState? {
        guard let gameID = identifier else { return nil }
        let raw = nonempty(score) ?? previous?.rawScore
        let parsed = MatchState.parseScore(raw)
        let currentPeriod = nonempty(period) ?? previous?.period
        let clock = elapsed.map { nonempty($0) } ?? (currentPeriod == previous?.period ? previous?.elapsed : nil)
        let finished = ended ?? previous?.ended ?? false
        var home = previous?.home ?? .init(), away = previous?.away ?? .init()
        if let parsed { home.goals = parsed.home; away.goals = parsed.away }
        return MatchState(
            gameID: gameID,
            rawScore: raw,
            league: leagueAbbreviation ?? previous?.league,
            period: currentPeriod,
            clockMinute: Self.soccerMinute(period: currentPeriod, elapsed: clock),
            isLive: !finished && (live ?? previous?.isLive ?? false),
            ended: finished,
            home: home,
            away: away,
            events: previous?.events ?? [],
            lineups: previous?.lineups,
            commentary: previous?.commentary,
            ballPositionPct: previous?.ballPositionPct,
            elapsed: clock,
            status: nonempty(status) ?? previous?.status,
            homeTeam: nonempty(homeTeam) ?? previous?.homeTeam,
            awayTeam: nonempty(awayTeam) ?? previous?.awayTeam,
            turn: turn.map { nonempty($0) } ?? previous?.turn,
            playerStatistics: previous?.playerStatistics, periodScores: previous?.periodScores
        )
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func soccerMinute(period: String?, elapsed: String?) -> Int? {
        guard let period, ["1H", "2H", "HT", "ET1", "ET2"].contains(period.uppercased()), let elapsed else { return nil }
        let number = elapsed.split(whereSeparator: { ":+'′".contains($0) }).first.flatMap { Int($0) }
        return number.flatMap { (0...130).contains($0) ? $0 : nil }
    }
}
