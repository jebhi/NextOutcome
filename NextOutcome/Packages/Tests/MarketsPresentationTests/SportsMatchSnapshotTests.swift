import XCTest
import MarketsDomain
import LiveStatsDomain
@testable import MarketsPresentation

final class SportsMatchSnapshotTests: XCTestCase {
    private var teams: [GameTeam] {
        [.init(name: "Away", abbreviation: "AWY", logoURL: nil, colorHex: "#112233", ordering: "away"),
         .init(name: "Home", abbreviation: "HME", logoURL: nil, colorHex: "#445566", ordering: "home")]
    }
    func testRESTSeedAndSocketProjectBothCompositeScoresHomeFirstWithoutSwappingMetadata() {
        let seed = GameResult(eventID: "e", score: "3-9|0-1|Bo3", elapsed: "02:15", period: "2/3", live: true, ended: false,
                              teams: teams, scoreOrder: .listedTeams, status: "inprogress")
        let initial = SportsMatchSnapshot.initial(seed, gameID: "game")
        XCTAssertEqual(initial?.rawScore, "9-3|1-0|Bo3")
        let socket = MatchState(gameID: "game", rawScore: "10-4|1-0|Bo3", period: "2/3", isLive: true,
                                elapsed: "02:30", status: "inprogress", homeTeam: "HME", awayTeam: "AWY")
        let result = SportsMatchSnapshot.result(eventID: "e", seed: seed, live: socket)
        XCTAssertEqual(result.scoreOrder, .homeAway)
        XCTAssertEqual(EsportsSeriesScore.parse(result: result)?.mapScore, .init(home: 10, away: 4))
        XCTAssertEqual(result.homeTeam?.name, "Home")
        XCTAssertEqual(result.awayTeam?.name, "Away")
        XCTAssertEqual(result.homeTeam?.colorHex, "#445566")
        XCTAssertEqual(result.elapsed, "02:30")
        XCTAssertEqual(result.status, "inprogress")
    }
    func testSparseSnapshotsKeepAllRealDetailsAndExplicitZero() {
        let full = MatchState(gameID: "game", rawScore: "1-0", league: "nba", period: "Q1", isLive: true,
                              home: .init(goals: 1, metrics: ["rebounds": 5]), away: .init(goals: 0),
                              events: [.init(minute: 1, kind: .goal, home: true)],
                              lineups: .init(homeStarters: ["Player"]), commentary: [.init(minute: 1, text: "Real commentary")],
                              ballPositionPct: 0, elapsed: "02:15", status: "inprogress", homeTeam: "Home", awayTeam: "Away", turn: "Home",
                              playerStatistics: [.init(id: "p", name: "Player", values: ["points": 0])],
                              periodScores: [.init(id: "Q1", home: 0, away: nil)])
        let sparse = MatchState(gameID: "game", rawScore: "2-0", period: "Q1", isLive: true,
                                home: .init(goals: 2, metrics: ["rebounds": 0]))
        let merged = SportsMatchSnapshot.merge(sparse, previous: full)
        XCTAssertEqual(merged.home.metrics["rebounds"], 0)
        XCTAssertEqual(merged.rawScore, "2-0")
        XCTAssertEqual(merged.homeTeam, "Home")
        XCTAssertEqual(merged.elapsed, "02:15")
        XCTAssertEqual(merged.status, "inprogress")
        XCTAssertEqual(merged.turn, "Home")
        XCTAssertEqual(merged.events, full.events)
        XCTAssertEqual(merged.lineups, full.lineups)
        XCTAssertEqual(merged.commentary, full.commentary)
        XCTAssertEqual(merged.ballPositionPct, 0)
        XCTAssertEqual(merged.playerStatistics, full.playerStatistics)
        XCTAssertEqual(merged.periodScores, full.periodScores)
    }
    func testNewPeriodDropsOldClockButNotHistoricalDetails() {
        let previous = MatchState(gameID: "game", rawScore: "10-9", period: "Q1", clockMinute: 10, isLive: true,
                                  elapsed: "00:01", periodScores: [.init(id: "Q1", home: 10, away: 9)])
        let merged = SportsMatchSnapshot.merge(.init(gameID: "game", period: "Q2", isLive: true), previous: previous)
        XCTAssertNil(merged.elapsed)
        XCTAssertNil(merged.clockMinute)
        XCTAssertEqual(merged.periodScores, previous.periodScores)
        XCTAssertEqual(merged.rawScore, "10-9")
    }
    func testAnotherMatchCannotInheritThisMatchesDetails() {
        let previous = MatchState(gameID: "old", league: "lol", homeTeam: "Old Home")
        let next = SportsMatchSnapshot.merge(.init(gameID: "new"), previous: previous)
        XCTAssertNil(next.homeTeam)
        XCTAssertNil(next.league)
    }
    func testHeaderDoesNotInventPregameZeroScoreOrChanceFromMapContract() {
        let map = Market(id: "map", question: "Map 1 winner", slug: "map", outcomes: [.init(id: "h", title: "Home", price: 0.99), .init(id: "a", title: "Away", price: 0.01)],
                         volume: 0, liquidity: 0, endDate: nil, isResolved: false, imageURL: nil, sportsMarketType: "child_moneyline")
        let event = Event(id: "e", title: "Home vs Away", slug: "lol-home-away", markets: [map], volume: 0, imageURL: nil)
        let model = SportsMatchHeaderModel(event: event, result: nil, match: .init(gameID: "g", rawScore: "0-0"))
        XCTAssertNil(model?.home.score)
        XCTAssertNil(model?.away.score)
        XCTAssertNil(model?.home.chance)
        XCTAssertNil(model?.away.chance)
        XCTAssertEqual(model?.home.name, "Home")
        XCTAssertEqual(model?.status, "Scheduled")
    }
    func testHeaderKeepsOnlyReportedGoalsInChronologicalOrder() {
        let event = Event(id: "e", title: "Home vs Away", slug: "soccer-home-away", markets: [], volume: 0, imageURL: nil)
        let match = MatchState(gameID: "g", rawScore: "1-1", isLive: true, events: [
            .init(minute: 72, kind: .goal, home: false),
            .init(minute: 20, kind: .yellowCard, home: true),
            .init(minute: 34, kind: .goal, home: true)
        ])
        let model = SportsMatchHeaderModel(event: event, result: nil, match: match)
        XCTAssertEqual(model?.goals.map(\.minute), [34, 72])
        XCTAssertEqual(model?.goals.map(\.home), [true, false])
        XCTAssertEqual(model?.home.score, 1)
        XCTAssertEqual(model?.away.score, 1)
        XCTAssertEqual(SportsMatchHeaderModel(event: event, result: nil, match: nil)?.goals, [])
    }
    func testOnlyIdentifiableMatchesGetSharedStructureAndBroadcastRequiresAWatchURL() {
        let future = Event(id: "e", title: "LCK Winner", slug: "lol-winner", markets: [], volume: 0, imageURL: nil,
                           tags: [.init(id: "64", label: "Esports", slug: "esports")])
        XCTAssertFalse(EventSportsIdentity.isMatch(future))
        XCTAssertNil(SportsBroadcast.url(from: "https://www.hltv.org/matches/123"))
        XCTAssertNil(SportsBroadcast.url(from: "https://www.espn.com/nba"))
        XCTAssertNil(SportsBroadcast.url(from: "https://twitch.tv.evil.example/channel"))
        XCTAssertNil(SportsBroadcast.url(from: "https://twitch.tv"))
        XCTAssertEqual(SportsBroadcast.url(from: "https://kick.com/eslcs")?.host, "kick.com")
        XCTAssertEqual(SportsBroadcast.url(from: "https://www.youtube.com/watch?v=actual-video")?.host, "www.youtube.com")
    }
}
