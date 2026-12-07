import Foundation
import XCTest
@testable import MarketsPresentation
import MarketsDomain

final class EventChartSelectionTests: XCTestCase {
    private func market(_ id: String, outcomes: [Outcome], label: String? = nil, resolved: Bool = false) -> Market {
        Market(id: id, question: "NBA matchup", slug: id, outcomes: outcomes, volume: 0,
               liquidity: 0, endDate: nil, isResolved: resolved, imageURL: nil, groupItemTitle: label)
    }

    func testNBATeamChoicesUseTheirOwnTokenAndPriceAndTradeSide() {
        let matchup = market("nba", outcomes: [.init(id: "pistons", title: "Pistons", price: 0.995),
                                               .init(id: "magic", title: "Magic", price: 0.005)])
        let entries = EventChartSelection.outcomes(for: [matchup], includesAllOutcomes: true)
        XCTAssertEqual(entries.map(\.id), ["pistons", "magic"])
        XCTAssertEqual(entries.map(\.title), ["Pistons", "Magic"])
        XCTAssertEqual(entries.map(\.outcome.price), [Decimal(string: "0.995")!, Decimal(string: "0.005")!])
        guard case .yes? = entries[0].side, case .no? = entries[1].side else {
            return XCTFail("Each team must route to its own binary side")
        }
    }

    func testSeparateYesNoContractsKeepCatalogueOrderAndPositiveSides() {
        let first = market("det", outcomes: [.init(id: "det-no", title: "No", price: 0.4),
                                              .init(id: "det-yes", title: "Yes", price: 0.6)], label: "Pistons")
        let second = market("orl", outcomes: [.init(id: "orl-yes", title: "Yes", price: 0.4),
                                               .init(id: "orl-no", title: "No", price: 0.6)], label: "Magic")
        let entries = EventChartSelection.outcomes(for: [first, second], includesAllOutcomes: false)
        XCTAssertEqual(entries.map(\.id), ["det-yes", "orl-yes"])
        XCTAssertEqual(entries.map(\.title), ["Pistons", "Magic"])
        XCTAssertEqual(entries.map(\.outcome.price), [Decimal(string: "0.6")!, Decimal(string: "0.4")!])
    }

    func testRepricingPreservesSelectionIdentityAndRejectsUnrelatedIDs() {
        let matchup = market("nba", outcomes: [.init(id: "pistons", title: "Pistons", price: 0.6),
                                               .init(id: "magic", title: "Magic", price: 0.4)])
        let repriced = matchup.repriced(["pistons": 0.7, "magic": 0.3, "nba": 0.9])
        let entries = EventChartSelection.outcomes(for: [repriced], includesAllOutcomes: true)
        XCTAssertEqual(entries.map(\.id), ["pistons", "magic"])
        XCTAssertEqual(entries.map(\.outcome.price), [Decimal(string: "0.7")!, Decimal(string: "0.3")!])
    }

    func testDuplicateAndEmptyTokensCannotProduceDuplicateChartSeries() {
        let choices = market("choices", outcomes: [.init(id: "a", title: "A", price: 0.6),
                                                  .init(id: "a", title: "Duplicate", price: 0.3),
                                                  .init(id: "", title: "Unavailable", price: 0.1)])
        XCTAssertEqual(EventChartSelection.outcomes(for: [choices], includesAllOutcomes: true).map(\.title), ["A"])
    }

    func testCapitalizedAndPaddedBinaryNamesSelectAffirmativeToken() {
        let contract = market("det", outcomes: [.init(id: "no", title: " NO ", price: 0.95),
                                                .init(id: "yes", title: " YES ", price: 0.05)], label: "Pistons")
        let entry = EventChartSelection.outcomes(for: [contract], includesAllOutcomes: false).first
        XCTAssertEqual(entry?.id, "yes")
        XCTAssertEqual(entry?.title, "Pistons")
        XCTAssertEqual(entry?.outcome.price, Decimal(string: "0.05"))
        guard case .yes? = entry?.side else { return XCTFail("The affirmative token must retain its trade side") }
    }

    func testNegativeOnlyOutcomeCannotAcquireAffirmativeMarketTitle() {
        let contract = market("det", outcomes: [.init(id: "no", title: "NO", price: 0.95)], label: "Pistons")
        let entry = EventChartSelection.outcomes(for: [contract], includesAllOutcomes: false).first
        XCTAssertEqual(entry?.title, "NO")
        XCTAssertNil(entry?.side)
    }

    func testReversedTeamOrderRetainsExactTeamTokenAndTradeSide() {
        let matchup = market("nba", outcomes: [.init(id: "magic", title: "Magic", price: 0.005),
                                               .init(id: "pistons", title: "Pistons", price: 0.995)])
        let entries = EventChartSelection.outcomes(for: [matchup], includesAllOutcomes: true)
        XCTAssertEqual(entries.map(\.title), ["Magic", "Pistons"])
        XCTAssertEqual(entries.map(\.id), ["magic", "pistons"])
        guard case .yes? = entries[0].side, case .no? = entries[1].side else {
            return XCTFail("Team contracts trade in their actual API side order")
        }
    }

    func testResolvedNBAProbabilitiesKeepSettlementValues() {
        let matchup = market("nba", outcomes: [.init(id: "pistons", title: "Pistons", price: 1),
                                               .init(id: "magic", title: "Magic", price: 0)], resolved: true)
        let repriced = matchup.repriced(["pistons": 0.995, "magic": 0.005])
        let entries = EventChartSelection.outcomes(for: [repriced], includesAllOutcomes: true)
        XCTAssertEqual(entries.map(\.outcome.price), [1, 0])
        XCTAssertEqual(entries.map(\.title), ["Pistons", "Magic"])
    }

    func testBuyScopeSubscribesBothSidesOfPlottedOpenMarketsOnly() {
        func contract(_ id: String, active: Bool = true, resolved: Bool = false) -> Market {
            Market(id: id, conditionId: "c-" + id, question: id, slug: id,
                   outcomes: [.init(id: id + "-yes", title: "Yes", price: 0.5),
                              .init(id: id + "-no", title: "No", price: 0.5)],
                   volume: 0, liquidity: 0, endDate: nil, isResolved: resolved, isActive: active, imageURL: nil)
        }
        let markets = [contract("match"), contract("candidate"), contract("inactive", active: false),
                       contract("settled", resolved: true)]
        let entries = EventChartSelection.outcomes(for: markets, includesAllOutcomes: false)
        let scope = EventChartSelection.BuyTradeScope(entries)
        XCTAssertEqual(scope.assetIDs, ["candidate-no", "candidate-yes", "match-no", "match-yes"])
        XCTAssertEqual(scope.conditionIDs, ["c-candidate", "c-match"])
    }
}
