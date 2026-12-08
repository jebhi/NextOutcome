import Foundation
import Observation
import TradingDomain

@MainActor @Observable
public final class PaperAccountModel {
    public private(set) var account: PaperAccountSnapshot?
    public private(set) var marks: [String: PaperQuote] = [:]
    public private(set) var isBusy = false
    public private(set) var isLoadingAccount = false
    public private(set) var accountLoadMessage: String?
    public private(set) var unavailableMarkIDs: Set<String> = []
    private var refreshingMarks = false
    private var isActive = true
    private var isObserving = false
    private var riskTask: Task<Void, Never>?
    public private(set) var riskMonitoringMessage: String?
    public var errorMessage: String?
    private let engine: any PaperTrading
    public init(engine: any PaperTrading) { self.engine = engine }
    isolated deinit { riskTask?.cancel() }
    public func observe() async {
        guard !isObserving else { return }
        isObserving = true
        defer { isObserving = false; riskTask?.cancel(); riskTask = nil }
        await reload()
        guard !Task.isCancelled else { return }
        if isActive { riskTask = Task { [weak self] in await self?.monitorPerpetualRisk() } }
        await observeSnapshots()
    }
    private func observeSnapshots() async {
        for await snapshot in engine.snapshots() {
            guard !Task.isCancelled else { return }
            account = snapshot
            clearAccountLoadMessage()
        }
    }
    public func setActive(_ active: Bool) {
        isActive = active
        if !active { riskTask?.cancel(); riskTask = nil }
        else if isObserving, riskTask == nil { riskTask = Task { [weak self] in await self?.monitorPerpetualRisk() } }
    }
    private func monitorPerpetualRisk() async {
        while !Task.isCancelled {
            let hasOpenPerpetual = account?.positions.contains(where: { $0.perpetual != nil }) ?? false
            if isActive, hasOpenPerpetual {
                do {
                    let values = try await engine.refreshPerpetualRisk()
                    account = try await engine.snapshot()
                    applyPerpetualMarks(values)
                    riskMonitoringMessage = nil
                } catch is CancellationError { return }
                catch { riskMonitoringMessage = error.localizedDescription }
            }
            do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
        }
    }
    public func processPerpetualMarks(_ values: [PaperPerpetualMark]) async {
        guard isActive else { return }
        do {
            let fills = try await engine.processPerpetualRisk(marks: values)
            if !fills.isEmpty {
                account = try await engine.snapshot()
            }
            applyPerpetualMarks(values)
            riskMonitoringMessage = nil
        } catch { riskMonitoringMessage = error.localizedDescription }
    }
    private func applyPerpetualMarks(_ values: [PaperPerpetualMark]) {
        for mark in values where mark.isFresh() {
            for position in account?.positions ?? [] where position.perpetual != nil && position.instrument.assetID == mark.assetID {
                if let previous = marks[position.id], previous.timestamp > mark.timestamp { continue }
                marks[position.id] = .init(instrumentID: position.id, action: .sell, levels: [], indicativePrice: mark.price, timestamp: mark.timestamp)
            }
        }
    }
    public func reload() async {
        guard !isLoadingAccount else { return }
        isLoadingAccount = true
        defer { isLoadingAccount = false }
        do {
            let snapshot = try await engine.snapshot()
            try Task.checkCancellation()
            account = snapshot
            clearAccountLoadMessage()
        } catch is CancellationError {
            return
        } catch {
            accountLoadMessage = error.localizedDescription
            errorMessage = accountLoadMessage
        }
    }
    private func clearAccountLoadMessage() {
        if errorMessage == accountLoadMessage { errorMessage = nil }
        accountLoadMessage = nil
    }
    public func refreshMarks() async {
        guard let account, !refreshingMarks else { return }
        refreshingMarks = true; defer { refreshingMarks = false }
        var updated: [String: PaperQuote] = [:]
        var unavailable: Set<String> = []
        for position in account.positions {
            guard !Task.isCancelled else { return }
            do {
                let quote = try await engine.quote(instrument: position.instrument, action: .sell)
                updated[position.id] = quote
                if quote.indicativePrice == nil { unavailable.insert(position.id) }
            } catch is CancellationError {
                return
            } catch {
                unavailable.insert(position.id)
            }
        }
        guard !Task.isCancelled else { return }
        for (id, quote) in updated where quote.indicativePrice != nil && (marks[id]?.timestamp ?? .distantPast) <= quote.timestamp {
            marks[id] = quote
        }
        let positionIDs = Set(self.account?.positions.map(\.id) ?? [])
        unavailableMarkIDs = unavailable.intersection(positionIDs)
        marks = marks.filter { positionIDs.contains($0.key) }
    }
    public func currentMark(_ id: String) -> Decimal? {
        guard let quote = marks[id], quote.isFresh() else { return nil }
        return quote.indicativePrice
    }
    public var equityUSD: Decimal? {
        guard let account else { return nil }
        var value = account.cashUSD
        for position in account.positions {
            guard let mark = currentMark(position.id) else { return nil }
            value += position.equity(at: mark)
        }
        return value
    }
    public var unrealizedPnLUSD: Decimal? {
        guard let account, let equityUSD else { return nil }
        return equityUSD - account.cashUSD - account.positions.reduce(0) { $0 + $1.costUSD }
    }
    public func quote(_ instrument: PaperInstrument, action: PaperOrderAction) async throws -> PaperQuote {
        try await engine.quote(instrument: instrument, action: action)
    }
    public var reservedMarginUSD: Decimal {
        (account?.positions ?? []).reduce(0) { $0 + ($1.perpetual?.marginUSD ?? 0) }
    }
    @discardableResult public func openPerpetual(_ order: PaperPerpetualOrder) async throws -> PaperFill {
        guard !isBusy else { throw PaperTradingError.invalidAmount }
        isBusy = true; defer { isBusy = false }
        let fill = try await engine.openPerpetual(order)
        account = try await engine.snapshot()
        if let detail = fill.perpetual {
            applyPerpetualMarks([.init(assetID: fill.instrument.assetID, price: fill.averagePrice, timestamp: detail.markTimestamp)])
        }
        return fill
    }
    public func updatePerpetualRisk(_ id: String, takeProfitPrice: Decimal?, stopLossPrice: Decimal?) async throws {
        guard !isBusy else { throw PaperTradingError.invalidAmount }
        isBusy = true; defer { isBusy = false }
        try await engine.updatePerpetualRisk(instrumentID: id, takeProfitPrice: takeProfitPrice, stopLossPrice: stopLossPrice)
        account = try await engine.snapshot()
    }
    @discardableResult public func buy(_ instrument: PaperInstrument, dollars: Decimal) async throws -> PaperFill {
        guard !isBusy else { throw PaperTradingError.invalidAmount }
        isBusy = true; defer { isBusy = false }
        let fill = try await engine.buy(instrument: instrument, amountUSD: dollars)
        account = try await engine.snapshot()
        return fill
    }
    @discardableResult public func sell(_ id: String, quantity: Decimal? = nil) async throws -> PaperFill {
        guard !isBusy else { throw PaperTradingError.invalidAmount }
        isBusy = true; defer { isBusy = false }
        let fill = try await engine.sell(instrumentID: id, quantity: quantity)
        account = try await engine.snapshot()
        return fill
    }
    public func addCash(_ amount: Decimal) async {
        guard !isBusy else { return }
        isBusy = true; defer { isBusy = false }
        do { try await engine.addCash(amount); account = try await engine.snapshot() }
        catch { errorMessage = error.localizedDescription }
    }
    public func reset() async {
        guard !isBusy else { return }
        isBusy = true; defer { isBusy = false }
        do {
            try await engine.reset()
            account = try await engine.snapshot()
            marks = [:]
            unavailableMarkIDs = []
            clearAccountLoadMessage()
        }
        catch { errorMessage = error.localizedDescription }
    }
}
