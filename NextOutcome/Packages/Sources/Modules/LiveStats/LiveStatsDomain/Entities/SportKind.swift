import Foundation

/// League identity determines clocks, metrics and the detailed-information layout.
public enum SportKind: String, Sendable, CaseIterable {
    case soccer, football, basketball, baseball, leagueOfLegends, counterStrike, valorant, dota
    case hockey, tennis, cricket, combat, unknown

    public init(league: String?) {
        let key = (league ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
        switch key {
        case "soccer", "epl", "ucl", "uel", "mls", "laliga", "bundesliga", "seriea", "ligue1", "fifwc", "fif", "fifa": self = .soccer
        case "football", "nfl", "cfb", "ncaaf", "cfl": self = .football
        case "basketball", "nba", "wnba", "ncaab", "cbb", "euroleague": self = .basketball
        case "baseball", "mlb", "kbo", "npb": self = .baseball
        case "lol", "leagueoflegends": self = .leagueOfLegends
        case "cs2", "csgo", "counterstrike": self = .counterStrike
        case "val", "valorant": self = .valorant
        case "dota", "dota2": self = .dota
        case "nhl", "hockey": self = .hockey
        case "tennis", "atp", "wta", "tabletennis": self = .tennis
        case "cricket", "ipl", "t20": self = .cricket
        case "ufc", "mma", "boxing": self = .combat
        default: self = .unknown
        }
    }

    public var title: String {
        switch self {
        case .soccer: "Soccer"
        case .football: "American football"
        case .basketball: "Basketball"
        case .baseball: "Baseball"
        case .leagueOfLegends: "League of Legends"
        case .counterStrike: "Counter-Strike"
        case .valorant: "Valorant"
        case .dota: "Dota 2"
        case .hockey: "Hockey"
        case .tennis: "Tennis"
        case .cricket: "Cricket"
        case .combat: "Combat sports"
        case .unknown: "Match information"
        }
    }

    public var clockTitle: String {
        switch self {
        case .baseball: "Inning"
        case .tennis: "Set"
        case .cricket: "Innings"
        case .leagueOfLegends, .counterStrike, .valorant, .dota: "Map"
        case .soccer: "Match time"
        default: "Game clock"
        }
    }

    public var isEsports: Bool { [.leagueOfLegends, .counterStrike, .valorant, .dota].contains(self) }

    public var metrics: [(id: String, title: String)] {
        switch self {
        case .soccer:
            [("shots_on", "Shots on target"), ("shots_off", "Shots off target"), ("corners", "Corners"),
             ("yellow_cards", "Yellow cards"), ("red_cards", "Red cards")]
        case .basketball:
            [("points", "Points"), ("rebounds", "Rebounds"), ("assists", "Assists"), ("blocks", "Blocks"),
             ("steals", "Steals"), ("three_pointers", "Three-pointers"), ("turnovers", "Turnovers")]
        case .football:
            [("passing_yards", "Passing yards"), ("rushing_yards", "Rushing yards"), ("total_yards", "Total yards"),
             ("first_downs", "First downs"), ("touchdowns", "Touchdowns"), ("turnovers", "Turnovers")]
        case .baseball:
            [("runs", "Runs"), ("hits", "Hits"), ("errors", "Errors"), ("strikeouts", "Strikeouts"), ("walks", "Walks")]
        case .leagueOfLegends:
            [("kills", "Kills"), ("gold", "Gold"), ("towers", "Towers"), ("drakes", "Drakes"), ("barons", "Barons")]
        case .dota:
            [("kills", "Kills"), ("gold", "Gold"), ("towers", "Towers"), ("roshans", "Roshan kills")]
        case .counterStrike, .valorant:
            [("rounds_won", "Rounds won"), ("kills", "Kills"), ("deaths", "Deaths"), ("assists", "Assists")]
        case .hockey:
            [("shots_on", "Shots on target"), ("power_plays", "Power plays"), ("penalty_minutes", "Penalty minutes")]
        case .tennis:
            [("aces", "Aces"), ("double_faults", "Double faults"), ("break_points", "Break points")]
        case .cricket:
            [("runs", "Runs"), ("wickets", "Wickets"), ("fours", "Fours"), ("sixes", "Sixes")]
        case .combat, .unknown: []
        }
    }

    public func periodTitle(_ raw: String) -> String {
        let key = raw.uppercased()
        if self == .soccer {
            switch key {
            case "1H": return "First half"
            case "2H": return "Second half"
            case "HT": return "Half-time"
            case "ET1": return "Extra time: first half"
            case "ET2": return "Extra time: second half"
            default: break
            }
        }
        if self == .basketball || self == .football {
            switch key {
            case "Q1", "1Q": return "First quarter"
            case "Q2", "2Q": return "Second quarter"
            case "Q3", "3Q": return "Third quarter"
            case "Q4", "4Q": return "Fourth quarter"
            default: break
            }
        }
        if key == "OT" { return "Overtime" }
        return raw
    }
}
