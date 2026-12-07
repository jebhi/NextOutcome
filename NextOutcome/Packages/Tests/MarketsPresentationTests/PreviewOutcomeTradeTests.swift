import XCTest
import MarketsDomain
import TradingDomain
@testable import MarketsPresentation

@MainActor
final class PreviewOutcomeTradeTests: XCTestCase {
    func testEveryMultiChoicePreviewOpensTheExactOutcomeInstrument() throws {
        let market = makeMarket(outcomes: [
            Outcome(id: "token-c", title: "Gamma", price: 0.15),
            Outcome(id: "token-a", title: "Alpha", price: 0.50),
            Outcome(id: "token-d", title: "Delta", price: 0.10),
            Outcome(id: "token-b", title: "Beta", price: 0.25)
        ])
        let event = Event(id: "event", title: "Choices", slug: "event", markets: [market], volume: 0, imageURL: nil)
        let rows = QuotePreviewSelection.rows(in: event)
        var contexts: [TradeSheetContext] = []
        var moverInvoked = false
        let purchase = PreviewPurchaseAction(outcome: { market, outcome in
            contexts.append(TradeSheetContext(market: market, outcome: outcome, initialDollars: 25))
        }, mover: { _ in moverInvoked = true })

        for row in rows {
            XCTAssertNil(row.side)
            let action = try XCTUnwrap(quotePreviewPurchaseAction(for: row, purchase: purchase))
            action()
        }

        XCTAssertEqual(contexts.count, 4)
        XCTAssertEqual(Set(contexts.map(\.id)).count, 4)
        XCTAssertFalse(moverInvoked)
        XCTAssertEqual(contexts.compactMap(\.outcomeID), ["token-a", "token-b", "token-c", "token-d"])
        for (row, context) in zip(rows, contexts) {
            let selected = try XCTUnwrap(row.selectedOutcome)
            let model = TradeSheetViewModel(context: context, submitter: PreviewOutcomeSubmitter())
            let instrument = try XCTUnwrap(model.instrument)
            XCTAssertNil(context.side)
            XCTAssertNil(model.side)
            XCTAssertEqual(context.outcome?.id, selected.id)
            XCTAssertEqual(model.selectedOutcome?.id, selected.id)
            XCTAssertEqual(instrument.marketID, market.id)
            XCTAssertEqual(instrument.assetID, selected.id)
            XCTAssertEqual(instrument.id, "prediction:\(selected.id)")
            XCTAssertEqual(instrument.outcome, selected.title)
            XCTAssertEqual(model.amountUSD, 25)
        }
    }

    func testNamedYesNoUsesTheSameTokensWithLegacyAndExactCallbacks() throws {
        let market = makeMarket(outcomes: [
            Outcome(id: "no-token", title: "No", price: 0.6),
            Outcome(id: "yes-token", title: "Yes", price: 0.4)
        ])
        var legacyContexts: [TradeSheetContext] = []
        let legacy = PreviewPurchaseAction(market: { market, side in
            legacyContexts.append(TradeSheetContext(market: market, side: side))
        }, mover: { _ in })
        var exactContexts: [TradeSheetContext] = []
        let exact = PreviewPurchaseAction(outcome: { market, outcome in
            exactContexts.append(TradeSheetContext(market: market, outcome: outcome))
        }, mover: { _ in })

        for selected in try [XCTUnwrap(market.yesOutcome), XCTUnwrap(market.noOutcome)] {
            let row = EventQuotePreviewRow(market: market, outcome: selected)
            let legacyAction = try XCTUnwrap(quotePreviewPurchaseAction(for: row, purchase: legacy))
            let exactAction = try XCTUnwrap(quotePreviewPurchaseAction(for: row, purchase: exact))
            legacyAction()
            exactAction()
        }

        XCTAssertEqual(legacyContexts.compactMap(\.outcomeID), ["yes-token", "no-token"])
        XCTAssertEqual(exactContexts.compactMap(\.outcomeID), ["yes-token", "no-token"])
        for (legacyContext, exactContext) in zip(legacyContexts, exactContexts) {
            let legacyModel = TradeSheetViewModel(market: legacyContext.market, side: legacyContext.side,
                                                 submitter: PreviewOutcomeSubmitter())
            let exactModel = TradeSheetViewModel(context: exactContext, submitter: PreviewOutcomeSubmitter())
            XCTAssertEqual(legacyModel.side, exactModel.side)
            XCTAssertEqual(legacyModel.instrument, exactModel.instrument)
            XCTAssertEqual(legacyModel.outcomeTitle, exactModel.outcomeTitle)
        }
        let model = TradeSheetViewModel(context: try XCTUnwrap(exactContexts.first), submitter: PreviewOutcomeSubmitter())
        XCTAssertEqual(model.outcomeTitle, "For")
        model.setSide(.no)
        XCTAssertEqual(model.instrument?.assetID, "no-token")
        XCTAssertEqual(model.outcomeTitle, "Against")
    }

    func testTeamNamedBinarySideOrderStaysStableAndMultiChoiceNeverInventsASide() throws {
        let teams = makeMarket(outcomes: [
            Outcome(id: "home-token", title: "Home Team", price: 0.4),
            Outcome(id: "away-token", title: "Away Team", price: 0.6)
        ])
        let model = TradeSheetViewModel(market: teams, side: .yes, submitter: PreviewOutcomeSubmitter())
        XCTAssertEqual(model.instrument?.assetID, "home-token")
        model.setSide(.no)
        XCTAssertEqual(model.instrument?.assetID, "away-token")
        XCTAssertEqual(model.outcomeTitle, "Away Team")

        let choices = makeMarket(outcomes: teams.outcomes + [Outcome(id: "draw-token", title: "Draw", price: 0.2)])
        let invalidSideModel = TradeSheetViewModel(market: choices, side: .yes, submitter: PreviewOutcomeSubmitter())
        XCTAssertNil(invalidSideModel.side)
        XCTAssertNil(invalidSideModel.selectedOutcome)
        XCTAssertNil(invalidSideModel.instrument)
        let legacy = PreviewPurchaseAction(market: { _, _ in XCTFail("multi-choice rows must use an exact outcome callback") }, mover: { _ in })
        XCTAssertNil(quotePreviewPurchaseAction(for: EventQuotePreviewRow(market: choices, outcome: choices.outcomes[2]), purchase: legacy))
    }

    func testMissingForeignEmptyInvalidAndSettledOutcomesCannotOpenAPurchase() {
        let valid = Outcome(id: "valid-token", title: "Valid", price: 0.4)
        let invalid = [
            Outcome(id: "zero", title: "Zero", price: 0),
            Outcome(id: "certain", title: "Certain", price: 1),
            Outcome(id: "negative", title: "Negative", price: -0.1),
            Outcome(id: "over", title: "Over", price: 1.1),
            Outcome(id: "nan", title: "Invalid", price: .nan),
            Outcome(id: " ", title: "Missing token", price: 0.5)
        ]
        let market = makeMarket(outcomes: [valid] + invalid)
        let purchase = PreviewPurchaseAction(outcome: { _, _ in XCTFail("unavailable selection must not purchase") }, mover: { _ in })
        for outcome in invalid + [Outcome(id: "foreign-token", title: "Foreign", price: 0.5)] {
            let row = EventQuotePreviewRow(market: market, outcome: outcome)
            XCTAssertFalse(row.canPurchase)
            XCTAssertNil(quotePreviewPurchaseAction(for: row, purchase: purchase))
        }
        XCTAssertNil(quotePreviewPurchaseAction(for: EventQuotePreviewRow(market: market, outcome: nil), purchase: purchase))
        for unavailable in [makeMarket(outcomes: [valid], active: false), makeMarket(outcomes: [valid], resolved: true)] {
            let row = EventQuotePreviewRow(market: unavailable, outcome: valid)
            XCTAssertFalse(row.canPurchase)
            XCTAssertNil(quotePreviewPurchaseAction(for: row, purchase: purchase))
        }
        let foreign = TradeSheetViewModel(market: market, outcome: Outcome(id: "foreign-token", title: "Foreign", price: 0.5),
                                           submitter: PreviewOutcomeSubmitter())
        XCTAssertNil(foreign.selectedOutcome)
        XCTAssertNil(foreign.instrument)
        XCTAssertFalse(foreign.isConfirmEnabled)
    }

    func testContextAndOutcomeSwitchUseMarketTokensAndRejectAnUnknownToken() throws {
        let market = makeMarket(outcomes: [
            Outcome(id: "a", title: "Alpha", price: 0.5),
            Outcome(id: "b", title: "Beta", price: 0.3),
            Outcome(id: "c", title: "Gamma", price: 0.2)
        ])
        let stale = Outcome(id: "b", title: "Old label", price: 0.9)
        let context = TradeSheetContext(market: market, outcome: stale, initialDollars: 5)
        let model = TradeSheetViewModel(context: context, submitter: PreviewOutcomeSubmitter())
        XCTAssertEqual(model.selectedOutcome?.price, 0.3)
        XCTAssertEqual(model.instrument?.outcome, "Beta")
        model.setOutcome("c")
        XCTAssertEqual(model.instrument?.assetID, "c")
        model.setSide(.yes)
        XCTAssertEqual(model.instrument?.assetID, "c")
        model.setOutcome("unknown")
        XCTAssertEqual(model.instrument?.assetID, "c")
        XCTAssertNotEqual(context.id, TradeSheetContext(market: market, outcome: market.outcomes[1], initialDollars: 25).id)
    }

    func testThreeChoicesIncludingYesAndNoKeepTheThirdOutcomeInThePicker() {
        let market = makeMarket(outcomes: [
            Outcome(id: "yes-token", title: "Yes", price: 0.4),
            Outcome(id: "no-token", title: "No", price: 0.4),
            Outcome(id: "other-token", title: "Other", price: 0.2)
        ])
        let model = TradeSheetViewModel(market: market, outcome: market.outcomes[2], submitter: PreviewOutcomeSubmitter())
        XCTAssertEqual(model.outcomeChoices.map(\.id), ["yes-token", "no-token", "other-token"])
        XCTAssertEqual(model.instrument?.assetID, "other-token")
    }

    private func makeMarket(outcomes: [Outcome], active: Bool = true, resolved: Bool = false) -> Market {
        Market(id: "market", question: "Which choice?", slug: "choices", outcomes: outcomes, volume: 0,
               liquidity: 0, endDate: nil, isResolved: resolved, isActive: active, imageURL: nil)
    }
}

private struct PreviewOutcomeSubmitter: TradeSubmitting {
    func submit(marketID: String, side: TradingDomain.TradeSide, amountUSD: Decimal, priceCents: Decimal) async throws -> TradeReceipt {
        TradeReceipt(simulated: true, shares: 0)
    }
}
