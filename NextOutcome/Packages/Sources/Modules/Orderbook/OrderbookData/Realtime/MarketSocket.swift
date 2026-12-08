import Foundation
import Networking
import OrderbookDomain
import SharedDomain

/// One reconnecting connection for every active asset, with dynamic subscriptions.
public actor MarketSocket: MarketStreaming {
    private let url: URL
    private let decoder: JSONDecoder
    private let session = URLSession(configuration: .default)
    private var consumers: [String: [UUID: AsyncStream<OrderBookEvent>.Continuation]] = [:]
    private var cancelled: Set<UUID> = []
    private var socket: URLSessionWebSocketTask?
    private var ready = false
    private var runner: Task<Void, Never>?
    private var generation = UUID()
    private var lastActivity = ContinuousClock.now
    public init(url: URL = URL(string: "wss://ws-subscriptions-clob.polymarket.com/ws/market")!,
                decoder: JSONDecoder = .makePolymarket()) {
        self.url = url; self.decoder = decoder
    }
    public nonisolated func events(assetID: String) -> AsyncStream<OrderBookEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(64)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in Task { await self.detach(assetID, id: id) } }
            Task { await self.attach(assetID, id: id, continuation: continuation) }
        }
    }
    private func attach(_ asset: String, id: UUID, continuation: AsyncStream<OrderBookEvent>.Continuation) async {
        guard cancelled.remove(id) == nil else { return }
        if case .terminated = continuation.yield(.connectionState(ready ? .live : .connecting)) {
            cancelled.remove(id)
            return
        }
        let newAsset = consumers[asset] == nil
        consumers[asset, default: [:]][id] = continuation
        if runner == nil {
            generation = UUID()
            let current = generation
            runner = Task { await self.run(current) }
        } else if newAsset && ready, let socket {
            do { try await send(socket, assets: [asset], operation: "subscribe") }
            catch { socket.cancel(with: .goingAway, reason: nil) }
        }
    }
    private func detach(_ asset: String, id: UUID) async {
        guard consumers[asset]?[id] != nil else {
            if cancelled.count > 256 { cancelled.removeAll(keepingCapacity: false) }
            cancelled.insert(id)
            return
        }
        consumers[asset]?[id] = nil
        guard consumers[asset]?.isEmpty == true else { return }
        consumers[asset] = nil
        if consumers.isEmpty {
            generation = UUID()
            runner?.cancel(); runner = nil; ready = false
            socket?.cancel(with: .goingAway, reason: nil); socket = nil
        } else if ready, let socket {
            do { try await send(socket, assets: [asset], operation: "unsubscribe") }
            catch { socket.cancel(with: .goingAway, reason: nil) }
        }
    }
    private func run(_ current: UUID) async {
        var attempt = 0
        while !Task.isCancelled && generation == current && !consumers.isEmpty {
            let connection = session.webSocketTask(with: url)
            socket = connection; ready = false; lastActivity = .now; connection.resume()
            var heartbeat: Task<Void, Never>?
            do {
                let initial = Set(consumers.keys)
                try await send(connection, assets: Array(initial), operation: nil)
                guard generation == current && !Task.isCancelled else { break }
                ready = true
                lastActivity = .now
                let desired = Set(consumers.keys)
                if !desired.subtracting(initial).isEmpty {
                    try await send(connection, assets: Array(desired.subtracting(initial)), operation: "subscribe")
                }
                if !initial.subtracting(desired).isEmpty {
                    try await send(connection, assets: Array(initial.subtracting(desired)), operation: "unsubscribe")
                }
                broadcast(.connectionState(.live))
                heartbeat = Task { [weak self] in
                    do {
                        while !Task.isCancelled {
                            try await Task.sleep(for: LowDataPolicy.marketSocketHeartbeat)
                            if let self, await self.isStale() {
                                connection.cancel(with: .goingAway, reason: nil)
                                return
                            }
                            try await connection.send(.string("PING"))
                        }
                    } catch {
                        if !Task.isCancelled { connection.cancel(with: .goingAway, reason: nil) }
                    }
                }
                while !Task.isCancelled && generation == current {
                    let message = try await connection.receive()
                    guard generation == current else { break }
                    attempt = 0
                    lastActivity = .now
                    let data: Data
                    switch message {
                    case .data(let value): data = value
                    case .string(let value): data = Data(value.utf8)
                    @unknown default: continue
                    }
                    for (asset, event) in Self.decode(data, decoder: decoder) {
                        for continuation in consumers[asset]?.values ?? [:].values { continuation.yield(event) }
                    }
                }
            } catch {
                if generation == current && !Task.isCancelled { broadcast(.connectionState(.reconnecting)) }
            }
            heartbeat?.cancel(); connection.cancel(with: .goingAway, reason: nil)
            guard generation == current && !Task.isCancelled else { break }
            ready = false; socket = nil; attempt += 1
            let base = min(30.0, 0.5 * pow(2, Double(min(attempt - 1, 6))))
            let delay = base * Double.random(in: 0.75...1.25)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }
    private func isStale() -> Bool {
        ContinuousClock.now - lastActivity > LowDataPolicy.marketSocketStaleTimeout
    }
    private func send(_ connection: URLSessionWebSocketTask, assets: [String], operation: String?) async throws {
        guard !assets.isEmpty else { return }
        var payload: [String: Any] = ["assets_ids": assets, "custom_feature_enabled": true]
        if let operation { payload["operation"] = operation }
        else { payload["type"] = "market" }
        let data = try JSONSerialization.data(withJSONObject: payload)
        try await connection.send(.string(String(decoding: data, as: UTF8.self)))
    }
    private func broadcast(_ event: OrderBookEvent) {
        for subscribers in consumers.values { for continuation in subscribers.values { continuation.yield(event) } }
    }
    /// New price_change frames contain changes for several assets: route before reducing.
    static func decode(_ data: Data, decoder: JSONDecoder = .makePolymarket()) -> [(String, OrderBookEvent)] {
        guard let firstByte = data.first(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }) else {
            return []
        }
        let messages: [MarketMessageDTO]
        if firstByte == 0x5B { // '['
            guard let batch = try? decoder.decode([MarketMessageDTO].self, from: data) else { return [] }
            messages = batch
        } else if firstByte == 0x7B { // '{'
            guard let single = try? decoder.decode(MarketMessageDTO.self, from: data) else { return [] }
            messages = [single]
        } else {
            return []
        }
        return messages.flatMap { message in
            if message.eventType == "price_change", let changes = message.priceChanges {
                let grouped = Dictionary(grouping: changes.compactMap { change -> (String, LevelChange)? in
                    guard let asset = change.assetId, let price = Decimal(string: change.price),
                          let size = Decimal(string: change.size), ["BUY", "SELL"].contains(change.side.uppercased()) else { return nil }
                    return (asset, LevelChange(side: change.side.uppercased() == "BUY" ? .bid : .ask, price: price, size: size))
                }, by: { $0.0 })
                return grouped.map { ($0.key, OrderBookEvent.priceChanges($0.value.map { $0.1 })) }
            }
            guard let asset = message.assetId else { return [] }
            if message.eventType == "last_trade_price",
               let rawPrice = message.price, let price = Decimal(string: rawPrice) {
                return [(asset, .lastTrade(price, fill: execution(from: message, asset: asset, price: price)))]
            }
            return OrderbookMapper.events(from: message).map { (asset, $0) }
        }
    }

    private static func execution(from message: MarketMessageDTO, asset: String, price: Decimal) -> RecentTrade? {
        guard !asset.isEmpty, price > 0, price <= 1,
              let rawSide = message.side, let side = RecentTrade.Side(rawValue: rawSide.lowercased()),
              let rawSize = message.size, let size = Decimal(string: rawSize), size > 0,
              let milliseconds = message.timestamp?.milliseconds, milliseconds > 0 else { return nil }
        let hash = message.transactionHash?.lowercased()
        let id = ["ws", asset, String(milliseconds), side.rawValue, "\(price)", "\(size)", hash ?? ""].joined(separator: ":")
        return RecentTrade(id: id, side: side, price: price, size: size, outcome: "",
                           timestamp: Date(timeIntervalSince1970: Double(milliseconds) / 1000),
                           assetID: asset, transactionHash: hash)
    }
}
