import Foundation
import MarketsDomain
import LiveStatsDomain

/// Header identity shared by the main and Chat pages. Scores and outcomes have separate orders.
struct SportsMatchHeaderModel {
    struct Participant {
        let name: String
        let abbreviation: String?
        let logoURL: URL?
        let record: String?
        let score: Int?
        let chance: Decimal?
    }
    let title: String
    let home: Participant
    let away: Participant
    let status: String
    let detail: String?
    let isLive: Bool
    let startsAt: Date?
    let goals: [MatchState.MatchEvent]

    init?(event: Event, result: GameResult?, match: MatchState?, directory: [GameTeam] = []) {
        let teams = SportsMatchParticipants.identifiedTeams(for: event, result: result)
        guard let home = teams.first(where: { $0.ordering == "home" }),
              let away = teams.first(where: { $0.ordering == "away" }) else { return nil }
        title = event.title
        startsAt = event.gameStartTime
        goals = (match?.events ?? []).filter { $0.kind == .goal }.sorted { $0.minute < $1.minute }
        isLive = match?.isLive == true && match?.ended != true
        let hasScore = isLive || match?.ended == true || result?.live == true || result?.ended == true
        let score: EsportsScorePair?
        if let raw = match?.rawScore, raw.contains("|") {
            score = hasScore ? EsportsSeriesScore.parse(raw)?.seriesScore : nil
        } else if let pair = MatchState.parseScore(match?.rawScore), hasScore {
            score = EsportsScorePair(home: pair.home, away: pair.away)
        } else {
            score = nil
        }
        let fullMoneylines = event.markets.filter {
            let descriptor = SportsMarketDescriptor(market: $0)
            return descriptor.group == .moneyline && descriptor.period == .fullGame
        }
        func chance(_ team: GameTeam) -> Decimal? {
            let matches = fullMoneylines.compactMap { market -> Decimal? in
                if let outcome = SportsMatchParticipants.outcome(for: team, in: market) { return outcome.price }
                if SportsTeamMatcher.match(label: market.groupItemTitle ?? "", teams: [team]) != nil { return market.yesOutcome?.price }
                return nil
            }
            return matches.count == 1 ? matches[0] : nil
        }
        let homeMetadata = SportsTeamMatcher.match(label: home.abbreviation ?? home.name, id: home.id, league: home.league, teams: directory)
        let awayMetadata = SportsTeamMatcher.match(label: away.abbreviation ?? away.name, id: away.id, league: away.league, teams: directory)
        self.home = Participant(name: home.name, abbreviation: home.abbreviation ?? homeMetadata?.abbreviation, logoURL: home.logoURL ?? homeMetadata?.logoURL,
                                record: home.record ?? homeMetadata?.record, score: score?.home, chance: chance(home))
        self.away = Participant(name: away.name, abbreviation: away.abbreviation ?? awayMetadata?.abbreviation, logoURL: away.logoURL ?? awayMetadata?.logoURL,
                                record: away.record ?? awayMetadata?.record, score: score?.away, chance: chance(away))
        status = match?.displayStatus ?? "Scheduled"
        if isLive, let progress = EsportsMatchProgress.parse(match?.period) {
            detail = ["Map \(progress.currentMap) of \(progress.totalMaps)", match?.elapsed].compactMap { $0 }.joined(separator: " · ")
        } else if isLive {
            let period = match?.period.map { (match?.sportKind ?? .unknown).periodTitle($0) }
            detail = [period, match?.elapsed].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            detail = nil
        }
    }
}
