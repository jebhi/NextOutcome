import XCTest
@testable import TradingDomain

final class PaperPerpetualLedgerTests: XCTestCase {
    private let now = Date()
    private var instrument: PaperInstrument { .init(marketID: "perp:1", assetID: "1", title: "BTC", outcome: "Long", kind: .perpetual) }
    private func quote(_ instrument: PaperInstrument, _ action: PaperOrderAction, _ price: Decimal) -> PaperQuote {
        .init(instrumentID: instrument.id, action: action, levels: [], indicativePrice: price, timestamp: now.addingTimeInterval(-2))
    }
    private func open(_ side: PaperPerpetualSide = .long, leverage: Int = 10, takeProfit: Decimal? = nil, stopLoss: Decimal? = nil, account: PaperAccountSnapshot = .init()) throws -> PaperAccountSnapshot {
        try PaperPerpetualLedger.open(account, order: .init(instrument: instrument, side: side, marginUSD: 100, leverage: leverage,
            takeProfitPrice: takeProfit, stopLossPrice: stopLoss), quote: quote(instrument, .buy, 100), now: now).0
    }
    func testLongMarginAndFeesConserveEquityAcrossOpenAndClose() throws {
        let opened = try open()
        let position = try XCTUnwrap(opened.positions.first)
        XCTAssertEqual(position.quantity, 10)
        XCTAssertEqual(position.costUSD, 100)
        XCTAssertEqual(position.averagePrice, 100)
        XCTAssertEqual(opened.cashUSD, Decimal(string: "9899.5"))
        XCTAssertEqual(opened.realizedPnL, Decimal(string: "-0.5"))
        let closed = try PaperPerpetualLedger.close(opened, instrumentID: position.id, quote: quote(position.instrument, .sell, 110), now: now).0
        XCTAssertEqual(closed.cashUSD, Decimal(string: "10098.95"))
        XCTAssertEqual(closed.realizedPnL, Decimal(string: "98.95"))
        XCTAssertTrue(closed.positions.isEmpty)
    }
    func testShortProfitsWhenTheMarkFallsAndCanCoexistWithALong() throws {
        let opened = try open(.short)
        let position = try XCTUnwrap(opened.positions.first)
        XCTAssertEqual(position.perpetual?.side, .short)
        XCTAssertEqual(position.equity(at: 90), Decimal(string: "199.55"))
        let closed = try PaperPerpetualLedger.close(opened, instrumentID: position.id, quote: quote(position.instrument, .sell, 90), now: now).0
        XCTAssertEqual(closed.cashUSD, Decimal(string: "10099.05"))
        XCTAssertEqual(closed.realizedPnL, Decimal(string: "99.05"))
        let hedged = try open(.short, account: open(.long))
        XCTAssertEqual(hedged.positions.count, 2)
        XCTAssertNotEqual(hedged.positions[0].id, hedged.positions[1].id)
    }
    func testPartialCloseReleasesOnlyProportionalMarginAndPreservesLiquidationPrice() throws {
        let opened = try open()
        let position = try XCTUnwrap(opened.positions.first)
        let initialLiquidation = position.perpetual?.liquidationPrice
        let partial = try PaperPerpetualLedger.close(opened, instrumentID: position.id, quantity: 4, quote: quote(position.instrument, .sell, 105), now: now).0
        XCTAssertEqual(partial.positions[0].quantity, 6)
        XCTAssertEqual(partial.positions[0].perpetual?.quantity, 6)
        XCTAssertEqual(partial.positions[0].costUSD, 60)
        XCTAssertEqual(partial.positions[0].perpetual?.marginUSD, 60)
        let remainingLiquidation = try XCTUnwrap(partial.positions[0].perpetual?.liquidationPrice)
        let beforeLiquidation = try XCTUnwrap(initialLiquidation)
        XCTAssertLessThan(abs(remainingLiquidation - beforeLiquidation), Decimal(string: "0.000000000000000001")!)
        let closed = try PaperPerpetualLedger.close(partial, instrumentID: position.id, quote: quote(position.instrument, .sell, 105), now: now).0
        XCTAssertEqual(closed.cashUSD, Decimal(string: "10048.975"))
        XCTAssertEqual(closed.realizedPnL, Decimal(string: "48.975"))
    }
    func testBalanceMustCoverOpeningFeeAndLeverageIsLimitedToOneThroughOneHundred() throws {
        XCTAssertThrowsError(try open(account: .init(cashUSD: 100))) { XCTAssertEqual($0 as? PaperTradingError, .insufficientFunds) }
        for leverage in [0, 101] {
            XCTAssertThrowsError(try open(leverage: leverage)) { XCTAssertEqual($0 as? PaperTradingError, .invalidLeverage) }
        }
        XCTAssertEqual(try open(leverage: 100).positions[0].perpetual?.leverage, 100)
        XCTAssertNil(try open(leverage: 1).positions[0].perpetual?.liquidationPrice)
    }
    func testRiskDirectionAndLiquidationBoundaryAreValidated() throws {
        XCTAssertThrowsError(try open(takeProfit: 99))
        XCTAssertThrowsError(try open(stopLoss: 90))
        XCTAssertThrowsError(try open(.short, takeProfit: 101))
        XCTAssertThrowsError(try open(.short, stopLoss: 111))
        XCTAssertNoThrow(try open(takeProfit: 110, stopLoss: 95))
        XCTAssertNoThrow(try open(.short, takeProfit: 90, stopLoss: 105))
    }
    func testTakeProfitAndStopLossFillAtObservedGapPriceNotAtTheTrigger() throws {
        for (side, tp, sl, mark, trigger): (PaperPerpetualSide, Decimal, Decimal, Decimal, PaperPerpetualRiskTrigger) in [
            (.long, 110, 95, 112, .takeProfit), (.long, 110, 95, 94, .stopLoss),
            (.short, 90, 105, 89, .takeProfit), (.short, 90, 105, 106, .stopLoss)
        ] {
            let opened = try open(side, takeProfit: tp, stopLoss: sl)
            let (closed, fills) = try PaperPerpetualLedger.processRisk(opened, marks: [.init(assetID: "1", price: mark, timestamp: now)], now: now)
            let fill = try XCTUnwrap(fills.first)
            XCTAssertTrue(closed.positions.isEmpty)
            XCTAssertEqual(fill.averagePrice, mark)
            XCTAssertEqual(fill.perpetual?.riskTrigger, trigger)
            XCTAssertEqual(fill.perpetual?.triggerPrice, trigger == .takeProfit ? tp : sl)
        }
    }
    func testLiquidationHasPriorityAndADeepGapCannotSpendOtherCash() throws {
        for (side, stop, mark): (PaperPerpetualSide, Decimal, Decimal) in [(.long, 95, 50), (.short, 105, 200)] {
            let opened = try open(side, stopLoss: stop)
            let freeCash = opened.cashUSD
            let (closed, fills) = try PaperPerpetualLedger.processRisk(opened, marks: [.init(assetID: "1", price: mark, timestamp: now)], now: now)
            XCTAssertEqual(fills.first?.perpetual?.riskTrigger, .liquidation)
            XCTAssertEqual(fills.first?.realizedPnL, -100)
            XCTAssertEqual(closed.cashUSD, freeCash)
            XCTAssertGreaterThanOrEqual(closed.cashUSD, 0)
            XCTAssertTrue(closed.positions.isEmpty)
        }
    }
    func testATickCrossingCannotDisappearBehindALaterReboundInTheSameBatch() throws {
        let opened = try open(stopLoss: 95)
        let values: [PaperPerpetualMark] = [.init(assetID: "1", price: 100, timestamp: now), .init(assetID: "1", price: 94, timestamp: now.addingTimeInterval(-1))]
        let (closed, fills) = try PaperPerpetualLedger.processRisk(opened, marks: values, now: now)
        XCTAssertTrue(closed.positions.isEmpty)
        XCTAssertEqual(fills.count, 1)
        XCTAssertEqual(fills[0].averagePrice, 94)
    }
    func testOldOrPreEntryMarksCannotTriggerANewPosition() throws {
        let opened = try open(stopLoss: 95)
        XCTAssertThrowsError(try PaperPerpetualLedger.processRisk(opened, marks: [.init(assetID: "1", price: 50, timestamp: now.addingTimeInterval(-30))], now: now))
        let unchanged = try PaperPerpetualLedger.processRisk(opened, marks: [.init(assetID: "1", price: 50, timestamp: now.addingTimeInterval(-3))], now: now)
        XCTAssertTrue(unchanged.1.isEmpty)
        XCTAssertEqual(unchanged.0.positions.count, 1)
    }
    func testMovingAStopAboveEntryCanProtectProfitUsingTheCurrentMark() throws {
        let opened = try open(takeProfit: 110, stopLoss: 95)
        let position = try XCTUnwrap(opened.positions.first)
        let updated = try PaperPerpetualLedger.updateRisk(opened, instrumentID: position.id, takeProfitPrice: 120, stopLossPrice: 102,
            quote: quote(position.instrument, .sell, 105), now: now)
        XCTAssertEqual(updated.cashUSD, opened.cashUSD)
        XCTAssertEqual(updated.fills.count, opened.fills.count)
        let closed = try PaperPerpetualLedger.processRisk(updated, marks: [.init(assetID: "1", price: 101, timestamp: now)], now: now)
        XCTAssertEqual(closed.1.first?.perpetual?.riskTrigger, .stopLoss)
        XCTAssertEqual(closed.1.first?.perpetual?.triggerPrice, 102)
        XCTAssertGreaterThan(closed.1.first?.realizedPnL ?? 0, 0)
    }
}
