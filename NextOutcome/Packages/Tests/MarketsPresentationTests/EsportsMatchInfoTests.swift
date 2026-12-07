import XCTest
import MarketsDomain
@testable import MarketsPresentation

final class EsportsMatchInfoTests: XCTestCase {
    private func market(_ id: String, type: String, names: [String] = ["Alpha", "Beta"], prices: [Decimal] = [0.2, 0.8]) -> Market {
        Market(id: id, question: "Match winner", slug: id,
               outcomes: names.enumerated().map { .init(id: "\(id)-\($0.offset)", title: $0.element, price: prices[$0.offset]) },
               volume: 1, liquidity: 1, endDate: nil, isResolved: false, imageURL: nil, sportsMarketType: type)
    }
    private func event(_ markets: [Market]) -> Event {
        .init(id: "e", title: "LoL: Alpha vs Beta (BO3)", slug: "lol-a-b", markets: markets, volume: 0, imageURL: nil)
    }
    func testOnlyVerifiedFullSeriesMoneylineCanProvideChance() {
        let map = market("map", type: "child_moneyline")
        let half = market("half", type: "first_half_moneyline")
        let total = market("total", type: "totals")
        let full = market("full", type: "moneyline")
        let info = EsportsMatchInfo(event: event([map, half, total, full]), result: nil)
        XCTAssertEqual(info.moneyline?.id, "full")
        XCTAssertEqual(info.home.price, 0.2)
        XCTAssertEqual(info.away.price, 0.8)
        let missing = EsportsMatchInfo(event: event([map, half, total]), result: nil)
        XCTAssertNil(missing.moneyline)
        XCTAssertNil(missing.home.price)
        XCTAssertNil(missing.away.price)
    }
    func testChanceUsesParticipantIdentityEvenWithReversedOutcomes() {
        let full = market("full", type: "moneyline", names: ["Beta", "Alpha"], prices: [0.8, 0.2])
        let info = EsportsMatchInfo(event: event([full]), result: nil)
        XCTAssertEqual(info.home.name, "Alpha")
        XCTAssertEqual(info.home.price, 0.2)
        XCTAssertEqual(info.away.price, 0.8)
    }

    func testPreviewPurchaseUsesExactTeamTokenAndTradeSideWithReversedOutcomes() {
        let full = market("full", type: "moneyline", names: ["Beta", "Alpha"], prices: [0.8, 0.2])
        let info = EsportsMatchInfo(event: event([market("map", type: "child_moneyline"), full]), result: nil)
        let home = info.previewRow(for: info.home)
        let away = info.previewRow(for: info.away)
        XCTAssertEqual(home?.market.id, "full")
        XCTAssertEqual(home?.outcome?.id, "full-1")
        XCTAssertEqual(away?.outcome?.id, "full-0")
        XCTAssertEqual(home?.canPurchase, true)
        XCTAssertEqual(away?.canPurchase, true)
        guard case .no? = home?.side, case .yes? = away?.side else {
            return XCTFail("Each team's purchase must use its API outcome side")
        }
    }

    func testMissingSeriesContractHasNoPreviewPurchase() {
        let info = EsportsMatchInfo(event: event([market("map", type: "child_moneyline")]), result: nil)
        XCTAssertNil(info.previewRow(for: info.home))
        XCTAssertNil(info.previewRow(for: info.away))
    }
    func testUnknownOrSubstringNamesDoNotAcquirePricesFromUIPositions() {
        for names in [["Unknown", "Beta"], ["Alpha Academy", "Beta"], ["Yes", "No"]] {
            let info = EsportsMatchInfo(event: event([market("full", type: "moneyline", names: names)]), result: nil)
            XCTAssertNil(info.moneyline)
            XCTAssertNil(info.home.price)
            XCTAssertNil(info.away.price)
        }
    }
    func testResultOrderingAndAliasesAreIndependentOfTitleAndContractOrder() {
        let teams = [GameTeam(name: "Beta", abbreviation: "BET", logoURL: nil, colorHex: nil, ordering: "home"),
                     GameTeam(name: "Alpha", abbreviation: "ALP", logoURL: nil, colorHex: nil, ordering: "away")]
        let result = GameResult(eventID: "e", score: "6-2|1-0|Bo3", elapsed: nil, period: "2/3", live: true, ended: false,
                                teams: teams, scoreOrder: .homeAway)
        let full = market("full", type: "moneyline", names: ["ALP", "BET"], prices: [0.2, 0.8])
        let info = EsportsMatchInfo(event: event([full]), result: result)
        XCTAssertEqual(info.home.name, "Beta")
        XCTAssertEqual(info.home.price, 0.8)
        XCTAssertEqual(info.home.seriesScore, 1)
        XCTAssertEqual(info.away.name, "Alpha")
        XCTAssertEqual(info.away.price, 0.2)
        XCTAssertEqual(info.away.seriesScore, 0)
    }

    func testMatchupTitleUsesOnlyTeamsWhenSourceTitleContainsSeriesMetadata() {
        let match = event([market("full", type: "moneyline")])
        let score = GameResult(
            eventID: match.id,
            score: "13-9|1-1|Bo3",
            elapsed: "01:15",
            period: "3/3",
            live: true,
            ended: false,
            teams: [
                GameTeam(name: "Alpha", abbreviation: "ALP", logoURL: nil, colorHex: "#3466CC", ordering: "home"),
                GameTeam(name: "Beta", abbreviation: "BET", logoURL: nil, colorHex: "#E5B82E", ordering: "away")
            ]
        )

        let info = EsportsMatchInfo(event: match, result: score)

        XCTAssertEqual(info.matchupTitle, "Alpha vs Beta")
        XCTAssertEqual(info.title?.seriesFormat, "BO3")
        XCTAssertEqual(info.home.seriesScore, 1)
        XCTAssertEqual(info.away.seriesScore, 1)
    }
}
