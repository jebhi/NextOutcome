import Foundation

/// Match only official identities or exact normalized names/abbreviations. Never guess by substring.
public enum SportsTeamMatcher {
    /// Gamma's NBA /teams catalogue uses nicknames for both `name` and `alias` ("Hawks"),
    /// while futures/prop markets use official full names ("Atlanta Hawks").
    public static let nbaFullNamesByAbbreviation: [String: String] = [
        "atl": "Atlanta Hawks", "bkn": "Brooklyn Nets", "bos": "Boston Celtics",
        "cha": "Charlotte Hornets", "chi": "Chicago Bulls", "cle": "Cleveland Cavaliers",
        "dal": "Dallas Mavericks", "den": "Denver Nuggets", "det": "Detroit Pistons",
        "gsw": "Golden State Warriors", "hou": "Houston Rockets", "ind": "Indiana Pacers",
        "lac": "Los Angeles Clippers", "lal": "Los Angeles Lakers", "mem": "Memphis Grizzlies",
        "mia": "Miami Heat", "mil": "Milwaukee Bucks", "min": "Minnesota Timberwolves",
        "nop": "New Orleans Pelicans", "nyk": "New York Knicks", "okc": "Oklahoma City Thunder",
        "orl": "Orlando Magic", "phi": "Philadelphia 76ers", "phx": "Phoenix Suns",
        "por": "Portland Trail Blazers", "sac": "Sacramento Kings", "sas": "San Antonio Spurs",
        "tor": "Toronto Raptors", "uta": "Utah Jazz", "was": "Washington Wizards"
    ]

    private static let nbaAbbreviationByNormalizedFullName: [String: String] = {
        var map: [String: String] = [:]
        for (abbr, fullName) in nbaFullNamesByAbbreviation {
            map[normalized(fullName)] = abbr
        }
        map[normalized("LA Clippers")] = "lac"
        map[normalized("LA Lakers")] = "lal"
        return map
    }()

    public static func match(label: String, id: String? = nil, league: String? = nil, teams: [GameTeam]) -> GameTeam? {
        let scoped: [GameTeam]
        if let league {
            let exactLeague = teams.filter { $0.league.map(normalized) == normalized(league) }
            if !exactLeague.isEmpty {
                scoped = exactLeague
            } else {
                let untagged = teams.filter { $0.league == nil }
                if !untagged.isEmpty {
                    scoped = untagged
                } else {
                    // Broad sport labels (e.g. "basketball") should not wipe out an already-scoped single-league directory (e.g. "nba").
                    let distinctLeagues = Set(teams.compactMap { $0.league.map(normalized) })
                    scoped = distinctLeagues.count == 1 ? teams : []
                }
            }
        } else { scoped = teams }
        if let id {
            let identified = scoped.filter { $0.id == id }
            return identified.count == 1 ? identified[0] : nil
        }
        let key = normalized(label)
        guard !key.isEmpty else { return nil }
        let abbreviated = scoped.filter { $0.abbreviation.map(normalized) == key }
        if abbreviated.count == 1 { return abbreviated[0] }
        if !abbreviated.isEmpty { return nil }
        let named = scoped.filter { normalized($0.name) == key || $0.alias.map(normalized) == key }
        if !named.isEmpty { return named.count == 1 ? named[0] : nil }
        let fullNames = scoped.filter { team in
            guard let alias = team.alias else { return false }
            return normalized("\(alias) \(team.name)") == key
        }
        if !fullNames.isEmpty { return fullNames.count == 1 ? fullNames[0] : nil }
        if let nbaAbbr = nbaAbbreviationByNormalizedFullName[key] {
            let nbaMatches = scoped.filter { team in
                let isNBA = team.league.map(normalized) == "nba" || league.map(normalized) == "nba"
                return isNBA && team.abbreviation.map(normalized) == nbaAbbr
            }
            if nbaMatches.count == 1 { return nbaMatches[0] }
        }
        return nil
    }
    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined().lowercased()
    }
}
