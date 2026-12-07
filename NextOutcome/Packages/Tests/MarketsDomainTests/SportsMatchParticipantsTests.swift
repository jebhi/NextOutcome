import XCTest
@testable import MarketsDomain

final class SportsMatchParticipantsTests: XCTestCase {
    // Captured Gamma /teams?league=epl on 2026-11-21. The opponents are deliberately
    // behind unrelated clubs to prove catalogue order cannot choose the two colors.
    private var directory: [GameTeam] {
        [team("Crystal Palace FC", "100006", "#134F89", "Palace"),
         team("Leicester City FC", "100002", "#134F89", "Leicester"),
         team("Arsenal FC", "100005", "#c02140", "Arsenal"),
         team("Chelsea FC", "100014", "#1f2fdb", "Chelsea")]
    }
    private func team(_ name: String, _ id: String, _ color: String?, _ alias: String?) -> GameTeam {
        GameTeam(name: name, abbreviation: nil, logoURL: nil, colorHex: color, ordering: "", id: id, league: "epl", alias: alias)
    }
    private func market(_ name: String, type: String? = nil) -> Market {
        Market(id: name, question: "Will \(name) win?", slug: name,
               outcomes: [.init(id: "\(name)-yes", title: "Yes", price: 0.5), .init(id: "\(name)-no", title: "No", price: 0.5)],
               volume: 0, liquidity: 0, endDate: nil, isResolved: false, imageURL: nil,
               sportsMarketType: type, groupItemTitle: name)
    }
    private func event(_ title: String, markets: [Market] = [], supplied: [GameTeam]? = nil) -> Event {
        Event(id: "match", title: title, slug: "match", markets: markets, volume: 0, imageURL: nil,
              initialResult: supplied.map { .init(eventID: "match", score: nil, elapsed: nil, period: nil, live: false, ended: false, teams: $0) })
    }
    func testOfficialVersusTitleUsesBothRealAliasesAndColors() {
        let result = SportsMatchParticipants.teams(for: event("EPL: Arsenal vs. Chelsea"), directory: directory)
        XCTAssertEqual(result.compactMap(\.id), ["100005", "100014"])
        XCTAssertEqual(result.compactMap(\.colorHex), ["#c02140", "#1f2fdb"])
    }
    func testMoneylineCandidatesIgnoreDrawAndDoNotChooseLeagueFirstTwo() {
        let match = event("Game", markets: [market("Arsenal", type: "moneyline"), market("Draw", type: "moneyline"), market("Chelsea", type: "moneyline")])
        XCTAssertEqual(SportsMatchParticipants.teams(for: match, directory: directory).compactMap(\.id), ["100005", "100014"])
    }
    func testSuppliedPairUsesAuthoritativeIDsToLoadOfficialDirectoryColors() {
        let supplied = [team("Unrelated display name", "100005", "#ffffff", nil), team("Other display name", "100014", "#ffffff", nil)]
        let result = SportsMatchParticipants.teams(for: event("Game", supplied: supplied), directory: directory)
        XCTAssertEqual(result.compactMap(\.colorHex), ["#c02140", "#1f2fdb"])
    }
    func testUnknownOrMultipleCandidatesDoNotAcquireAFalseTwoColorMatchup() {
        let futures = event("Premier League Winner", markets: [market("Arsenal"), market("Chelsea"), market("Palace")])
        XCTAssertTrue(SportsMatchParticipants.teams(for: futures, directory: directory).isEmpty)
        XCTAssertTrue(SportsMatchParticipants.teams(for: event("Unknown vs Chelsea"), directory: directory).isEmpty)
        XCTAssertTrue(SportsMatchParticipants.teams(for: event("Arsenal vs Chelsea"), directory: []).isEmpty)
    }
    func testThreeSuppliedTeamsOrOneRepeatedTeamDoNotMixColors() {
        XCTAssertTrue(SportsMatchParticipants.teams(for: event("Arsenal vs Chelsea", supplied: Array(directory.prefix(3))), directory: directory).isEmpty)
        XCTAssertTrue(SportsMatchParticipants.teams(for: event("Game", supplied: [directory[2], directory[2]]), directory: directory).isEmpty)
    }
    func testMissingOfficialIDDoesNotFallBackToTheSameAlias() {
        let missing = team("Arsenal", "missing", "#ffffff", "Arsenal")
        XCTAssertTrue(SportsMatchParticipants.teams(for: event("Game", supplied: [missing, directory[3]]), directory: directory).isEmpty)
    }
    func testIdentifiedMatchDoesNotRequireDirectoryOrInventOneFromAFuture() {
        let match = SportsMatchParticipants.identifiedTeams(for: event("LoL: Alpha vs Beta (BO3) - League"))
        XCTAssertEqual(match.map(\.name), ["Alpha", "Beta"])
        XCTAssertEqual(match.map(\.ordering), ["home", "away"])
        let future = event("League Winner", markets: [market("Arsenal", type: "moneyline"), market("Chelsea", type: "moneyline")])
        XCTAssertTrue(SportsMatchParticipants.identifiedTeams(for: future).isEmpty)
        XCTAssertTrue(SportsMatchParticipants.identifiedTeams(for: event("Team A vs Team B")).isEmpty)
    }
    func testPartialMetadataKeepsItsOfficialSideEvenWhenTitleOrderDiffers() {
        let beta = GameTeam(name: "Beta", abbreviation: "BET", logoURL: nil, colorHex: nil, ordering: "home")
        let teams = SportsMatchParticipants.identifiedTeams(for: event("Alpha vs Beta", supplied: [beta]))
        XCTAssertEqual(teams.first { $0.ordering == "home" }?.name, "Beta")
        XCTAssertEqual(teams.first { $0.ordering == "away" }?.name, "Alpha")
    }
    func testOutcomePairingUsesIdentityNotTheUIOrOutcomeArrayOrder() {
        let alpha = GameTeam(name: "Alpha", abbreviation: "ALP", logoURL: nil, colorHex: nil, ordering: "home")
        let contract = Market(id: "m", question: "Match winner", slug: "m",
                              outcomes: [.init(id: "b", title: "Beta", price: 0.8), .init(id: "a", title: "ALP", price: 0.2)],
                              volume: 0, liquidity: 0, endDate: nil, isResolved: false, imageURL: nil)
        XCTAssertEqual(SportsMatchParticipants.outcome(for: alpha, in: contract)?.id, "a")
        let unknown = GameTeam(name: "Unknown", abbreviation: nil, logoURL: nil, colorHex: nil, ordering: "home")
        XCTAssertNil(SportsMatchParticipants.outcome(for: unknown, in: contract))
    }
    func testCrossLeagueAliasAmbiguityRefusesThePair() {
        let duplicate = GameTeam(name: "Chelsea Elsewhere", abbreviation: nil, logoURL: nil, colorHex: "#ffffff", ordering: "", id: "elsewhere", league: "other", alias: "Chelsea")
        XCTAssertTrue(SportsMatchParticipants.teams(for: event("Arsenal vs Chelsea"), directory: directory + [duplicate]).isEmpty)
    }
}
