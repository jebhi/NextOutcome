import XCTest
import LiveStatsDomain

final class SportKindTests: XCTestCase {
    func testLeagueIdentityIsTrimmedAndDoesNotDefaultToSoccer() {
        XCTAssertEqual(SportKind(league: " NBA "), .basketball)
        XCTAssertEqual(SportKind(league: "NFL"), .football)
        XCTAssertEqual(SportKind(league: "League-of-Legends"), .leagueOfLegends)
        XCTAssertEqual(SportKind(league: "future-league"), .unknown)
    }
    func testMetricLabelsFollowTheSport() {
        XCTAssertTrue(SportKind.basketball.metrics.contains { $0.id == "rebounds" })
        XCTAssertFalse(SportKind.basketball.metrics.contains { $0.id == "corners" })
        XCTAssertTrue(SportKind.football.metrics.contains { $0.id == "passing_yards" })
        XCTAssertTrue(SportKind.baseball.metrics.contains { $0.id == "hits" })
        XCTAssertTrue(SportKind.leagueOfLegends.metrics.contains { $0.id == "gold" })
    }
    func testDotaMetricsDoNotBorrowLeagueOfLegendsObjectives() {
        XCTAssertFalse(SportKind.dota.metrics.contains { ["drakes", "barons"].contains($0.id) })
        XCTAssertTrue(SportKind.dota.metrics.contains { $0.id == "roshans" })
        XCTAssertTrue(SportKind.leagueOfLegends.metrics.contains { $0.id == "barons" })
    }
    func testUnknownStatisticsAreNotRenderedAsZero() {
        let stats = MatchState.TeamStats(metrics: ["rebounds": 0])
        XCTAssertEqual(stats.value(for: "rebounds"), 0)
        XCTAssertNil(stats.value(for: "assists"))
    }
    func testSparseLiveStateKeepsSeedDetailsButNeverOverwritesTheCurrentScore() {
        let seed = MatchState(gameID: "game", home: .init(goals: 1, shotsOn: 0, metrics: ["rebounds": 20]),
                              playerStatistics: [.init(id: "p", name: "Test player", values: ["points": 0])])
        let live = MatchState(gameID: "game", home: .init(goals: 2, metrics: ["rebounds": 21]))
        let merged = live.preservingMissingDetails(from: seed)
        XCTAssertEqual(merged.home.goals, 2)
        XCTAssertEqual(merged.home.shotsOn, 0)
        XCTAssertEqual(merged.home.metrics["rebounds"], 21)
        XCTAssertEqual(merged.playerStatistics, seed.playerStatistics)
    }

}
