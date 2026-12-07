import XCTest
@testable import MarketsData

final class GameTeamColorDTOTests: XCTestCase {
    func testOfficialTeamFieldsSurviveMapping() throws {
        let json = ##"{"id":123,"name":"Heat","abbreviation":"mia","league":"nba","color":"#C02060"}"##
        let dto = try JSONDecoder().decode(GameTeamDTO.self, from: Data(json.utf8))
        let team = try XCTUnwrap(dto.toDomain())
        XCTAssertEqual(team.id, "123")
        XCTAssertEqual(team.league, "nba")
        XCTAssertEqual(team.abbreviation, "MIA")
        XCTAssertEqual(team.colorHex, "#C02060")
    }
    func testMissingOfficialColorRemainsMissingWithoutInventingATeamBrand() throws {
        let json = #"{"id":"123","name":"Example","league":"nba"}"#
        let team = try XCTUnwrap(JSONDecoder().decode(GameTeamDTO.self, from: Data(json.utf8)).toDomain())
        XCTAssertNil(team.colorHex)
    }
}
