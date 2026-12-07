//
//  TradeSheetViewModelTests.swift
//  NextOutcome
//

import XCTest
@testable import MarketsPresentation
import MarketsDomain
import TradingDomain
import TradingPresentation

private struct StubTradeSubmitter: TradeSubmitting {
    func submit(marketID: String, side: TradingDomain.TradeSide, amountUSD: Decimal, priceCents: Decimal) async throws -> TradeReceipt {
        TradeReceipt(simulated: true, shares: 0)
    }
}

@MainActor
final class TradeSheetViewModelTests: XCTestCase {
    private func makeMarket() -> Market {
        Market(
            id: "m1",
            question: "Will it happen?",
            slug: "will-it-happen",
            outcomes: [
                Outcome(id: "y", title: "Yes", price: 0.5),
                Outcome(id: "n", title: "No", price: 0.5)
            ],
            volume: 0,
            liquidity: 0,
            endDate: nil,
            isResolved: false,
            imageURL: nil
        )
    }

    private func makeVM() -> TradeSheetViewModel {
        TradeSheetViewModel(market: makeMarket(), side: .yes, submitter: StubTradeSubmitter())
    }

    /// The crypto live screen's $5/$25/$100 tiles are what place the bet, so the sheet
    /// they open must already hold that stake — the user only confirms.
    func test_initialDollars_prefillsTheAmount() {
        let vm = TradeSheetViewModel(
            market: makeMarket(), side: .yes, submitter: StubTradeSubmitter(), initialDollars: 25
        )

        XCTAssertEqual(vm.amountDisplay, "$25")
        XCTAssertEqual(vm.amountUSD, 25)
    }

    /// A pre-filled amount is still editable: backspace removes digits from it.
    func test_prefilledAmount_staysEditable() {
        let vm = TradeSheetViewModel(
            market: makeMarket(), side: .yes, submitter: StubTradeSubmitter(), initialDollars: 50
        )

        vm.backspace()

        XCTAssertEqual(vm.amountDisplay, "$5")
        XCTAssertEqual(vm.amountUSD, 5)
    }

    /// Inputting "1" produces $1 (whole dollars first, not $0.01).
    func test_appendDigit_inputsWholeDollarsFirst() {
        let vm = makeVM()

        XCTAssertEqual(vm.amountDisplay, "$0")

        vm.appendDigit(1)
        XCTAssertEqual(vm.amountDisplay, "$1")
        XCTAssertEqual(vm.amountUSD, 1)
        XCTAssertEqual(vm.amountCents, 100)

        vm.appendDigit(5)
        XCTAssertEqual(vm.amountDisplay, "$15")
        XCTAssertEqual(vm.amountUSD, 15)
        XCTAssertEqual(vm.amountCents, 1500)
    }

    /// Tapping "." transitions to cent entry.
    func test_appendDecimal_allowsCentsInput() {
        let vm = makeVM()

        vm.appendDigit(1)
        vm.appendDecimal()
        XCTAssertEqual(vm.amountDisplay, "$1.")

        vm.appendDigit(5)
        XCTAssertEqual(vm.amountDisplay, "$1.5")
        XCTAssertEqual(vm.amountUSD, Decimal(string: "1.50"))
        XCTAssertEqual(vm.amountCents, 150)

        vm.appendDigit(2)
        XCTAssertEqual(vm.amountDisplay, "$1.52")
        XCTAssertEqual(vm.amountUSD, Decimal(string: "1.52"))
        XCTAssertEqual(vm.amountCents, 152)

        // Additional digits beyond 2 decimal places are ignored.
        vm.appendDigit(9)
        XCTAssertEqual(vm.amountDisplay, "$1.52")
        XCTAssertEqual(vm.amountCents, 152)
    }

    /// Tapping "." on an empty pad starts "$0.".
    func test_appendDecimal_onEmptyPad_startsZeroDecimal() {
        let vm = makeVM()

        vm.appendDecimal()
        XCTAssertEqual(vm.amountDisplay, "$0.")

        vm.appendDigit(5)
        XCTAssertEqual(vm.amountDisplay, "$0.5")
        XCTAssertEqual(vm.amountUSD, Decimal(string: "0.50"))
        XCTAssertEqual(vm.amountCents, 50)

        // Duplicate "." is ignored
        vm.appendDecimal()
        XCTAssertEqual(vm.amountDisplay, "$0.5")
    }

    /// Backspacing removes decimals and digits sequentially.
    func test_backspace_removesDecimalsAndDigitsSequentially() {
        let vm = makeVM()

        vm.appendDigit(1)
        vm.appendDecimal()
        vm.appendDigit(5)
        vm.appendDigit(2)
        XCTAssertEqual(vm.amountDisplay, "$1.52")

        vm.backspace()
        XCTAssertEqual(vm.amountDisplay, "$1.5")
        XCTAssertEqual(vm.amountCents, 150)

        vm.backspace()
        XCTAssertEqual(vm.amountDisplay, "$1.")
        XCTAssertEqual(vm.amountCents, 100)

        vm.backspace()
        XCTAssertEqual(vm.amountDisplay, "$1")
        XCTAssertEqual(vm.amountCents, 100)

        vm.backspace()
        XCTAssertEqual(vm.amountDisplay, "$0")
        XCTAssertEqual(vm.amountCents, 0)
    }

    func test_addAmount_accumulatesWholeDollars() {
        let vm = makeVM()

        vm.addAmount(1)
        vm.addAmount(10)
        vm.addAmount(100)

        XCTAssertEqual(vm.amountCents, 111_00)
        XCTAssertEqual(vm.amountDisplay, "$111")
    }

    func test_addAmount_respectsCeiling() {
        let vm = makeVM()

        // 100_000_00 cents = $100,000 ceiling. Two +$100k adds: the first lands exactly
        // on the ceiling, the second must be rejected.
        vm.addAmount(100_000)
        XCTAssertEqual(vm.amountCents, 100_000_00)
        vm.addAmount(100_000)
        XCTAssertEqual(vm.amountCents, 100_000_00, "add that overflows the ceiling must be rejected")
    }

    func test_setSide_switchesOutcomeWithoutUsingTheDisplayedPriceAsAQuote() {
        let vm = makeVM()

        XCTAssertEqual(vm.side, .yes)
        vm.setSide(.no)

        XCTAssertEqual(vm.side, .no)
        XCTAssertEqual(vm.outcomeTitle, "Against")
        XCTAssertEqual(vm.selectedOutcome?.id, "n")
        XCTAssertEqual(vm.priceCents, 0)
        XCTAssertFalse(vm.isConfirmEnabled)
    }

    func test_confirmWithoutAPaperAccountOrCurrentQuoteDoesNotClaimSuccess() async {
        let vm = makeVM()
        vm.addAmount(10)

        await vm.confirm()

        XCTAssertEqual(vm.phase, .entering)
        XCTAssertNil(vm.fill)
    }

    func testCanonicalEditingStatePreservesPrecisionAndBuyVersusSellUnits() {
        let vm = makeVM()
        XCTAssertEqual(vm.entryInput, ""); XCTAssertEqual(vm.entryPrefix, "$")
        vm.appendDigit(1); vm.appendDecimal(); vm.appendDigit(5)
        XCTAssertEqual(vm.entryInput, "1.5")
        XCTAssertEqual(vm.amountUSD, Decimal(string: "1.50"))
        vm.appendDigit(0)
        XCTAssertEqual(vm.entryInput, "1.50")
        XCTAssertEqual(vm.amountCents, 150)
        vm.setAction(.sell)
        XCTAssertEqual(vm.entryPrefix, "")
        XCTAssertEqual(vm.entryInput, "1.50")
        XCTAssertEqual(vm.entryDisplay, "1.50")
        XCTAssertEqual(vm.entryMaxDecimals, 2)
        XCTAssertNil(vm.payoutValue)
        vm.setAction(.buy)
        XCTAssertEqual(vm.entryDisplay, "$1.50")
        XCTAssertEqual(vm.amountCents, 150, "presentation does not change the existing ledger precision")
    }

    func testUnavailableAndSideActionChangesKeepPayoutNullableNotAFakeZero() {
        let vm = makeVM(); vm.addAmount(10)
        XCTAssertNil(vm.payoutValue)
        vm.setSide(.no)
        XCTAssertNil(vm.payoutValue)
        vm.setAction(.sell)
        XCTAssertNil(vm.payoutValue)
        vm.clear()
        XCTAssertNil(vm.payoutValue)
        XCTAssertEqual(vm.entryInput, "")
    }

    func testInvalidKeypadDigitsCannotCorruptCanonicalInput() {
        let vm = makeVM()
        vm.appendDigit(-1); vm.appendDigit(10)
        XCTAssertEqual(vm.entryInput, ""); XCTAssertEqual(vm.amountCents, 0)
        vm.appendDigit(9)
        XCTAssertEqual(vm.entryInput, "9"); XCTAssertEqual(vm.amountCents, 900)
    }

    func test_clear_resetsAmount() {
        let vm = makeVM()

        vm.addAmount(100)
        vm.clear()

        XCTAssertEqual(vm.amountCents, 0)
        XCTAssertEqual(vm.amountDisplay, "$0")
    }

    func testQuoteArrivingDuringDismissalDoesNotChangeTheSheet() async {
        let engine = DeferredTradeQuote()
        let vm = makeVM()
        vm.prepare(PaperAccountModel(engine: engine))
        let refresh = Task { await vm.refreshQuote() }
        await engine.waitUntilRequested()

        vm.setPresentationActive(false)
        await engine.finish(succeeds: true)
        await refresh.value

        XCTAssertNil(vm.quote)
        XCTAssertNil(vm.errorMessage)
    }

    func testQuoteFailureDuringDismissalDoesNotChangeTheSheet() async {
        let engine = DeferredTradeQuote()
        let vm = makeVM()
        vm.prepare(PaperAccountModel(engine: engine))
        let refresh = Task { await vm.refreshQuote() }
        await engine.waitUntilRequested()

        vm.setPresentationActive(false)
        await engine.finish(succeeds: false)
        await refresh.value

        XCTAssertNil(vm.quote)
        XCTAssertNil(vm.errorMessage)
    }

    func testCancelledDismissalRejectsTheOldQuoteAndAcceptsANewRequest() async {
        let engine = DeferredTradeQuote()
        let vm = makeVM()
        vm.prepare(PaperAccountModel(engine: engine))
        let oldRefresh = Task { await vm.refreshQuote() }
        await engine.waitUntilRequested()

        vm.setPresentationActive(false)
        vm.setPresentationActive(true)
        await engine.finish(succeeds: true)
        await oldRefresh.value
        XCTAssertNil(vm.quote, "A request from before the cancelled transition is obsolete")

        let freshRefresh = Task { await vm.refreshQuote() }
        await engine.waitUntilRequested()
        await engine.finish(succeeds: true)
        await freshRefresh.value
        XCTAssertEqual(vm.quote?.indicativePrice, Decimal(string: "0.4"))
        XCTAssertNil(vm.errorMessage)
    }
}

private actor DeferredTradeQuote: PaperTrading {
    private var pending: CheckedContinuation<PaperQuote, Error>?
    private var requestWaiter: CheckedContinuation<Void, Never>?
    private var instrumentID = ""
    private var action: PaperOrderAction = .buy

    func quote(instrument: PaperInstrument, action: PaperOrderAction) async throws -> PaperQuote {
        self.instrumentID = instrument.id
        self.action = action
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            requestWaiter?.resume()
            requestWaiter = nil
        }
    }

    func waitUntilRequested() async {
        if pending != nil { return }
        await withCheckedContinuation { requestWaiter = $0 }
    }

    func finish(succeeds: Bool) {
        let continuation = pending
        pending = nil
        if succeeds {
            continuation?.resume(returning: PaperQuote(instrumentID: instrumentID, action: action,
                levels: [], indicativePrice: Decimal(string: "0.4"), timestamp: Date()))
        } else {
            continuation?.resume(throwing: PaperTradingError.quoteUnavailable)
        }
    }

    nonisolated func snapshots() -> AsyncStream<PaperAccountSnapshot> { AsyncStream { $0.finish() } }
    func snapshot() async throws -> PaperAccountSnapshot { PaperAccountSnapshot() }
    func buy(instrument: PaperInstrument, amountUSD: Decimal) async throws -> PaperFill { throw UnexpectedCall.unused }
    func sell(instrumentID: String, quantity: Decimal?) async throws -> PaperFill { throw UnexpectedCall.unused }
    func addCash(_ amountUSD: Decimal) async throws { throw UnexpectedCall.unused }
    func reset() async throws { throw UnexpectedCall.unused }
    func openPerpetual(_ order: PaperPerpetualOrder) async throws -> PaperFill { throw UnexpectedCall.unused }
    func updatePerpetualRisk(instrumentID: String, takeProfitPrice: Decimal?, stopLossPrice: Decimal?) async throws { throw UnexpectedCall.unused }
    func processPerpetualRisk(marks: [PaperPerpetualMark]) async throws -> [PaperFill] { throw UnexpectedCall.unused }
    func refreshPerpetualRisk() async throws -> [PaperPerpetualMark] { throw UnexpectedCall.unused }
    private enum UnexpectedCall: Error { case unused }
}
