import Foundation

public struct SportsMarketPeriod: Hashable, Comparable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let order: Int
    public static let fullGame = Self(id: "game", title: "Full game", order: 0)

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.order == rhs.order ? lhs.id < rhs.id : lhs.order < rhs.order
    }
}

/// A market's family and period are separate: a first-half spread is still a spread.
public struct SportsMarketDescriptor: Hashable, Sendable {
    public let group: MarketGroup
    public let period: SportsMarketPeriod
    public let statistic: String?
    public let participant: String?
    public let line: Decimal?
    public let mapNumber: Int?
    private let statisticIdentity: String
    private let unidentifiedContract: String?

    public init(market: Market) {
        let source = market.sportsMarketType?.lowercased() ?? ""
        let parsed = Self.splitPeriod(source)
        period = parsed.period
        line = market.line
        let type = parsed.type
        let stat = Self.statistics[type] ?? Self.statistics[String(type.dropFirst(type.hasPrefix("player_") ? 7 : 0))]
        statistic = stat

        if type == "child_moneyline" || type.hasPrefix("child_moneyline_") {
            group = .mapWinner
        } else if type == "map_handicap" {
            group = .mapHandicap
        } else if type.hasPrefix("round_over_under") {
            group = .mapTotals
        } else if type.hasPrefix("round_handicap") {
            group = .mapRoundHandicap
        } else if type == "basketball_game_overtime" || type == "extra_time" {
            group = .extraTime
        } else if type.contains("race_to_") {
            group = .raceToScore
        } else if type.hasSuffix("odd_even") {
            group = .oddEven
        } else if type == "both_teams_to_score" {
            group = .bothTeamsToScore
        } else if type.contains("team_to_score_first") || type == "first_team_to_score" {
            group = .firstToScore
        } else if type == "penalty_shootout" {
            group = .penaltyShootout
        } else if type == "team_totals" {
            group = .teamTotals
        } else if type == "moneyline" {
            group = .moneyline
        } else if type == "spreads" || type == "spread" {
            group = .spreads
        } else if type == "totals" || type == "total" {
            group = .totals
        } else if stat != nil || type.hasPrefix("player_") {
            group = .playerProps
        } else {
            group = .other
        }

        if group == .playerProps || group == .teamTotals {
            let label = market.groupItemTitle.flatMap { $0.isEmpty ? nil : $0 } ?? market.question
            let participantLabel = label.contains(":") ? label : market.question
            participant = participantLabel.range(of: ":").map { String(participantLabel[..<$0.lowerBound]).trimmingCharacters(in: .whitespaces) }
                .flatMap { $0.isEmpty ? nil : $0 }
        } else if [.spreads, .mapHandicap, .mapRoundHandicap].contains(group), market.yesOutcome != nil {
            // A one-team Yes/No handicap is not an alternate line for the opposing team.
            let label = market.groupItemTitle ?? market.question
            participant = Self.handicapParticipant(label)
        } else {
            participant = nil
        }
        mapNumber = group.isPerMap ? MarketGroupClassifier.mapNumber(for: market) : nil
        statisticIdentity = stat ?? (group == .playerProps ? type : "")
        // An unidentified map or one-sided participant must not be merged by guessing.
        unidentifiedContract = (group.isPerMap && mapNumber == nil)
            || ([.playerProps, .teamTotals].contains(group) && participant == nil)
            || ([.spreads, .mapHandicap, .mapRoundHandicap].contains(group) && market.yesOutcome != nil && participant == nil)
            ? market.id : nil
    }

    public var hasSelectableLine: Bool {
        line != nil && [.spreads, .totals, .teamTotals, .playerProps, .mapHandicap, .mapTotals, .mapRoundHandicap].contains(group)
    }

    public var lineGroupID: String {
        // Length-prefix parts so an actual name containing "|" cannot collide with another key.
        [group.rawValue, mapNumber.map(String.init) ?? "series", period.id,
         statisticIdentity, participant?.lowercased() ?? "", unidentifiedContract ?? ""]
            .map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }

    private static func handicapParticipant(_ label: String) -> String? {
        var name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = name.range(of: #"\s+[+-]\d+(?:\.\d+)?(?:\s.*)?$"#, options: .regularExpression) {
            name = String(name[..<range.lowerBound])
        } else if let colon = name.range(of: ":") {
            name = String(name[..<colon.lowerBound])
        }
        guard !name.isEmpty, !name.lowercased().hasPrefix("map "), !name.contains("?") else { return nil }
        return name
    }

    private static let statistics: [String: String] = [
        "points": "Points", "rebounds": "Rebounds", "assists": "Assists", "threes": "Three-pointers",
        "blocks": "Blocks", "steals": "Steals", "points_rebounds_assists": "Points + rebounds + assists",
        "points_rebounds": "Points + rebounds", "points_assists": "Points + assists", "rebounds_assists": "Rebounds + assists",
        "passing_yards": "Passing yards", "rushing_yards": "Rushing yards", "receiving_yards": "Receiving yards",
        "receptions": "Receptions", "passing_touchdowns": "Passing touchdowns", "touchdowns": "Touchdowns",
        "anytime_touchdown": "Anytime touchdown", "rushing_receiving_yards": "Rushing + receiving yards",
        "hits": "Hits", "home_runs": "Home runs", "rbis": "Runs batted in", "total_bases": "Total bases",
        "strikeouts": "Strikeouts", "pitcher_strikeouts": "Pitcher strikeouts", "runs": "Runs",
        "shots": "Shots", "shots_on_target": "Shots on target", "goals": "Goals", "saves": "Saves"
    ]

    private static func splitPeriod(_ source: String) -> (period: SportsMarketPeriod, type: String) {
        let prefixes: [(String, String, String, Int)] = [
            ("first_half_", "half1", "First half", 10), ("second_half_", "half2", "Second half", 11),
            ("q1_", "q1", "First quarter", 20), ("q2_", "q2", "Second quarter", 21),
            ("q3_", "q3", "Third quarter", 22), ("q4_", "q4", "Fourth quarter", 23),
            ("first_period_", "period1", "First period", 30), ("second_period_", "period2", "Second period", 31),
            ("third_period_", "period3", "Third period", 32),
            ("first_five_innings_", "innings5", "First five innings", 40)
        ]
        for (prefix, id, title, order) in prefixes where source.hasPrefix(prefix) {
            return (.init(id: id, title: title, order: order), String(source.dropFirst(prefix.count)))
        }
        return (.fullGame, source)
    }
}
