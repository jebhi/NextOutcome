import Foundation

/// Resolve the two actual competitors before applying any league branding.
/// League catalogue order never identifies the participants of a market.
public enum SportsMatchParticipants {
    /// Actual matchup identity without requiring a directory/network fetch. Titles establish
    /// competitors, not trade sides: outcomes must still be matched by their own identity.
    public static func identifiedTeams(for event: Event, result: GameResult? = nil) -> [GameTeam] {
        let supplied = (result ?? event.initialResult)?.teams ?? []
        if supplied.count > 2 { return [] }
        if supplied.count == 2 {
            guard distinct(supplied).count == 2, supplied.allSatisfy({ isParticipantName($0.name) }) else { return [] }
            if let home = supplied.first(where: { $0.ordering == "home" }),
               let away = supplied.first(where: { $0.ordering == "away" }) { return [home, away] }
        }
        if let names = matchupNames(in: event.title) {
            let homeIndex = names.firstIndex { SportsTeamMatcher.match(label: $0, teams: supplied)?.ordering == "home" }
                ?? names.firstIndex { SportsTeamMatcher.match(label: $0, teams: supplied)?.ordering == "away" }.map { 1 - $0 }
                ?? 0
            return names.enumerated().map { index, name in
                let metadata = SportsTeamMatcher.match(label: name, teams: supplied)
                return GameTeam(name: metadata?.name ?? name, abbreviation: metadata?.abbreviation,
                                logoURL: metadata?.logoURL, colorHex: metadata?.colorHex,
                                ordering: index == homeIndex ? "home" : "away", record: metadata?.record,
                                id: metadata?.id, league: metadata?.league, alias: metadata?.alias)
            }
        }
        // A feed game ID establishes that this is a game, not a two-contender future.
        guard event.gameID?.isEmpty == false else { return [] }
        let fullMoneylines = event.markets.filter {
            $0.sportsMarketType?.lowercased() == "moneyline"
                && SportsMarketDescriptor(market: $0).period == .fullGame
        }
        let names: [String]
        if fullMoneylines.count == 1 {
            names = fullMoneylines[0].outcomes.map(\.title).filter { !isDraw($0) }
        } else {
            names = fullMoneylines.compactMap(\.groupItemTitle).filter { !isDraw($0) }
        }
        guard names.count == 2, names.allSatisfy(isParticipantName), names[0].caseInsensitiveCompare(names[1]) != .orderedSame else { return [] }
        return names.enumerated().map { index, name in
            GameTeam(name: name, abbreviation: nil, logoURL: nil, colorHex: nil, ordering: index == 0 ? "home" : "away")
        }
    }

    public static func outcome(for team: GameTeam, in market: Market) -> Outcome? {
        let matches = market.outcomes.filter {
            SportsTeamMatcher.match(label: $0.title, teams: [team]) != nil
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func matchupNames(in title: String) -> [String]? {
        var body = title.components(separatedBy: ": ").last ?? title
        if let suffix = body.range(of: #"\s*\(BO\d+\)(?:\s+-\s+.*)?$"#, options: [.regularExpression, .caseInsensitive]) {
            body = String(body[..<suffix.lowerBound])
        }
        for separator in [" vs. ", " vs ", " versus ", " v ", " @ "] {
            if let split = body.range(of: separator, options: .caseInsensitive) {
                let names = [String(body[..<split.lowerBound]), String(body[split.upperBound...])]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard names.allSatisfy(isParticipantName), names[0].caseInsensitiveCompare(names[1]) != .orderedSame else { return nil }
                return names
            }
        }
        return nil
    }
    private static func isParticipantName(_ name: String) -> Bool {
        !name.isEmpty && !["yes", "no", "up", "down", "over", "under", "tbd", "team a", "team b"].contains(name.lowercased())
    }

    public static func teams(for event: Event, directory: [GameTeam]) -> [GameTeam] {
        let supplied = event.initialResult?.teams ?? []
        if !supplied.isEmpty {
            guard supplied.count == 2 else { return [] }
            return distinct(supplied.compactMap { team in
                // Explicit official IDs are authoritative; a missing ID cannot select a namesake.
                SportsTeamMatcher.match(label: team.abbreviation ?? team.name, id: team.id, league: team.league, teams: directory)
                    ?? (team.id == nil ? SportsTeamMatcher.match(label: team.name, league: team.league, teams: directory) : nil)
            })
        }
        let moneylines = event.markets.filter { $0.sportsMarketType?.lowercased() == "moneyline" }
        if (2...3).contains(moneylines.count) {
            let names = moneylines.compactMap(\.groupItemTitle).filter { !isDraw($0) }
            if names.count == 2, let matched = matched(names, directory: directory) { return matched }
        }
        // Team-named binary markets (including esports) are also an explicit matchup.
        if event.markets.count == 1, let market = event.markets.first {
            let names = market.outcomes.map(\.title).filter { !isDraw($0) }
            if names.count == 2, !names.contains(where: { ["yes", "no", "up", "down"].contains($0.lowercased()) }),
               let matched = matched(names, directory: directory) { return matched }
        }
        // Only split an explicit versus title; never search a league for a vague substring.
        let title = event.title.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? event.title
        for separator in [" vs. ", " vs ", " versus ", " v ", " @ "] {
            if let split = title.range(of: separator, options: .caseInsensitive) {
                let names = [String(title[..<split.lowerBound]), String(title[split.upperBound...])].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                if let matched = matched(names, directory: directory) { return matched }
            }
        }
        return []
    }
    private static func matched(_ names: [String], directory: [GameTeam]) -> [GameTeam]? {
        let teams = names.compactMap { SportsTeamMatcher.match(label: $0, teams: directory) }
        let result = distinct(teams)
        return result.count == 2 ? result : nil
    }
    private static func distinct(_ teams: [GameTeam]) -> [GameTeam] {
        guard teams.count == 2 else { return [] }
        let identities = teams.map { "\($0.league ?? ""):\($0.id ?? $0.name.lowercased())" }
        return identities[0] != identities[1] ? teams : []
    }
    private static func isDraw(_ name: String) -> Bool {
        ["draw", "tie"].contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}
