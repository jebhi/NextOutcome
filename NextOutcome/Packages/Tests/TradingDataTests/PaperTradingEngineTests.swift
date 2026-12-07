import XCTest
import TradingDomain
@testable import TradingData

final class PaperTradingEngineTests: XCTestCase {
    private var instrument: PaperInstrument { .init(marketID: "m", assetID: "token", title: "Question", outcome: "Up") }
    private func temporaryFile() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("paper.json") }
    private func make(_ url: URL) -> PaperTradingEngine {
        PaperTradingEngine(fileURL: url) { instrument, action in
            try await Task.sleep(nanoseconds: 10_000_000)
            return PaperQuote(instrumentID: instrument.id, action: action, levels: [.init(price: Decimal(string: "0.5")!, quantity: 1_000_000)], indicativePrice: Decimal(string: "0.5"), timestamp: Date())
        }
    }
    func testRestoresBalancePositionsAndHistoryFromDisk() async throws {
        let url = temporaryFile(); let engine = make(url)
        _ = try await engine.buy(instrument: instrument, amountUSD: 100)
        let restored = try await make(url).snapshot()
        XCTAssertEqual(restored.cashUSD, 9900); XCTAssertEqual(restored.positions[0].quantity, 200); XCTAssertEqual(restored.fills.count, 1)
    }
    func testConcurrentOrdersCannotSpendTheSameCashTwice() async throws {
        let engine = make(temporaryFile())
        let instrument = instrument
        let accepted = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<2 { group.addTask { (try? await engine.buy(instrument: instrument, amountUSD: 6000)) != nil } }
            var count = 0
            for await result in group { if result { count += 1 } }
            return count
        }
        let account = try await engine.snapshot()
        XCTAssertEqual(accepted, 1); XCTAssertEqual(account.cashUSD, 4000); XCTAssertEqual(account.fills.count, 1)
    }
    func testUnavailableQuoteDoesNotCreateFakeFill() async throws {
        let engine = PaperTradingEngine(fileURL: temporaryFile()) { _, _ in throw PaperTradingError.quoteUnavailable }
        do { _ = try await engine.buy(instrument: instrument, amountUSD: 100); XCTFail("Should reject an unavailable quote") }
        catch { XCTAssertEqual(error as? PaperTradingError, .quoteUnavailable) }
        let account = try await engine.snapshot()
        XCTAssertEqual(account.cashUSD, 10_000); XCTAssertTrue(account.fills.isEmpty)
    }
    func testSaveFailureDoesNotPublishAFillOrOverwriteExistingFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("not-a-folder")
        try Data("existing".utf8).write(to: url)
        let engine = make(url.appendingPathComponent("paper.json"))
        do { _ = try await engine.buy(instrument: instrument, amountUSD: 100); XCTFail("Must reject unwritable storage") }
        catch { XCTAssertEqual(error as? PaperTradingError, .storageUnavailable) }
        XCTAssertEqual(try String(contentsOf: url), "existing")
    }
}
