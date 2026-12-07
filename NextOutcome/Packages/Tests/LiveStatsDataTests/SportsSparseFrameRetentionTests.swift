import XCTest
import LiveStatsDomain
@testable import LiveStatsData

final class SportsSparseFrameRetentionTests: XCTestCase {
    func testScoreOnlyFrameRetainsPreviouslySuppliedDetailedData() throws {
        let previous = MatchState(gameID: "test", league: "nba", home: .init(metrics: ["rebounds": 20]),
                                  playerStatistics: [.init(id: "p", name: "Test player", values: ["points": 0])])
        let data = #"{"metadataGameId":"test","leagueAbbreviation":"nba","score":"120-118","live":true}"#.data(using: .utf8)!
        let next = try XCTUnwrap(try JSONDecoder().decode(SportsFrameDTO.self, from: data).toMatchState(previous: previous))
        XCTAssertEqual(next.home.value(for: "rebounds"), 20)
        XCTAssertEqual(next.playerStatistics, previous.playerStatistics)
        XCTAssertEqual(next.sportKind, .basketball)
        XCTAssertEqual(next.home.goals, 120)
    }
}
