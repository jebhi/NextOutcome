import Foundation
import MarketsDomain

/// Match identity and full-series chance. Display order never substitutes for outcome identity.
struct EsportsMatchInfo {
    struct Team {
        let name: String
        let logoURL: URL?
        let colorHex: String?
        let outcome: Outcome?
        var price: Decimal? { outcome?.price }
        let seriesScore: Int?
    }
    let home: Team
    let away: Team
    let title: EsportsCatalog.MatchTitle?
    let league: EsportsLeague?
    let moneyline: Market?

    init(event: Event, result: GameResult?, league: EsportsLeague? = nil) {
        let title = EsportsCatalog.matchTitle(from: event.title)
        self.title = title
        self.league = league
        let participants = SportsMatchParticipants.identifiedTeams(for: event, result: result)
        let homeTeam = participants.first { $0.ordering == "home" }
        let awayTeam = participants.first { $0.ordering == "away" }
        let candidates = event.markets.filter { market in
            let descriptor = SportsMarketDescriptor(market: market)
            guard descriptor.group == .moneyline, descriptor.period == .fullGame,
                  market.outcomes.count == 2, let homeTeam, let awayTeam,
                  let home = SportsMatchParticipants.outcome(for: homeTeam, in: market),
                  let away = SportsMatchParticipants.outcome(for: awayTeam, in: market) else { return false }
            return home.id != away.id
        }.sorted {
            let a = $0.isActive && !$0.isResolved, b = $1.isActive && !$1.isResolved
            if a != b { return a }
            if $0.volume != $1.volume { return $0.volume > $1.volume }
            return $0.id < $1.id
        }
        let moneyline = candidates.first
        self.moneyline = moneyline
        let score = EsportsSeriesScore.parse(result: result)?.seriesScore
        home = Team(name: homeTeam?.name ?? title?.homeTeam ?? "TBD", logoURL: homeTeam?.logoURL,
                    colorHex: homeTeam?.colorHex,
                    outcome: homeTeam.flatMap { team in moneyline.flatMap { SportsMatchParticipants.outcome(for: team, in: $0) } },
                    seriesScore: score?.home)
        away = Team(name: awayTeam?.name ?? title?.awayTeam ?? "TBD", logoURL: awayTeam?.logoURL,
                    colorHex: awayTeam?.colorHex,
                    outcome: awayTeam.flatMap { team in moneyline.flatMap { SportsMatchParticipants.outcome(for: team, in: $0) } },
                    seriesScore: score?.away)
    }

    func previewRow(for team: Team) -> EventQuotePreviewRow? {
        guard let moneyline, let outcome = team.outcome else { return nil }
        return EventQuotePreviewRow(market: moneyline, outcome: outcome)
    }
}
