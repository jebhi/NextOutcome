import XCTest
import Foundation
import MarketsDomain
@testable import MarketsPresentation

final class QuotePreviewSelectionTests: XCTestCase {
    private func market(_ id: String, outcomes: [Outcome], active: Bool = true, resolved: Bool = false) -> Market {
        Market(id: id, question: id, slug: id, outcomes: outcomes, volume: 1000, liquidity: 500,
               endDate: nil, isResolved: resolved, isActive: active, imageURL: nil)
    }
    private func outcome(_ id: String, _ title: String, _ price: Decimal) -> Outcome {
        Outcome(id: id, title: title, price: price)
    }
    private func event(_ markets: [Market]) -> Event {
        Event(id: "quotes", title: "Fixture quotes", slug: "quotes", markets: markets, volume: 1000, imageURL: nil)
    }

    func testBinaryUsesNamedYesRegardlessOfCatalogueOrder() {
        let market = market("binary", outcomes: [outcome("no-token", "No", 0.67), outcome("yes-token", "Yes", 0.33)])
        let rows = QuotePreviewSelection.rows(in: event([market]))
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].outcome?.id, "yes-token")
        XCTAssertEqual(rows[0].quote.percentText, "33%")
        XCTAssertEqual(rows[0].quote.multiplierText, "3.03×")
        guard case .yes? = rows[0].side else { return XCTFail("named Yes must route to Yes") }
        XCTAssertTrue(rows[0].canPurchase)
    }

    func testNonYesBinaryStillHasAVisibleTruthfulQuoteAndTheFirstTypedSide() {
        let market = market("direction", outcomes: [outcome("up-token", "Up", 0.51), outcome("down-token", "Down", 0.49)])
        let rows = QuotePreviewSelection.rows(in: event([market]))
        XCTAssertEqual(rows[0].quote.percentText, "51%")
        XCTAssertEqual(rows[0].outcome?.id, "up-token")
        guard case .yes? = rows[0].side else { return XCTFail("binary first side is the paper Yes side") }
        XCTAssertTrue(rows[0].canPurchase)
    }

    func testGroupedCandidatesRetainEachRealQuoteAndDoNotHideEmptyContracts() {
        let markets = [market("low", outcomes: [outcome("low-yes", "Yes", 0.09), outcome("low-no", "No", 0.91)]),
                       market("high", outcomes: [outcome("high-yes", "Yes", 0.99), outcome("high-no", "No", 0.01)]),
                       market("missing", outcomes: [])]
        let rows = QuotePreviewSelection.rows(in: event(markets))
        XCTAssertEqual(rows.map(\.market.id), ["high", "low", "missing"])
        XCTAssertEqual(rows.map(\.quote.percentText), ["99%", "9%", "—"])
        XCTAssertNil(rows[2].outcome)
        XCTAssertFalse(rows[2].canPurchase)
    }

    func testMultiChoiceQuotesRetainEachPurchasableOutcomeWithoutInventingABinarySide() {
        let market = market("choices", outcomes: [outcome("c", "Gamma", 0.1), outcome("a", "Alpha", 0.6), outcome("b", "Beta", 0.3)])
        let rows = QuotePreviewSelection.rows(in: event([market]))
        XCTAssertEqual(rows.map { $0.outcome?.id }, ["a", "b", "c"])
        XCTAssertEqual(rows.map(\.quote.percentText), ["60%", "30%", "10%"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.side == nil && $0.canPurchase })
    }

    func testZeroCertainInvalidAndMissingStayDistinctAndCannotBuy() {
        for (id, value) in [("zero", Decimal.zero), ("certain", Decimal(1)), ("nan", Decimal.nan), ("negative", Decimal(-0.1)), ("over", Decimal(1.1))] {
            let market = market(id, outcomes: [outcome(id + "-yes", "Yes", value), outcome(id + "-no", "No", 0.5)])
            let row = QuotePreviewSelection.rows(in: event([market]))[0]
            XCTAssertFalse(row.canPurchase)
            if id == "zero" { XCTAssertEqual(row.quote.percentText, "0%"); XCTAssertEqual(row.quote.multiplierText, "—") }
            else if id == "certain" { XCTAssertEqual(row.quote.percentText, "100%"); XCTAssertEqual(row.quote.multiplierText, "1.00×") }
            else { XCTAssertNil(row.quote.probability); XCTAssertEqual(row.quote.percentText, "—") }
        }
    }

    func testRepricingUsesOnlyTheSelectedOutcomeTokenAndPreservesTheSourceSelection() {
        let market = market("market-id", outcomes: [outcome("clob-yes", "Yes", 0.09), outcome("clob-no", "No", 0.91)])
        let selected = QuotePreviewSelection.rows(in: event([market]))[0]
        let ignored = market.repriced(["market-id": 0.8])
        XCTAssertEqual(ignored.primaryOutcome?.price, 0.09)
        let repriced = selected.market.repriced(["clob-yes": 0.10])
        let row = EventQuotePreviewRow(market: repriced, outcome: repriced.outcomes.first { $0.id == selected.outcome?.id })
        XCTAssertEqual(row.quote.percentText, "10%")
        XCTAssertEqual(row.quote.multiplierText, "10.00×")
        XCTAssertEqual(row.outcome?.id, "clob-yes")
        XCTAssertEqual(market.primaryOutcome?.price, 0.09)
    }

    func testBreakingResolvesExactMarketInsteadOfTreatingMoverIDAsAToken() {
        let mover = Mover(id: "second-market", question: "second", eventSlug: "quotes", eventTitle: "Quotes",
                          imageURL: nil, probability: 0.3, dayChange: 0.1, volume24h: 1000)
        let unrelated = market("first-market", outcomes: [outcome("wrong", "Yes", 0.9)])
        let correct = market("second-market", outcomes: [outcome("real-clob-token", "Yes", 0.3), outcome("real-no-token", "No", 0.7)])
        let resolved = QuotePreviewSelection.market(for: mover, in: event([unrelated, correct]))
        XCTAssertEqual(resolved?.id, mover.id)
        XCTAssertEqual(resolved?.primaryOutcome?.id, "real-clob-token")
        XCTAssertNotEqual(resolved?.primaryOutcome?.id, mover.id)
        XCTAssertNil(QuotePreviewSelection.market(for: mover, in: event([unrelated])))
    }

    func testClosedAndInactiveQuotesRemainReadOnlyWhenTheyAreTheOnlyCatalogueRows() {
        let closed = market("closed", outcomes: [outcome("yes", "Yes", 0.5), outcome("no", "No", 0.5)], resolved: true)
        let inactive = market("inactive", outcomes: [outcome("yes2", "Yes", 0.5), outcome("no2", "No", 0.5)], active: false)
        let rows = QuotePreviewSelection.rows(in: event([closed, inactive]))
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { !$0.canPurchase && $0.quote.probability == 0.5 })
    }
}
