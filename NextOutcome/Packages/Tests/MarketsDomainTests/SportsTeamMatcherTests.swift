import XCTest
@testable import MarketsDomain

final class SportsTeamMatcherTests: XCTestCase {
    private func team(_ name: String, abbreviation: String, id: String, league: String) -> GameTeam {
        GameTeam(name: name, abbreviation: abbreviation, logoURL: nil, colorHex: "#C02060", ordering: "", id: id, league: league)
    }
    func testSameNameAcrossLeaguesRequiresTheCorrectLeague() {
        let teams = [team("United", abbreviation: "UTD", id: "1", league: "a"),
                     team("United", abbreviation: "UTD", id: "2", league: "b")]
        XCTAssertNil(SportsTeamMatcher.match(label: "United", teams: teams))
        XCTAssertEqual(SportsTeamMatcher.match(label: "United", league: "b", teams: teams)?.id, "2")
        XCTAssertEqual(SportsTeamMatcher.match(label: "utd", league: "A", teams: teams)?.id, "1")
    }
    func testOfficialIDDoesNotFallBackToADifferentTeamWithTheSameName() {
        let teams = [team("United", abbreviation: "UTD", id: "1", league: "a")]
        XCTAssertNil(SportsTeamMatcher.match(label: "United", id: "missing", league: "a", teams: teams))
        XCTAssertEqual(SportsTeamMatcher.match(label: "unrelated label", id: "1", league: "a", teams: teams)?.id, "1")
    }
    func testExactAbbreviationMatchesButSubstringDoesNotGuessABrand() {
        let teams = [team("Manchester United", abbreviation: "MUN", id: "1", league: "epl"),
                     team("Manchester City", abbreviation: "MCI", id: "2", league: "epl")]
        XCTAssertEqual(SportsTeamMatcher.match(label: "mun", league: "epl", teams: teams)?.id, "1")
        XCTAssertNil(SportsTeamMatcher.match(label: "Manchester", league: "epl", teams: teams))
        XCTAssertNil(SportsTeamMatcher.match(label: "United to win", league: "epl", teams: teams))
    }
    func testCaseAndDiacriticsDoNotBreakAnOtherwiseExactName() {
        let teams = [team("Atlético", abbreviation: "ATL", id: "1", league: "lal")]
        XCTAssertEqual(SportsTeamMatcher.match(label: "atletico", league: "lal", teams: teams)?.id, "1")
    }
    func testCapturedGammaAliasMatchesTheOfficialClubWithoutSubstringGuessing() {
        let arsenal = GameTeam(name: "Arsenal FC", abbreviation: "ARS", logoURL: nil,
                               colorHex: "#c02140", ordering: "", id: "100005", league: "epl", alias: "Arsenal")
        XCTAssertEqual(SportsTeamMatcher.match(label: "arsenal", teams: [arsenal])?.id, "100005")
        XCTAssertEqual(SportsTeamMatcher.match(label: "Arsenal FC", teams: [arsenal])?.colorHex, "#c02140")
        XCTAssertNil(SportsTeamMatcher.match(label: "Arsenal to win", teams: [arsenal]))
        XCTAssertNil(SportsTeamMatcher.match(label: "Arsenal", id: "missing", teams: [arsenal]))
    }
    func testOfficialAliasStillRequiresAnUnambiguousLeague() {
        let a = GameTeam(name: "United A FC", abbreviation: nil, logoURL: nil, colorHex: nil, ordering: "", id: "a", league: "a", alias: "United")
        let b = GameTeam(name: "United B FC", abbreviation: nil, logoURL: nil, colorHex: nil, ordering: "", id: "b", league: "b", alias: "United")
        XCTAssertNil(SportsTeamMatcher.match(label: "United", teams: [a, b]))
        XCTAssertEqual(SportsTeamMatcher.match(label: "United", league: "b", teams: [a, b])?.id, "b")
    }
}
