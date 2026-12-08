import Foundation
import OrderbookDomain
import SharedDomain

/// Reconciles one shared book per visible token; releases it when the last observer leaves.
public actor LiveProbabilityStream: ProbabilityStreaming {
    private let repository: any OrderbookRepository
    private let stream: any MarketStreaming
    private struct Feed {
        let generation = UUID()
        var book: OrderBook
        // Keep REST values out of the book used to prove live capability.
        var liveBook: OrderBook
        var hasSnapshot = false
        var latest: Decimal?
        var consumers: [UUID: AsyncStream<Decimal>.Continuation] = [:]
        var liveConsumers: [UUID: AsyncStream<ProbabilityLiveEvent>.Continuation] = [:]
        var socketTask: Task<Void, Never>?
        var seedTask: Task<Void, Never>?
    }
    private var cancelled: Set<UUID> = []
    private var feeds: [String: Feed] = [:]
    public init(repository: any OrderbookRepository, stream: any MarketStreaming) {
        self.repository = repository; self.stream = stream
    }
    public nonisolated func prices(assetID: String) -> AsyncStream<Decimal> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in Task { await self.detach(assetID, id: id) } }
            Task { await self.attach(assetID, id: id, continuation: continuation) }
        }
    }
    public nonisolated func liveUpdates(assetID: String) -> AsyncStream<ProbabilityLiveEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(16)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in Task { await self.detach(assetID, id: id) } }
            Task { await self.attachLive(assetID, id: id, continuation: continuation) }
        }
    }
    private func attachLive(_ asset: String, id: UUID, continuation: AsyncStream<ProbabilityLiveEvent>.Continuation) {
        guard cancelled.remove(id) == nil else { return }
        if case .terminated = continuation.yield(.connection(.connecting)) { return }
        var feed = feeds[asset] ?? Feed(book: OrderBook(assetID: asset), liveBook: OrderBook(assetID: asset))
        feed.liveConsumers[id] = continuation
        let first = feed.socketTask == nil
        feeds[asset] = feed
        if first { begin(asset) }
    }
    private func attach(_ asset: String, id: UUID, continuation: AsyncStream<Decimal>.Continuation) {
        guard cancelled.remove(id) == nil else { return }
        // Detect a stream cancelled before the asynchronous attach reaches this actor.
        var feed = feeds[asset] ?? Feed(book: OrderBook(assetID: asset), liveBook: OrderBook(assetID: asset))
        if let latest = feed.latest, case .terminated = continuation.yield(latest) { return }
        feed.consumers[id] = continuation
        let first = feed.socketTask == nil
        feeds[asset] = feed
        guard first else { return }
        begin(asset)
    }
    private func begin(_ asset: String) {
        guard let generation = feeds[asset]?.generation else { return }
        feeds[asset]?.socketTask = Task { [stream] in
            for await event in stream.events(assetID: asset) {
                guard !Task.isCancelled else { break }
                self.receive(event, asset: asset, generation: generation)
            }
        }
        feeds[asset]?.seedTask = Task { [repository] in
            // Let MarketSocket's initial WebSocket book snapshot arrive first; only fall back
            // to REST GET /book if no WS snapshot arrives within the fallback window.
            do { try await Task.sleep(for: LowDataPolicy.bookFallbackDelay) } catch { return }
            guard !Task.isCancelled else { return }
            guard let book = try? await repository.book(assetID: asset), !Task.isCancelled else { return }
            self.seed(book, asset: asset, generation: generation)
        }
    }
    private func seed(_ book: OrderBook, asset: String, generation: UUID) {
        guard var feed = feeds[asset], feed.generation == generation else { return }
        if !feed.hasSnapshot { feed.book = book }
        else if feed.book.lastTradePrice == nil, let last = book.lastTradePrice {
            feed.book = OrderBookReducer.reduce(feed.book, .lastTrade(last))
        }
        feeds[asset] = feed; publish(asset)
    }
    private func receive(_ event: OrderBookEvent, asset: String, generation: UUID) {
        guard var feed = feeds[asset], feed.generation == generation else { return }
        if case .connectionState(let state) = event {
            for consumer in feed.liveConsumers.values { consumer.yield(.connection(state)) }
            if state != .live { feed.liveBook = OrderBook(assetID: asset) }
            feeds[asset] = feed
            return
        }
        if case .snapshot = event {
            feed.hasSnapshot = true
            feed.seedTask?.cancel()
            feed.seedTask = nil
        }
        feed.book = OrderBookReducer.reduce(feed.book, event)
        feed.liveBook = OrderBookReducer.reduce(feed.liveBook, event)
        switch event {
        case .snapshot, .priceChanges, .lastTrade:
            if let value = feed.liveBook.displayProbability {
                let point = PriceHistoryPoint(date: Date(), price: value)
                for consumer in feed.liveConsumers.values { consumer.yield(.quote(point)) }
            }
        case .tickSize, .connectionState: break
        }
        feeds[asset] = feed; publish(asset)
    }
    private func publish(_ asset: String) {
        guard var feed = feeds[asset], let value = feed.book.displayProbability, value != feed.latest else { return }
        feed.latest = value; feeds[asset] = feed
        for continuation in feed.consumers.values { continuation.yield(value) }
    }
    private func detach(_ asset: String, id: UUID) {
        guard var feed = feeds[asset], feed.consumers[id] != nil || feed.liveConsumers[id] != nil
        else { cancelled.insert(id); return }
        feed.consumers[id] = nil
        feed.liveConsumers[id] = nil
        if feed.consumers.isEmpty && feed.liveConsumers.isEmpty {
            feed.socketTask?.cancel(); feed.seedTask?.cancel(); feeds[asset] = nil
        } else { feeds[asset] = feed }
    }
}
