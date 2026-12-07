import Foundation
import XCTest
import MarketsDomain
@testable import MarketsPresentation

final class SportsGameResultMergerTests: XCTestCase {
    func testLatestScoreAndStatusKeepPriorityWhileMissingTeamMetadataUsesSeed() {
        let homeLogo = URL(string: "https://teams.example/home.png")!
        let awayLogo = URL(string: "https://teams.example/away.png")!
        let seed = GameResult(
            eventID: "game",
            score: "1-0",
            elapsed: "4:00",
            period: "Q3",
            live: true,
            ended: false,
            teams: [
                GameTeam(name: "Seed Home", abbreviation: "HME", logoURL: homeLogo,
                         colorHex: "#112233", ordering: "home", id: "home"),
                GameTeam(name: "Seed Away", abbreviation: "AWY", logoURL: awayLogo,
                         colorHex: "#445566", ordering: "away", id: "away")
            ],
            status: "inprogress"
        )
        let latest = GameResult(
            eventID: "game",
            score: "3-1",
            elapsed: "5:41",
            period: "Q4",
            live: false,
            ended: true,
            teams: [
                GameTeam(name: "Current Home", abbreviation: "HME", logoURL: nil,
                         colorHex: nil, ordering: "home", id: "home")
            ],
            status: "final"
        )

        let merged = SportsGameResultMerger.merge(latest, with: seed)

        XCTAssertEqual(merged?.score, "3-1")
        XCTAssertEqual(merged?.period, "Q4")
        XCTAssertEqual(merged?.status, "final")
        XCTAssertFalse(merged?.live ?? true)
        XCTAssertTrue(merged?.ended ?? false)
        XCTAssertEqual(merged?.homeTeam?.name, "Current Home")
        XCTAssertEqual(merged?.homeTeam?.logoURL, homeLogo)
        XCTAssertEqual(merged?.homeTeam?.colorHex, "#112233")
        XCTAssertEqual(merged?.awayTeam?.name, "Seed Away")
        XCTAssertEqual(merged?.awayTeam?.logoURL, awayLogo)
    }

    func testDirectoryMetadataFillsOnlyMissingFieldsAndLeavesMissingLogoNil() {
        let directoryLogo = URL(string: "https://teams.example/current.png")!
        let current = GameTeam(name: "Current Name", abbreviation: "CUR", logoURL: nil,
                               colorHex: "#123456", ordering: "home")
        let directory = GameTeam(name: "Directory Name", abbreviation: "CUR", logoURL: directoryLogo,
                                 colorHex: "#654321", ordering: "home", record: "10-2")

        let enriched = SportsGameResultMerger.merge(current, with: directory)
        let missingText = SportsGameResultMerger.merge(
            GameTeam(name: "  ", abbreviation: "CUR", logoURL: nil,
                     colorHex: "not-a-color", ordering: "home"),
            with: directory
        )
        let withoutDirectoryLogo = SportsGameResultMerger.merge(
            GameTeam(name: "Current Name", abbreviation: "CUR", logoURL: nil,
                     colorHex: "#123456", ordering: "home"),
            with: GameTeam(name: "Directory Name", abbreviation: "CUR", logoURL: nil,
                           colorHex: "#654321", ordering: "home")
        )

        XCTAssertEqual(enriched?.name, "Current Name")
        XCTAssertEqual(enriched?.logoURL, directoryLogo)
        XCTAssertEqual(enriched?.colorHex, "#123456")
        XCTAssertEqual(enriched?.record, "10-2")
        XCTAssertEqual(missingText?.name, "Directory Name")
        XCTAssertEqual(missingText?.colorHex, "#654321")
        XCTAssertEqual(missingText?.logoURL, directoryLogo)
        XCTAssertNil(withoutDirectoryLogo?.logoURL)
    }
}
