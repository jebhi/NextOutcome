import Foundation
import TradingDomain

/// Local-only paper account. The injected quote provider can read public data only.
public actor PaperTradingEngine: PaperTrading {
    public typealias QuoteProvider = @Sendable (PaperInstrument, PaperOrderAction) async throws -> PaperQuote
    private let fileURL: URL
    private let fetchQuote: QuoteProvider
    private var account: PaperAccountSnapshot?
    private var observers: [UUID: AsyncStream<PaperAccountSnapshot>.Continuation] = [:]
    private var cancelled = Set<UUID>()
    private var lastRiskTimestamp: [String: Date] = [:]
    public init(fileURL: URL, quoteProvider: @escaping QuoteProvider) {
        self.fileURL = fileURL; self.fetchQuote = quoteProvider
    }
    public func snapshot() throws -> PaperAccountSnapshot { try load() }
    public nonisolated func snapshots() -> AsyncStream<PaperAccountSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in Task { await self.detach(id) } }
            Task { await self.attach(id, continuation) }
        }
    }
    public func quote(instrument: PaperInstrument, action: PaperOrderAction) async throws -> PaperQuote {
        do {
            let quote = try await fetchQuote(instrument, action)
            guard quote.instrumentID == instrument.id, quote.action == action else { throw PaperTradingError.invalidQuote }
            guard quote.isFresh() else { throw PaperTradingError.staleQuote }
            if let price = quote.indicativePrice {
                guard price >= 0, instrument.kind == .perpetual || price <= 1 else { throw PaperTradingError.invalidQuote }
            }
            return quote
        }
        catch let error as PaperTradingError { throw error }
        catch { throw PaperTradingError.quoteUnavailable }
    }
    public func buy(instrument: PaperInstrument, amountUSD: Decimal) async throws -> PaperFill {
        if instrument.kind == .perpetual {
            return try await openPerpetual(.init(instrument: instrument, side: .long, marginUSD: amountUSD, leverage: 1))
        }
        let quote = try await self.quote(instrument: instrument, action: .buy)
        // Read after awaiting the quote: concurrent paper orders cannot spend the same balance.
        let (next, fill) = try PaperLedger.buy(load(), instrument: instrument, amountUSD: amountUSD, quote: quote, now: Date())
        try commit(next)
        return fill
    }
    public func sell(instrumentID: String, quantity: Decimal?) async throws -> PaperFill {
        guard let position = try load().positions.first(where: { $0.id == instrumentID }) else { throw PaperTradingError.insufficientPosition }
        let quote = try await self.quote(instrument: position.instrument, action: .sell)
        if position.perpetual != nil, let price = quote.indicativePrice {
            let fills = try processPerpetualRisk(marks: [.init(assetID: position.instrument.assetID, price: price, timestamp: quote.timestamp)])
            if let riskFill = fills.first(where: { $0.instrument.id == instrumentID }) { return riskFill }
        }
        let (next, fill) = try PaperLedger.sell(load(), instrumentID: instrumentID, quantity: quantity, quote: quote, now: Date())
        try commit(next)
        return fill
    }
    public func addCash(_ amountUSD: Decimal) throws {
        guard amountUSD > 0, amountUSD <= 100_000 else { throw PaperTradingError.invalidAmount }
        var next = try load(); next.cashUSD += amountUSD; next.depositedUSD += amountUSD
        try commit(next)
    }
    public func reset() throws { try commit(PaperAccountSnapshot()); lastRiskTimestamp = [:] }
    public func openPerpetual(_ order: PaperPerpetualOrder) async throws -> PaperFill {
        let quote = try await self.quote(instrument: order.instrument, action: .buy)
        // Awaiting a public quote releases the actor. Always check current cash afterwards.
        let (next, fill) = try PaperPerpetualLedger.open(load(), order: order, quote: quote, now: Date())
        try commit(next)
        return fill
    }
    public func updatePerpetualRisk(instrumentID: String, takeProfitPrice: Decimal?, stopLossPrice: Decimal?) async throws {
        guard let position = try load().positions.first(where: { $0.id == instrumentID }), position.perpetual != nil else { throw PaperTradingError.insufficientPosition }
        let quote = try await self.quote(instrument: position.instrument, action: .sell)
        if let price = quote.indicativePrice {
            _ = try processPerpetualRisk(marks: [.init(assetID: position.instrument.assetID, price: price, timestamp: quote.timestamp)])
        }
        let next = try PaperPerpetualLedger.updateRisk(load(), instrumentID: instrumentID, takeProfitPrice: takeProfitPrice, stopLossPrice: stopLossPrice, quote: quote, now: Date())
        try commit(next)
    }
    public func processPerpetualRisk(marks: [PaperPerpetualMark]) throws -> [PaperFill] {
        guard !marks.isEmpty else { return [] }
        let now = Date()
        let fresh = marks.filter { $0.isFresh(at: now) }
        guard !fresh.isEmpty else { throw PaperTradingError.staleQuote }
        let current = fresh.filter { $0.timestamp >= (lastRiskTimestamp[$0.assetID] ?? .distantPast) }
        guard !current.isEmpty else { return [] }
        let (next, fills) = try PaperPerpetualLedger.processRisk(load(), marks: current, now: now)
        if !fills.isEmpty { try commit(next) }
        for mark in current { lastRiskTimestamp[mark.assetID] = max(mark.timestamp, lastRiskTimestamp[mark.assetID] ?? .distantPast) }
        return fills
    }
    public func refreshPerpetualRisk() async throws -> [PaperPerpetualMark] {
        var assets = Set<String>(); var instruments: [PaperInstrument] = []
        for position in try load().positions where position.perpetual != nil {
            if assets.insert(position.instrument.assetID).inserted { instruments.append(position.instrument) }
        }
        var marks: [PaperPerpetualMark] = []; var failure: Error?
        await withTaskGroup(of: Result<PaperPerpetualMark, Error>.self) { group in
            for instrument in instruments {
                group.addTask { [self] in
                    do {
                        let quote = try await self.quote(instrument: instrument, action: .sell)
                        guard let price = quote.indicativePrice, price > 0 else { throw PaperTradingError.invalidQuote }
                        return .success(.init(assetID: instrument.assetID, price: price, timestamp: quote.timestamp))
                    } catch {
                        return .failure(error)
                    }
                }
            }
            for await result in group {
                switch result {
                case .success(let mark): marks.append(mark)
                case .failure(let error): failure = error
                }
            }
        }
        guard !Task.isCancelled else { throw CancellationError() }
        if !marks.isEmpty { _ = try processPerpetualRisk(marks: marks) }
        else if let failure { throw failure }
        return marks
    }
    private func load() throws -> PaperAccountSnapshot {
        if let account { return account }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let loaded = try JSONDecoder().decode(PaperAccountSnapshot.self, from: Data(contentsOf: fileURL))
                guard loaded.schemaVersion == 1, loaded.cashUSD >= 0 else { throw PaperTradingError.storageUnavailable }
                let migrated = PaperPerpetualLedger.migrateLegacy(loaded)
                for position in migrated.positions {
                    guard position.quantity > 0, position.costUSD >= 0 else { throw PaperTradingError.storageUnavailable }
                    if let terms = position.perpetual {
                        guard position.instrument.kind == .perpetual, terms.quantity == position.quantity, terms.marginUSD == position.costUSD,
                              terms.entryPrice > 0, (1...PaperPerpetualPolicy.maxLeverage).contains(terms.leverage), terms.takerFeeRate >= 0,
                              terms.maintenanceMarginRate >= 0, terms.maintenanceMarginRate + terms.takerFeeRate < 1 else { throw PaperTradingError.storageUnavailable }
                    }
                }
                if loaded.positions.contains(where: { $0.instrument.kind == .perpetual && $0.perpetual == nil }) { try commit(migrated) }
                else { account = migrated }
                return migrated
            } catch { throw PaperTradingError.storageUnavailable }
        }
        let fresh = PaperAccountSnapshot()
        try commit(fresh)
        return fresh
    }
    private func commit(_ next: PaperAccountSnapshot) throws {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(next).write(to: fileURL, options: .atomic)
        } catch { throw PaperTradingError.storageUnavailable }
        account = next
        for observer in observers.values { observer.yield(next) }
    }
    private func attach(_ id: UUID, _ observer: AsyncStream<PaperAccountSnapshot>.Continuation) {
        guard cancelled.remove(id) == nil else { return }
        guard let snapshot = try? load() else {
            observers[id] = observer
            observer.finish()
            observers.removeValue(forKey: id)
            return
        }
        if case .terminated = observer.yield(snapshot) {
            cancelled.remove(id)
            return
        }
        observers[id] = observer
    }
    private func detach(_ id: UUID) {
        if observers.removeValue(forKey: id) == nil {
            if cancelled.count > 256 { cancelled.removeAll(keepingCapacity: false) }
            cancelled.insert(id)
        }
    }
}
