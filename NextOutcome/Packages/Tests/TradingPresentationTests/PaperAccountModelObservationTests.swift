import Foundation
import Observation
import XCTest
import TradingDomain
@testable import TradingPresentation

@MainActor
final class PaperAccountModelObservationTests: XCTestCase {
    func testRepeatedDashboardActivationReusesSnapshotAndRefreshesQuotes() async {
        var snapshot = makeSnapshot()
        let reference = Date(timeIntervalSince1970: 2_000)
        snapshot.fills = [PaperFill(
            id: UUID(), instrument: snapshot.positions[0].instrument, action: .buy,
            quantity: 100, amountUSD: 1_000, averagePrice: 100, realizedPnL: 0,
            date: reference, settlement: false
        )]
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: makeQuote(snapshot, timestamp: reference))
        let model = PaperAccountModel(engine: engine, now: { reference })

        for _ in 0..<3 {
            await model.loadIfNeeded()
            await model.refreshMarks()
        }

        let snapshots = await engine.snapshotRequestCount()
        let quotes = await engine.quoteRequestCount()
        XCTAssertEqual(snapshots, 1, "Returning to the dashboard must reuse the retained ledger snapshot")
        XCTAssertEqual(quotes, 3, "Each activation must still request a current public quote")
        XCTAssertEqual(model.account, snapshot, "Tab activation must preserve positions, cash and fill history")
    }

    func testLoadIfNeededRetriesWhenInitialSnapshotFails() async {
        let snapshot = makeSnapshot()
        let engine = SnapshotPaperTrading(snapshot: snapshot)
        let model = PaperAccountModel(engine: engine)
        await engine.setSnapshotFailure(true)

        await model.loadIfNeeded()
        XCTAssertNil(model.account)
        await engine.setSnapshotFailure(false)
        await model.loadIfNeeded()
        await model.loadIfNeeded()

        let requests = await engine.snapshotRequestCount()
        XCTAssertEqual(requests, 2, "A failed load must retry, then reuse the successful snapshot")
        XCTAssertEqual(model.account, snapshot)
    }

    func testExplicitReloadStillFetchesChangedSnapshotAfterInitialLoad() async {
        let engine = SnapshotPaperTrading(snapshot: makeSnapshot())
        let model = PaperAccountModel(engine: engine)
        await model.loadIfNeeded()
        var changed = makeSnapshot()
        changed.cashUSD = 9_100
        await engine.setSnapshot(changed)

        await model.reload()

        let requests = await engine.snapshotRequestCount()
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(model.account, changed)
    }

    func testCombinedValuationUsesOneClockReadForMixedPositions() async {
        var snapshot = makeSnapshot()
        let prediction = PaperInstrument(marketID: "prediction-market", assetID: "YES", title: "Election", outcome: "Yes")
        snapshot.positions.append(.init(instrument: prediction, quantity: 10, costUSD: 4))
        let reference = Date(timeIntervalSince1970: 2_000)
        let engine = SnapshotPaperTrading(snapshot: snapshot)
        await engine.setQuotes([
            makeQuote(snapshot, timestamp: reference, price: 101),
            .init(instrumentID: prediction.id, action: .sell, levels: [],
                  indicativePrice: Decimal(string: "0.5"), timestamp: reference)
        ])
        var clockReads = 0
        let model = PaperAccountModel(engine: engine, now: { clockReads += 1; return reference })
        await model.loadIfNeeded()
        await model.refreshMarks()
        clockReads = 0

        let valuation = model.valuation

        XCTAssertEqual(valuation?.equityUSD, Decimal(string: "10099.95"))
        XCTAssertEqual(valuation?.unrealizedPnLUSD, Decimal(string: "95.95"))
        XCTAssertEqual(clockReads, 1, "Both summary values must use the same freshness instant")
    }

    func testCombinedValuationRequiresFreshMarksAndUpdatesWithNewQuotes() async {
        let snapshot = makeSnapshot()
        let start = Date(timeIntervalSince1970: 2_000)
        var reference = start
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: makeQuote(snapshot, timestamp: start))
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.loadIfNeeded()
        XCTAssertNil(model.valuation, "Missing quotes must not produce a partial account valuation")
        await model.refreshMarks()
        XCTAssertEqual(model.valuation?.equityUSD, 9_995)
        reference = start.addingTimeInterval(1)
        await engine.setQuote(makeQuote(snapshot, timestamp: reference, price: 101))

        await model.refreshMarks()

        XCTAssertEqual(model.valuation?.equityUSD, Decimal(string: "10094.95"))
        XCTAssertEqual(model.valuation?.unrealizedPnLUSD, Decimal(string: "94.95"))
        reference = reference.addingTimeInterval(PaperLedger.quoteMaxAge + 1)
        XCTAssertNil(model.valuation, "Retained quotes must stop valuing the account when they expire")
        XCTAssertNil(model.equityUSD)
        XCTAssertNil(model.unrealizedPnLUSD)
    }

    func testCombinedValuationForCashOnlyAccount() async {
        let engine = SnapshotPaperTrading(snapshot: .init(cashUSD: 7_000))
        let model = PaperAccountModel(engine: engine)
        await model.loadIfNeeded()

        XCTAssertEqual(model.valuation?.equityUSD, 7_000)
        XCTAssertEqual(model.valuation?.unrealizedPnLUSD, 0)
    }

    func testReloadWithIdenticalSnapshotDoesNotNotifyObservers() async {
        let engine = SnapshotPaperTrading(snapshot: makeSnapshot())
        let model = PaperAccountModel(engine: engine)
        await model.reload()
        let notification = AccountObservationFlag()
        withObservationTracking {
            _ = model.account?.cashUSD
            _ = model.account?.positions.first?.perpetual?.stopLossPrice
        } onChange: {
            notification.set()
        }

        for _ in 0..<3 { await model.reload() }

        XCTAssertFalse(notification.wasSet, "An unchanged account must not invalidate its observers")
        XCTAssertEqual(model.account?.cashUSD, 9_000)
        XCTAssertEqual(model.account?.positions.first?.perpetual?.stopLossPrice, 90)
    }

    func testReloadWithChangedCashNotifiesObservers() async {
        let engine = SnapshotPaperTrading(snapshot: makeSnapshot())
        let model = PaperAccountModel(engine: engine)
        await model.reload()
        let notification = AccountObservationFlag()
        withObservationTracking {
            _ = model.account?.cashUSD
        } onChange: {
            notification.set()
        }
        var changed = makeSnapshot()
        changed.cashUSD = 9_100
        await engine.setSnapshot(changed)

        await model.reload()

        XCTAssertTrue(notification.wasSet, "A changed cash balance must reach account observers")
        XCTAssertEqual(model.account?.cashUSD, 9_100)
    }

    func testReloadWithChangedPositionRiskNotifiesObservers() async {
        let engine = SnapshotPaperTrading(snapshot: makeSnapshot())
        let model = PaperAccountModel(engine: engine)
        await model.reload()
        let notification = AccountObservationFlag()
        withObservationTracking {
            _ = model.account?.positions.first?.perpetual?.stopLossPrice
        } onChange: {
            notification.set()
        }
        var changed = makeSnapshot()
        changed.positions[0].perpetual?.stopLossPrice = 95
        await engine.setSnapshot(changed)

        await model.reload()

        XCTAssertTrue(notification.wasSet, "A changed position risk limit must reach account observers")
        XCTAssertEqual(model.account?.positions.first?.perpetual?.stopLossPrice, 95)
    }

    func testRefreshWithIdenticalQuotesDoesNotNotifyAndKeepsPolling() async {
        let snapshot = makeSnapshot()
        let reference = Date(timeIntervalSince1970: 2_000)
        let quote = makeQuote(snapshot, timestamp: reference)
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: quote)
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.reload()
        await model.refreshMarks()
        let notification = observeMarks(model)

        for _ in 0..<3 { await model.refreshMarks() }

        XCTAssertFalse(notification.wasSet, "Identical quotes must not invalidate account valuations")
        XCTAssertEqual(model.currentMark(quote.instrumentID), 100)
        let requestCount = await engine.quoteRequestCount()
        XCTAssertEqual(requestCount, 4, "Deduplication must preserve quote polling")
    }

    func testRefreshWithNewTimestampPublishesAndExtendsFreshness() async {
        let snapshot = makeSnapshot()
        let start = Date(timeIntervalSince1970: 2_000)
        var reference = start
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: makeQuote(snapshot, timestamp: start))
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.reload()
        await model.refreshMarks()
        let notification = observeMarks(model)
        reference = start.addingTimeInterval(10)
        let newer = makeQuote(snapshot, timestamp: reference)
        await engine.setQuote(newer)

        await model.refreshMarks()

        XCTAssertTrue(notification.wasSet, "An unchanged price with a new timestamp must reach observers")
        XCTAssertEqual(model.marks[newer.instrumentID]?.timestamp, newer.timestamp)
        reference = start.addingTimeInterval(PaperLedger.quoteMaxAge + 1)
        XCTAssertEqual(model.currentMark(newer.instrumentID), 100)
    }

    func testRefreshWithChangedPriceAtSameTimestampNotifiesObservers() async {
        let snapshot = makeSnapshot()
        let reference = Date(timeIntervalSince1970: 2_000)
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: makeQuote(snapshot, timestamp: reference))
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.reload()
        await model.refreshMarks()
        let notification = observeMarks(model)
        let changed = makeQuote(snapshot, timestamp: reference, price: 101)
        await engine.setQuote(changed)

        await model.refreshMarks()

        XCTAssertTrue(notification.wasSet)
        XCTAssertEqual(model.currentMark(changed.instrumentID), 101)
    }

    func testRefreshPublishesDepthAndSettlementChanges() async {
        let snapshot = makeSnapshot()
        let reference = Date(timeIntervalSince1970: 2_000)
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: makeQuote(snapshot, timestamp: reference))
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.reload()
        await model.refreshMarks()
        let changes = [
            makeQuote(snapshot, timestamp: reference, quantity: 20),
            makeQuote(snapshot, timestamp: reference, quantity: 20, settlement: true)
        ]

        for quote in changes {
            let notification = observeMarks(model)
            await engine.setQuote(quote)
            await model.refreshMarks()
            XCTAssertTrue(notification.wasSet, "Depth and settlement are part of quote identity")
            XCTAssertEqual(model.marks[quote.instrumentID]?.settlement, quote.settlement)
            XCTAssertEqual(model.marks[quote.instrumentID]?.levels.first?.quantity, quote.levels.first?.quantity)
        }
    }

    func testExpiredRetainedQuoteNotifiesOnceWhenPollingFails() async {
        let snapshot = makeSnapshot()
        let start = Date(timeIntervalSince1970: 2_000)
        var reference = start
        let quote = makeQuote(snapshot, timestamp: start)
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: quote)
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.reload()
        await model.refreshMarks()
        let expiry = observeMarks(model)
        reference = start.addingTimeInterval(PaperLedger.quoteMaxAge + 1)
        await engine.setQuote(nil)

        await model.refreshMarks()

        XCTAssertTrue(expiry.wasSet, "Expiry must invalidate a previously fresh valuation")
        XCTAssertNil(model.currentMark(quote.instrumentID))
        XCTAssertEqual(model.marks[quote.instrumentID]?.timestamp, start)
        let repeated = observeMarks(model)
        await model.refreshMarks()
        XCTAssertFalse(repeated.wasSet, "An already-expired unchanged quote must not invalidate again")
    }

    func testRepeatedPerpetualMarksDoNotNotifyButStillEvaluateRisk() async {
        let snapshot = makeSnapshot()
        let reference = Date(timeIntervalSince1970: 2_000)
        let engine = SnapshotPaperTrading(snapshot: snapshot)
        let model = PaperAccountModel(engine: engine, now: { reference })
        let mark = PaperPerpetualMark(assetID: "BTC", price: 100, timestamp: reference)
        await model.reload()
        await model.processPerpetualMarks([mark])
        let notification = AccountObservationFlag()
        withObservationTracking {
            _ = model.account
            _ = model.marks
            _ = model.riskMonitoringMessage
        } onChange: {
            notification.set()
        }

        for _ in 0..<3 { await model.processPerpetualMarks([mark]) }

        XCTAssertFalse(notification.wasSet, "Repeated stream values must not republish account state")
        let evaluationCount = await engine.riskEvaluationCount()
        XCTAssertEqual(evaluationCount, 4, "Repeated values must still pass through risk evaluation")
    }

    func testRefreshKeepsNewerStreamMarkWhenQuoteIsOlder() async {
        let snapshot = makeSnapshot()
        let start = Date(timeIntervalSince1970: 2_000)
        let reference = start.addingTimeInterval(1)
        let quote = makeQuote(snapshot, timestamp: start)
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: quote)
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.reload()
        await model.processPerpetualMarks([.init(assetID: "BTC", price: 101, timestamp: reference)])
        let notification = observeMarks(model)

        await model.refreshMarks()

        XCTAssertFalse(notification.wasSet)
        XCTAssertEqual(model.currentMark(quote.instrumentID), 101)
        XCTAssertEqual(model.marks[quote.instrumentID]?.timestamp, reference)
    }

    func testRefreshRemovesClosedPositionMarksAndThenStaysQuiet() async {
        let snapshot = makeSnapshot()
        let reference = Date(timeIntervalSince1970: 2_000)
        let engine = SnapshotPaperTrading(snapshot: snapshot, quote: makeQuote(snapshot, timestamp: reference))
        let model = PaperAccountModel(engine: engine, now: { reference })
        await model.reload()
        await model.refreshMarks()
        var closed = snapshot
        closed.positions = []
        await engine.setSnapshot(closed)
        await model.reload()
        let removal = observeMarks(model)

        await model.refreshMarks()

        XCTAssertTrue(removal.wasSet)
        XCTAssertTrue(model.marks.isEmpty)
        let repeated = observeMarks(model)
        await model.refreshMarks()
        XCTAssertFalse(repeated.wasSet)
    }

    private func observeMarks(_ model: PaperAccountModel) -> AccountObservationFlag {
        let notification = AccountObservationFlag()
        withObservationTracking {
            _ = model.marks
        } onChange: {
            notification.set()
        }
        return notification
    }

    private func makeQuote(_ snapshot: PaperAccountSnapshot, timestamp: Date, price: Decimal = 100,
                           quantity: Decimal = 10, settlement: Bool = false) -> PaperQuote {
        PaperQuote(instrumentID: snapshot.positions[0].id, action: .sell,
                   levels: [.init(price: price, quantity: quantity)], indicativePrice: price,
                   timestamp: timestamp, settlement: settlement)
    }

    private func makeSnapshot() -> PaperAccountSnapshot {
        let instrument = PaperInstrument(
            marketID: "perpetual-market", assetID: "BTC", title: "Bitcoin", outcome: "Long", kind: .perpetual
        )
        let terms = PaperPerpetualPosition(
            side: .long, leverage: 10, marginUSD: 1_000, quantity: 100, entryPrice: 100,
            takeProfitPrice: 120, stopLossPrice: 90, entryMarkTimestamp: Date(timeIntervalSince1970: 1_000)
        )
        let position = PaperPosition(instrument: instrument, quantity: 100, costUSD: 1_000, perpetual: terms)
        return PaperAccountSnapshot(cashUSD: 9_000, positions: [position])
    }
}

private final class AccountObservationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        defer { lock.unlock() }
        value = true
    }

    var wasSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private actor SnapshotPaperTrading: PaperTrading {
    private var value: PaperAccountSnapshot
    private var quoteValue: PaperQuote?
    private var quotesByInstrumentID: [String: PaperQuote] = [:]
    private var snapshotRequests = 0
    private var snapshotShouldFail = false
    private var quoteRequests = 0
    private var riskEvaluations = 0

    init(snapshot: PaperAccountSnapshot, quote: PaperQuote? = nil) { value = snapshot; quoteValue = quote }
    func setSnapshot(_ snapshot: PaperAccountSnapshot) { value = snapshot }
    func setSnapshotFailure(_ fails: Bool) { snapshotShouldFail = fails }
    func setQuote(_ quote: PaperQuote?) { quoteValue = quote }
    func setQuotes(_ quotes: [PaperQuote]) {
        quotesByInstrumentID = Dictionary(uniqueKeysWithValues: quotes.map { ($0.instrumentID, $0) })
    }
    func snapshotRequestCount() -> Int { snapshotRequests }
    func quoteRequestCount() -> Int { quoteRequests }
    func riskEvaluationCount() -> Int { riskEvaluations }
    func snapshot() async throws -> PaperAccountSnapshot {
        snapshotRequests += 1
        if snapshotShouldFail { throw PaperTradingError.storageUnavailable }
        return value
    }
    nonisolated func snapshots() -> AsyncStream<PaperAccountSnapshot> { AsyncStream { $0.finish() } }

    func quote(instrument: PaperInstrument, action: PaperOrderAction) async throws -> PaperQuote {
        quoteRequests += 1
        guard let quote = quotesByInstrumentID[instrument.id] ?? quoteValue else { throw PaperTradingError.quoteUnavailable }
        return quote
    }
    func buy(instrument: PaperInstrument, amountUSD: Decimal) async throws -> PaperFill {
        throw UnexpectedCall.unused
    }
    func sell(instrumentID: String, quantity: Decimal?) async throws -> PaperFill {
        throw UnexpectedCall.unused
    }
    func addCash(_ amountUSD: Decimal) async throws { throw UnexpectedCall.unused }
    func reset() async throws { throw UnexpectedCall.unused }
    func openPerpetual(_ order: PaperPerpetualOrder) async throws -> PaperFill {
        throw UnexpectedCall.unused
    }
    func updatePerpetualRisk(instrumentID: String, takeProfitPrice: Decimal?, stopLossPrice: Decimal?) async throws {
        throw UnexpectedCall.unused
    }
    func processPerpetualRisk(marks: [PaperPerpetualMark]) async throws -> [PaperFill] {
        riskEvaluations += 1
        return []
    }
    func refreshPerpetualRisk() async throws -> [PaperPerpetualMark] { throw UnexpectedCall.unused }

    private enum UnexpectedCall: Error { case unused }
}
