import XCTest
import TradingDomain
@testable import TradingData

private actor PerpetualTestMark {
    var value: Decimal = 100
    func set(_ value: Decimal) { self.value = value }
    func price() -> Decimal { value }
}
final class PaperPerpetualEngineTests: XCTestCase {
    private var instrument: PaperInstrument { .init(marketID: "perp:1", assetID: "1", title: "BTC", outcome: "Long", kind: .perpetual) }
    private func temporaryFile() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("paper.json") }
    private func engine(_ file: URL, mark: PerpetualTestMark = .init()) -> PaperTradingEngine {
        PaperTradingEngine(fileURL: file) { instrument, action in
            try await Task.sleep(nanoseconds: 1_000_000)
            let price = await mark.price()
            return .init(instrumentID: instrument.id, action: action, levels: [], indicativePrice: price, timestamp: Date())
        }
    }
    private func order(margin: Decimal = 100, leverage: Int = 10, side: PaperPerpetualSide = .long) -> PaperPerpetualOrder {
        .init(instrument: instrument, side: side, marginUSD: margin, leverage: leverage,
              takeProfitPrice: side == .long ? 110 : 90, stopLossPrice: side == .long ? 95 : 105)
    }
    func testConcurrentLeveragedOrdersIncludeFeesAndCannotDoubleSpendMargin() async throws {
        let engine = engine(temporaryFile()); let order = order(margin: 6000, leverage: 100)
        // Use valid risk limits for 100x: a stop loss cannot be beyond its liquidation price.
        let request = PaperPerpetualOrder(instrument: order.instrument, side: .long, marginUSD: 6000, leverage: 100)
        let accepted = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<2 { group.addTask { (try? await engine.openPerpetual(request)) != nil } }
            var count = 0; for await result in group { if result { count += 1 } }; return count
        }
        let account = try await engine.snapshot()
        XCTAssertEqual(accepted, 1)
        XCTAssertEqual(account.cashUSD, 3700)
        XCTAssertEqual(account.positions.count, 1)
        XCTAssertEqual(account.realizedPnL, -300)
    }
    func testPerpetualTermsAndRiskFillsPersistAcrossRestart() async throws {
        let file = temporaryFile(); let engine = engine(file)
        _ = try await engine.openPerpetual(order(side: .short))
        let restarted = self.engine(file)
        let restored = try await restarted.snapshot()
        XCTAssertEqual(restored.positions[0].perpetual?.side, .short)
        XCTAssertEqual(restored.positions[0].perpetual?.leverage, 10)
        XCTAssertEqual(restored.positions[0].perpetual?.takeProfitPrice, 90)
        XCTAssertEqual(restored.positions[0].perpetual?.stopLossPrice, 105)
        _ = try await restarted.processPerpetualRisk(marks: [.init(assetID: "1", price: 89, timestamp: Date())])
        let closed = try await self.engine(file).snapshot()
        XCTAssertTrue(closed.positions.isEmpty)
        XCTAssertEqual(closed.fills.first?.perpetual?.riskTrigger, .takeProfit)
        XCTAssertEqual(closed.fills.first?.perpetual?.triggerPrice, 90)
        XCTAssertEqual(closed.fills.first?.averagePrice, 89)
    }
    func testSchemaOneCashBackedPerpetualPositionMigratesWithoutAHistoryFee() async throws {
        let file = temporaryFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy = PaperAccountSnapshot(cashUSD: 9900, positions: [.init(instrument: instrument, quantity: 1, costUSD: 100)])
        try JSONEncoder().encode(legacy).write(to: file)
        let account = try await engine(file).snapshot()
        XCTAssertEqual(account.schemaVersion, 1)
        XCTAssertEqual(account.cashUSD, 9900)
        XCTAssertEqual(account.realizedPnL, 0)
        XCTAssertEqual(account.positions[0].perpetual?.side, .long)
        XCTAssertEqual(account.positions[0].perpetual?.leverage, 1)
        XCTAssertEqual(account.positions[0].perpetual?.entryPrice, 100)
        XCTAssertNil(account.positions[0].perpetual?.liquidationPrice)
        XCTAssertTrue(account.fills.isEmpty)
    }
    func testRestRiskMonitorExecutesWithoutAVisibleDetailScreen() async throws {
        let mark = PerpetualTestMark(); let engine = engine(temporaryFile(), mark: mark)
        _ = try await engine.openPerpetual(order())
        await mark.set(112)
        let values = try await engine.refreshPerpetualRisk()
        XCTAssertEqual(values.first?.price, 112)
        let closed = try await engine.snapshot()
        XCTAssertTrue(closed.positions.isEmpty)
        XCTAssertEqual(closed.fills.first?.perpetual?.riskTrigger, .takeProfit)
    }
    func testConcurrentRiskAndManualCloseCannotCloseTheSamePositionTwice() async throws {
        let mark = PerpetualTestMark(); let engine = engine(temporaryFile(), mark: mark)
        let openFill = try await engine.openPerpetual(order())
        await mark.set(94)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = try? await engine.sell(instrumentID: openFill.instrument.id, quantity: nil) }
            group.addTask { _ = try? await engine.refreshPerpetualRisk() }
        }
        let account = try await engine.snapshot()
        XCTAssertTrue(account.positions.isEmpty)
        XCTAssertEqual(account.fills.filter { $0.action == .sell }.count, 1)
        XCTAssertEqual(account.fills.first?.perpetual?.riskTrigger, .stopLoss)
    }
    func testOlderFreshTickDoesNotUndoAMoreRecentRiskObservation() async throws {
        let engine = engine(temporaryFile())
        _ = try await engine.openPerpetual(order())
        let timestamp = Date()
        _ = try await engine.processPerpetualRisk(marks: [.init(assetID: "1", price: 100, timestamp: timestamp.addingTimeInterval(1))])
        let ignored = try await engine.processPerpetualRisk(marks: [.init(assetID: "1", price: 94, timestamp: timestamp)])
        XCTAssertTrue(ignored.isEmpty)
        let account = try await engine.snapshot()
        XCTAssertEqual(account.positions.count, 1)
    }
    func testDiskFailureCannotPublishOrLoseARiskClosedPosition() async throws {
        let file = temporaryFile(); let engine = engine(file)
        _ = try await engine.openPerpetual(order())
        let before = try await engine.snapshot()
        let folder = file.deletingLastPathComponent()
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(at: folder)
        try Data("blocks directory creation".utf8).write(to: folder)
        do {
            _ = try await engine.processPerpetualRisk(marks: [.init(assetID: "1", price: 94, timestamp: Date())])
            XCTFail("A failed save must not publish a risk fill")
        } catch { XCTAssertEqual(error as? PaperTradingError, .storageUnavailable) }
        let after = try await engine.snapshot()
        XCTAssertEqual(after.positions.count, 1)
        XCTAssertEqual(after.fills.count, before.fills.count)
        XCTAssertEqual(after.cashUSD, before.cashUSD)
    }
    func testUpdatedRiskLimitsPersistAndUseTheCurrentMark() async throws {
        let file = temporaryFile(); let mark = PerpetualTestMark(); let engine = engine(file, mark: mark)
        let fill = try await engine.openPerpetual(order())
        await mark.set(105)
        try await engine.updatePerpetualRisk(instrumentID: fill.instrument.id, takeProfitPrice: 120, stopLossPrice: 102)
        let restored = try await self.engine(file).snapshot()
        XCTAssertEqual(restored.positions[0].perpetual?.stopLossPrice, 102)
        XCTAssertEqual(restored.positions[0].perpetual?.takeProfitPrice, 120)
    }
    func testCancelledRiskPollCannotFillAfterItsQuoteReturns() async throws {
        let file = temporaryFile(); let engine = PaperTradingEngine(fileURL: file) { instrument, action in
            // This provider deliberately finishes even when cancelled, as a network callback can.
            try? await Task.sleep(nanoseconds: 20_000_000)
            return .init(instrumentID: instrument.id, action: action, levels: [], indicativePrice: action == .buy ? 100 : 94, timestamp: Date())
        }
        _ = try await engine.openPerpetual(order())
        let poll = Task { try await engine.refreshPerpetualRisk() }
        poll.cancel()
        _ = try? await poll.value
        let unchanged = try await engine.snapshot()
        XCTAssertEqual(unchanged.positions.count, 1)
        XCTAssertEqual(unchanged.fills.count, 1)
    }
}
