import Foundation

/// Match only official identities or exact normalized names/abbreviations. Never guess by substring.
public enum SportsTeamMatcher {
    public static func match(label: String, id: String? = nil, league: String? = nil, teams: [GameTeam]) -> GameTeam? {
        let scoped: [GameTeam]
        if let league {
            let exactLeague = teams.filter { $0.league.map(normalized) == normalized(league) }
            scoped = exactLeague.isEmpty ? teams.filter { $0.league == nil } : exactLeague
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
        return fullNames.count == 1 ? fullNames[0] : nil
    }
    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined().lowercased()
    }
}
