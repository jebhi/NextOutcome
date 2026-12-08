import Foundation
import MarketsDomain
import SharedDomain

/// One shared public socket for live chart observers, with REST ticker snapshots for list recovery.
public actor PerpetualLiveStream: PerpetualStreaming {
    private let fetch: @Sendable () async throws -> [PerpetualQuote]
    private let connect: @Sendable () -> any PerpetualSocketConnection
    private var continuations: [UUID: AsyncStream<[PerpetualQuote]>.Continuation] = [:]
    private var browseContinuations: [UUID: AsyncStream<[PerpetualQuote]>.Continuation] = [:]
    private var browseTask: Task<Void, Never>?
    private var browseGeneration = UUID()
    private var publishedBrowseValues: [Int: BrowseValues] = [:]
    /// Presentation-only policy; the immediate detail/risk stream never waits for this timer.
    static let browseInterval: Duration = .milliseconds(150)
    private struct BrowseValues: Equatable {
        let mark: Decimal?, index: Decimal?, funding: Decimal?, interest: Decimal?
        init(_ quote: PerpetualQuote) {
            mark = quote.markPrice; index = quote.indexPrice
            funding = quote.fundingRate; interest = quote.openInterest
        }
    }
    private struct Observer {
        let instrumentID: Int
        let interval: TimeInterval
        let continuation: AsyncStream<PerpetualLiveEvent>.Continuation
        var buckets: [Date: PerpetualTradeBucket] = [:]
    }
    private var observers: [UUID: Observer] = [:]
    private var cancelled = Set<UUID>()
    private var latest: [Int: PerpetualQuote] = [:]
    /// Browse's timestamp belongs to its retained actual mark, not a later funding-only event.
    private var browseLatest: [Int: PerpetualQuote] = [:]
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var socketTask: Task<Void, Never>?
    private var socketGeneration = UUID()
    private var socket: (any PerpetualSocketConnection)?
    private var subscribed = Set<String>()
    private var sequences: [String: UInt64] = [:]
    private var tradeIDs: [Int: Set<Int64>] = [:]
    public init(fetch: @escaping @Sendable () async throws -> [PerpetualQuote],
                url: URL = URL(string: "wss://ws.perpetuals.polymarket.com/v1/ws")!) {
        self.fetch = fetch; self.connect = { URLSessionPerpetualConnection(url: url) }
    }
    init(fetch: @escaping @Sendable () async throws -> [PerpetualQuote], connect: @escaping @Sendable () -> any PerpetualSocketConnection) {
        self.fetch = fetch; self.connect = connect
    }
    public nonisolated func updates() -> AsyncStream<[PerpetualQuote]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in Task { await self.detach(id) } }
            Task { await self.attach(id, continuation) }
        }
    }
    public nonisolated func browseUpdates() -> AsyncStream<[PerpetualQuote]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in Task { await self.detachBrowse(id) } }
            Task { await self.attachBrowse(id, continuation) }
        }
    }
    public nonisolated func liveUpdates(instrumentID: Int, candleInterval: String) -> AsyncStream<PerpetualLiveEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(32)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in Task { await self.detachLive(id) } }
            Task { await self.attachLive(id, instrumentID: instrumentID, interval: candleInterval, continuation: continuation) }
        }
    }
    private func attach(_ id: UUID, _ continuation: AsyncStream<[PerpetualQuote]>.Continuation) {
        guard cancelled.remove(id) == nil else { return }
        if !latest.isEmpty, case .terminated = continuation.yield(Array(latest.values)) { return }
        continuations[id] = continuation
        startPollingIfNeeded()
    }
    private func attachBrowse(_ id: UUID, _ continuation: AsyncStream<[PerpetualQuote]>.Continuation) {
        guard cancelled.remove(id) == nil else { return }
        if !browseLatest.isEmpty, case .terminated = continuation.yield(Array(browseLatest.values)) { return }
        if browseContinuations.isEmpty { publishedBrowseValues = latest.mapValues(BrowseValues.init) }
        browseContinuations[id] = continuation
        startPollingIfNeeded()
    }
    private func startPollingIfNeeded() {
        guard task == nil else { return }
        generation = UUID()
        let current = generation
        task = Task {
            while !Task.isCancelled && current == generation {
                do {
                    let quotes = try await fetch()
                    guard !Task.isCancelled && current == generation else { return }
                    merge(quotes)
                } catch { if Task.isCancelled { return } }
                do { try await Task.sleep(for: LowDataPolicy.perpetualPollInterval) } catch { return }
            }
        }
    }
    private func merge(_ quotes: [PerpetualQuote]) {
        var browseChanged = false
        for quote in quotes {
            let previous = latest[quote.instrumentID]
            if let old = previous?.timestamp, let new = quote.timestamp, new < old { continue }
            let next = PerpetualQuote(instrumentID: quote.instrumentID,
                markPrice: quote.markPrice ?? previous?.markPrice, indexPrice: quote.indexPrice ?? previous?.indexPrice,
                fundingRate: quote.fundingRate ?? previous?.fundingRate, openInterest: quote.openInterest ?? previous?.openInterest,
                timestamp: quote.timestamp ?? previous?.timestamp)
            latest[quote.instrumentID] = next
            browseLatest[quote.instrumentID] = PerpetualQuote(instrumentID: quote.instrumentID,
                markPrice: next.markPrice, indexPrice: next.indexPrice, fundingRate: next.fundingRate,
                openInterest: next.openInterest,
                timestamp: quote.markPrice != nil ? quote.timestamp : browseLatest[quote.instrumentID]?.timestamp)
            browseChanged = (previous.map { BrowseValues($0) != BrowseValues(next) } ?? true) || browseChanged
        }
        // Build no full catalogue per socket tick when only browse is observing.
        // Existing updates() consumers (including liquidation/risk) still receive it immediately.
        if !continuations.isEmpty {
            let snapshot = Array(latest.values)
            for consumer in continuations.values { consumer.yield(snapshot) }
        }
        if browseChanged { scheduleBrowsePublish() }
    }
    private func scheduleBrowsePublish() {
        guard !browseContinuations.isEmpty, browseTask == nil else { return }
        let current = browseGeneration
        browseTask = Task {
            do { try await Task.sleep(for: LowDataPolicy.perpetualBrowseInterval) } catch { return }
            guard !Task.isCancelled, current == browseGeneration else { return }
            publishBrowse()
        }
    }
    private func publishBrowse() {
        browseTask = nil
        guard !browseContinuations.isEmpty else { return }
        let values = latest.mapValues(BrowseValues.init)
        // A burst that returned to its previous mark, or just updated timestamps,
        // does not publish an unchanged presentation snapshot.
        guard values != publishedBrowseValues else { return }
        publishedBrowseValues = values
        let snapshot = Array(browseLatest.values)
        for consumer in browseContinuations.values { consumer.yield(snapshot) }
    }
    private func attachLive(_ id: UUID, instrumentID: Int, interval: String, continuation: AsyncStream<PerpetualLiveEvent>.Continuation) async {
        guard cancelled.remove(id) == nil else { return }
        if case .terminated = continuation.yield(.connection(false)) { return }
        observers[id] = .init(instrumentID: instrumentID, interval: interval == "1s" ? 1 : 60, continuation: continuation)
        if socketTask == nil {
            socketGeneration = UUID()
            let current = socketGeneration
            socketTask = Task { await runSocket(current) }
        } else { await syncSubscriptions() }
    }
    private var desiredChannels: Set<String> {
        if LowDataPolicy.isLowData {
            return Set(observers.values.map { "tickers::\($0.instrumentID)" })
        }
        return Set(observers.values.flatMap { ["tickers::\($0.instrumentID)", "trades::\($0.instrumentID)"] })
    }
    private func syncSubscriptions() async {
        guard let socket else { return }
        let desired = desiredChannels
        let current = socketGeneration
        let added = desired.subtracting(subscribed), removed = subscribed.subtracting(desired)
        subscribed = desired
        do {
            if !added.isEmpty { try await socket.send(String(decoding: PerpetualSocketMapper.subscription(Array(added), subscribe: true), as: UTF8.self)) }
            guard current == socketGeneration else { return }
            if !removed.isEmpty { try await socket.send(String(decoding: PerpetualSocketMapper.subscription(Array(removed), subscribe: false), as: UTF8.self)) }
        } catch { socket.close() }
    }
    private func runSocket(_ current: UUID) async {
        var attempt = 0
        while !Task.isCancelled, current == socketGeneration, !observers.isEmpty {
            let connection = connect()
            socket = connection; subscribed = []; sequences = [:]
            await syncSubscriptions()
            var heartbeat: Task<Void, Never>?
            defer { heartbeat?.cancel(); connection.close() }
            do {
                heartbeat = Task {
                    do {
                        while !Task.isCancelled {
                            try await Task.sleep(for: LowDataPolicy.perpetualHeartbeat)
                            try await connection.ping()
                        }
                    } catch { if !Task.isCancelled { connection.close() } }
                }
                while !Task.isCancelled, current == socketGeneration {
                    let data = try await connection.receive()
                    guard current == socketGeneration, !Task.isCancelled else { return }
                    if let frame = PerpetualSocketMapper.decode(data) { receive(frame); attempt = 0 }
                }
            } catch {
                if !Task.isCancelled, current == socketGeneration {
                    for observer in observers.values { observer.continuation.yield(.connection(false)) }
                }
            }
            heartbeat?.cancel(); connection.close()
            guard current == socketGeneration, !Task.isCancelled else { return }
            socket = nil; subscribed = []; attempt += 1
            let delay = min(30.0, 0.5 * pow(2, Double(min(attempt - 1, 6))))
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
        }
    }
    private func receive(_ frame: PerpetualPublicFrame) {
        if let sequence = frame.sequence {
            if let previous = sequences[frame.channel], sequence <= previous { return }
            sequences[frame.channel] = sequence
        }
        if let quote = frame.ticker {
            if let old = latest[quote.instrumentID]?.timestamp, let time = quote.timestamp, time < old { return }
            merge([quote])
            for observer in observers.values where observer.instrumentID == quote.instrumentID { observer.continuation.yield(.ticker(quote)) }
        }
        for trade in frame.trades {
            guard observers.values.contains(where: { $0.instrumentID == trade.instrumentID }),
                  tradeIDs[trade.instrumentID, default: []].insert(trade.id).inserted else { continue }
            if let ids = tradeIDs[trade.instrumentID], ids.count > 10_000 {
                tradeIDs[trade.instrumentID] = Set(ids.sorted().suffix(5000))
            }
            for id in Array(observers.keys) {
                guard var observer = observers[id], observer.instrumentID == trade.instrumentID else { continue }
                observer.continuation.yield(.trade(.init(id: trade.id, instrumentID: trade.instrumentID,
                                                       price: trade.price, quantity: trade.quantity, timestamp: trade.date, isBuy: trade.isBuy)))
                let bucketTime = Date(timeIntervalSince1970: floor(trade.date.timeIntervalSince1970 / observer.interval) * observer.interval)
                if var existing = observer.buckets[bucketTime] { existing.append(trade); observer.buckets[bucketTime] = existing }
                else { observer.buckets[bucketTime] = .init(trade: trade, interval: observer.interval) }
                if let candle = observer.buckets[bucketTime]?.candle { observer.continuation.yield(.candle(candle)) }
                let cutoff = trade.date.addingTimeInterval(observer.interval == 1 ? -60 : -3600)
                observer.buckets = observer.buckets.filter { $0.key >= cutoff }
                observers[id] = observer
            }
        }
    }
    private func detach(_ id: UUID) {
        guard continuations.removeValue(forKey: id) != nil else { cancelled.insert(id); return }
        stopPollingIfUnused()
    }
    private func detachBrowse(_ id: UUID) {
        guard browseContinuations.removeValue(forKey: id) != nil else { cancelled.insert(id); return }
        if browseContinuations.isEmpty {
            browseGeneration = UUID(); browseTask?.cancel(); browseTask = nil
            publishedBrowseValues.removeAll(keepingCapacity: true)
        }
        stopPollingIfUnused()
    }
    private func stopPollingIfUnused() {
        guard continuations.isEmpty, browseContinuations.isEmpty else { return }
        generation = UUID(); task?.cancel(); task = nil
        if observers.isEmpty { latest = [:]; browseLatest = [:] }
    }
    private func detachLive(_ id: UUID) async {
        guard let removed = observers.removeValue(forKey: id) else { cancelled.insert(id); return }
        if !observers.values.contains(where: { $0.instrumentID == removed.instrumentID }) {
            tradeIDs[removed.instrumentID] = nil
        }
        if observers.isEmpty {
            socketGeneration = UUID(); socketTask?.cancel(); socketTask = nil
            socket?.close(); socket = nil; subscribed = []; sequences = [:]
            if continuations.isEmpty && browseContinuations.isEmpty { latest = [:]; browseLatest = [:] }
        } else { await syncSubscriptions() }
    }
}
