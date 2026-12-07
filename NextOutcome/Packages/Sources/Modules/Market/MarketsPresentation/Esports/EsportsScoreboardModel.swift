import Foundation
import MarketsDomain

/// Foundation production model: confirmed map results, supplied scores, and deterministic sweeps only.
enum EsportsScoreboardBuilder {
    enum Side: Equatable { case home, away }
    enum MapState: Equatable {
        case won(Side)
        case inProgress(home: Int, away: Int)
        case completed(home: Int, away: Int)
        case unknown
        case unplayed
        case void
    }
    struct MapColumn: Equatable, Identifiable {
        let number: Int
        let state: MapState
        var id: Int { number }
    }
    struct TeamRow: Equatable {
        let name: String
        let logoURL: URL?
        let colorHex: String?
        let mapsWon: Int?
    }
    struct Model: Equatable {
        let home: TeamRow
        let away: TeamRow
        let columns: [MapColumn]
        let seriesLine: String?
    }

    static func build(event: Event, result: GameResult?, league: EsportsLeague? = nil, mapResults: [Int: GameResult] = [:]) -> Model {
        let info = EsportsMatchInfo(event: event, result: result, league: league)
        let participants = SportsMatchParticipants.identifiedTeams(for: event, result: result)
        let score = EsportsSeriesScore.parse(result: result)
        let progress = EsportsMatchProgress.parse(result?.period)
        let home = TeamRow(name: info.home.name, logoURL: info.home.logoURL,
                           colorHex: info.home.colorHex, mapsWon: score?.seriesScore?.home)
        let away = TeamRow(name: info.away.name, logoURL: info.away.logoURL,
                           colorHex: info.away.colorHex, mapsWon: score?.seriesScore?.away)
        let mapMarkets = event.markets.filter { SportsMarketDescriptor(market: $0).group == .mapWinner }
        let byMap = Dictionary(grouping: mapMarkets.compactMap { market in
            MarketGroupClassifier.mapNumber(for: market).map { (number: $0, market: market) }
        }, by: \.number)
        let total = max(progress?.totalMaps ?? score?.bestOf ?? byMap.keys.max() ?? 1, 1)
        let series = score?.seriesScore
        let completed = (series?.home ?? 0) + (series?.away ?? 0)
        let decided = series.map { max($0.home, $0.away) > (score?.bestOf ?? total) / 2 } ?? false
        let columns = (1...total).map { number -> MapColumn in
            let confirmed = (byMap[number] ?? []).compactMap { entry in
                settledWinner(of: entry.market, participants: participants)
            }
            let state: MapState
            if let mapResult = mapResults[number], let supplied = EsportsSeriesScore.parse(result: mapResult),
               let pair = supplied.mapScore ?? supplied.seriesScore {
                if mapResult.ended { state = .completed(home: pair.home, away: pair.away) }
                else if mapResult.live { state = .inProgress(home: pair.home, away: pair.away) }
                else { state = .unplayed }
            } else if let winner = confirmed.first, confirmed.allSatisfy({ $0 == winner }) {
                state = .won(winner)
            } else if number == progress?.currentMap, result?.live == true, result?.ended != true,
                      let map = score?.mapScore {
                state = .inProgress(home: map.home, away: map.away)
            } else if number <= completed {
                // Mixed 1–1/2–1 series scores never establish historical map order.
                if let series, series.away == 0 { state = .won(.home) }
                else if let series, series.home == 0 { state = .won(.away) }
                else { state = .unknown }
            } else {
                state = decided ? .void : .unplayed
            }
            return MapColumn(number: number, state: state)
        }
        let line = series.map { pair in
            let text = "\(pair.home) – \(pair.away)"
            return score?.format.map { "\(text) · \($0)" } ?? text
        }
        return Model(home: home, away: away, columns: columns, seriesLine: line)
    }

    private static func settledWinner(of market: Market, participants: [GameTeam]) -> Side? {
        guard let winner = market.confirmedWinningOutcome else { return nil }
        guard let team = SportsTeamMatcher.match(label: winner.title, teams: participants) else { return nil }
        switch team.ordering {
        case "home": return .home
        case "away": return .away
        default: return nil
        }
    }
}
