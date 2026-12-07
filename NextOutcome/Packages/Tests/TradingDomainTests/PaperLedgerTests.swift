import XCTest
import TradingDomain

final class PaperLedgerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 100)
    private var instrument: PaperInstrument { .init(marketID: "m", assetID: "token", title: "Question", outcome: "Up") }
    private func quote(_ action: PaperOrderAction, price: Decimal, quantity: Decimal = 10_000, time: TimeInterval = 100, settlement: Bool = false) -> PaperQuote {
        PaperQuote(instrumentID: instrument.id, action: action, levels: [.init(price: price, quantity: quantity)],
                   indicativePrice: price, timestamp: Date(timeIntervalSince1970: time), settlement: settlement)
    }
    func testBuyThenPartialSaleThenCloseConservesCashAndCost() throws {
        let (bought, _) = try PaperLedger.buy(PaperAccountSnapshot(), instrument: instrument, amountUSD: 100, quote: quote(.buy, price: Decimal(string: "0.5")!), now: now)
        XCTAssertEqual(bought.cashUSD, 9900); XCTAssertEqual(bought.positions[0].quantity, 200); XCTAssertEqual(bought.positions[0].costUSD, 100)
        let (partial, sale) = try PaperLedger.sell(bought, instrumentID: instrument.id, quantity: 50, quote: quote(.sell, price: Decimal(string: "0.6")!), now: now)
        XCTAssertEqual(partial.cashUSD, 9930); XCTAssertEqual(partial.positions[0].quantity, 150)
        XCTAssertEqual(partial.positions[0].costUSD, 75); XCTAssertEqual(sale.realizedPnL, 5)
        let (closed, close) = try PaperLedger.sell(partial, instrumentID: instrument.id, quantity: nil, quote: quote(.sell, price: Decimal(string: "0.4")!), now: now)
        XCTAssertEqual(closed.cashUSD, 9990); XCTAssertTrue(closed.positions.isEmpty)
        XCTAssertEqual(close.realizedPnL, -15); XCTAssertEqual(closed.realizedPnL, -10); XCTAssertEqual(closed.fills.count, 3)
    }
    func testRejectsOverBudgetAndStaleQuotes() {
        XCTAssertThrowsError(try PaperLedger.buy(.init(cashUSD: 1), instrument: instrument, amountUSD: 2, quote: quote(.buy, price: Decimal(string: "0.5")!), now: now)) {
            XCTAssertEqual($0 as? PaperTradingError, .insufficientFunds)
        }
        XCTAssertThrowsError(try PaperLedger.buy(.init(), instrument: instrument, amountUSD: 2, quote: quote(.buy, price: Decimal(string: "0.5")!, time: 80), now: now)) {
            XCTAssertEqual($0 as? PaperTradingError, .staleQuote)
        }
    }
    func testWalksRealDepthAndRejectsInsufficientDepthWithoutPartialMutation() throws {
        let depth = PaperQuote(instrumentID: instrument.id, action: .buy,
            levels: [.init(price: Decimal(string: "0.4")!, quantity: 10), .init(price: Decimal(string: "0.5")!, quantity: 20)],
            indicativePrice: Decimal(string: "0.45"), timestamp: now)
        let (account, fill) = try PaperLedger.buy(.init(), instrument: instrument, amountUSD: 9, quote: depth, now: now)
        XCTAssertEqual(fill.quantity, 20); XCTAssertEqual(fill.amountUSD, 9); XCTAssertEqual(account.cashUSD, 9991)
        XCTAssertThrowsError(try PaperLedger.buy(.init(), instrument: instrument, amountUSD: 15, quote: depth, now: now)) {
            XCTAssertEqual($0 as? PaperTradingError, .noLiquidity)
        }
    }
    func testVerifiedLosingSettlementClosesForZeroWithoutInventingLiquidity() throws {
        let (bought, _) = try PaperLedger.buy(.init(), instrument: instrument, amountUSD: 100, quote: quote(.buy, price: Decimal(string: "0.5")!), now: now)
        let (settled, fill) = try PaperLedger.sell(bought, instrumentID: instrument.id, quantity: nil, quote: quote(.sell, price: 0, settlement: true), now: now)
        XCTAssertEqual(settled.cashUSD, 9900); XCTAssertEqual(settled.realizedPnL, -100)
        XCTAssertTrue(settled.positions.isEmpty); XCTAssertTrue(fill.settlement)
    }
}
