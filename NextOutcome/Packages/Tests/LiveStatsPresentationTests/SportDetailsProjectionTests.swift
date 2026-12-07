import XCTest
import LiveStatsDomain
@testable import LiveStatsPresentation

final class SportDetailsProjectionTests: XCTestCase {
    func testPeriodTableTransposesIntoTeamRowsAndPeriodColumns() {
        let match = MatchState(gameID: "g", league: "nba", homeTeam: "Home", awayTeam: "Away", periodScores: [
            .init(id: "Q1", home: 0, away: 12), .init(id: "Q2", home: 10, away: nil), .init(id: "OT", home: nil, away: 0)
        ])
        let table = SportDetailsProjection.periodScores(match: match, kind: .basketball)
        XCTAssertEqual(table?.columns.map(\.id), ["Q1", "Q2", "OT"])
        XCTAssertEqual(table?.columns.map(\.title), ["First quarter", "Second quarter", "Overtime"])
        XCTAssertEqual(table?.rows.map(\.name), ["Home", "Away"])
        XCTAssertEqual(table?.rows.first?.values, [0, 10, nil])
        XCTAssertEqual(table?.rows.last?.values, [12, nil, 0])
    }
    func testAggregateValuesAreNotRelabelledAsPeriodValues() {
        let match = MatchState(gameID: "g", league: "nba", home: .init(metrics: ["points": 25, "rebounds": 0]),
                               away: .init(metrics: ["points": 20]))
        XCTAssertNil(SportDetailsProjection.periodScores(match: match, kind: .basketball))
        let aggregate = SportDetailsProjection.aggregate(match: match, kind: .basketball)
        XCTAssertEqual(aggregate?.columns.map(\.id), ["points", "rebounds"])
        XCTAssertEqual(aggregate?.rows.first?.values, [25, 0])
        XCTAssertEqual(aggregate?.rows.last?.values, [20, nil])
    }
    func testDotaDoesNotBorrowLoLOnlyMetricsOrInventRoundHistory() {
        let match = MatchState(gameID: "g", league: "dota2", home: .init(metrics: ["kills": 0, "drakes": 3, "barons": 1]),
                               away: .init(metrics: ["kills": 5, "drakes": 2]))
        XCTAssertEqual(SportDetailsProjection.aggregate(match: match, kind: .dota)?.columns.map(\.id), ["kills"])
        XCTAssertNil(SportDetailsProjection.periodScores(match: match, kind: .dota))
        XCTAssertNil(match.lineups)
        XCTAssertNil(match.playerStatistics)
    }
    func testMissingDetailsStayUnavailableAndNegativeValuesAreNotZero() {
        XCTAssertNil(SportDetailsProjection.aggregate(match: nil, kind: .soccer))
        let match = MatchState(gameID: "g", home: .init(metrics: ["points": -1]), periodScores: [.init(id: "Q1", home: -1, away: 0)])
        XCTAssertNil(SportDetailsProjection.aggregate(match: match, kind: .basketball))
        let table = SportDetailsProjection.periodScores(match: match, kind: .basketball)
        XCTAssertEqual(table?.rows.first?.values, [nil])
        XCTAssertEqual(table?.rows.last?.values, [0])
    }
}
