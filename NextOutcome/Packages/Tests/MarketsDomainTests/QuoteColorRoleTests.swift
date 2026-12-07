import XCTest
@testable import MarketsDomain

final class QuoteColorRoleTests: XCTestCase {
    private func market(_ titles: [String], firstPrice: Decimal = 0.5) -> Market {
        Market(id: "test", question: "Test", slug: "test", outcomes: titles.enumerated().map {
            Outcome(id: String($0.offset), title: $0.element, price: $0.offset == 0 ? firstPrice : 1 - firstPrice)
        }, volume: 0, liquidity: 0, endDate: nil, isResolved: false, imageURL: nil)
    }
    func testBinarySidesKeepTheirMeaningWhenTheProbabilityCrossesFiftyPercent() {
        for price: Decimal in [0.01, 0.99] {
            let binary = market(["Yes", "No"], firstPrice: price)
            XCTAssertEqual(OutcomeColorRole.role(market: binary, outcome: binary.outcomes[0]), .yes)
            XCTAssertEqual(OutcomeColorRole.role(market: binary, outcome: binary.outcomes[1]), .no)
        }
    }
    func testGroupedCandidateUsesProbabilityDespiteBinaryClobTokens() {
        let candidate = market(["Yes", "No"])
        XCTAssertEqual(OutcomeColorRole.role(market: candidate, outcome: candidate.outcomes[0], representsCandidate: true), .probability)
    }
    func testNamedTeamsAndDirectionsAreNotMisclassifiedAsYesNo() {
        for names in [["Heat", "Celtics"], ["Up", "Down"], ["A", "B", "C"]] {
            let named = market(names)
            for outcome in named.outcomes {
                XCTAssertEqual(OutcomeColorRole.role(market: named, outcome: outcome), .probability)
            }
        }
    }
}
