import Foundation
import OrderbookDomain
#if canImport(os)
import os
#endif

/// One reconnecting RTDS subscription per consumer. Matching source timestamps,
/// rather than pongs, determine whether the live price feed is progressing.
public struct RTDSSocket: CryptoSpotPriceStreaming {
    private let topic: String
    private let connect: @Sendable () -> any RTDSConnection
    private let activityTimeout: Duration
    private let liveActivityTimeout: Duration
    private let watchdogInterval: Duration
    private let retryDelay: @Sendable (Int) -> Duration
    #if canImport(os)
    private let logger = Logger(subsystem: "com.nextoutcome.networking", category: "RTDSSocket")
    #endif

    public init(url: URL = URL(string: "wss://ws-live-data.polymarket.com")!, twapLookbackSeconds: Int? = nil, usesBinance: Bool = false) {
        switch twapLookbackSeconds {
        case nil where usesBinance: topic = RTDSCryptoPriceMapper.binanceTopic
        case 30: topic = "crypto_prices_twap_thirty"
        case 60: topic = "crypto_prices_twap_sixty"
        default: topic = RTDSCryptoPriceMapper.chainlinkTopic
        }
        connect = { URLSessionRTDSConnection(url: url) }
        activityTimeout = .seconds(30)
        liveActivityTimeout = .seconds(10)
        watchdogInterval = .seconds(2)
        retryDelay = { Self.backoff($0) }
    }

    init(topic: String, activityTimeout: Duration = .seconds(30),
         liveActivityTimeout: Duration? = nil,
         watchdogInterval: Duration = .seconds(5),
         retryDelay: @escaping @Sendable (Int) -> Duration = { RTDSSocket.backoff($0) },
         connect: @escaping @Sendable () -> any RTDSConnection) {
        self.topic = topic
        self.activityTimeout = activityTimeout
        self.liveActivityTimeout = liveActivityTimeout ?? activityTimeout
        self.watchdogInterval = watchdogInterval
        self.retryDelay = retryDelay
        self.connect = connect
    }

    public func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                for await update in priceUpdates(symbol: symbol) {
                    guard !Task.isCancelled else { return }
                    if case .tick(let point) = update { continuation.yield(point) }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func priceUpdates(symbol: String) -> AsyncStream<CryptoSpotPriceUpdate> {
        let exchangeSymbol = RTDSCryptoPriceMapper.exchangeSymbol(for: symbol, topic: topic)
        return AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                var attempt = 0
                while !Task.isCancelled {
                    let receivedPrice = await receiveConnection(exchangeSymbol: exchangeSymbol, into: continuation)
                    guard !Task.isCancelled else { return }
                    attempt = receivedPrice ? 1 : min(attempt + 1, 7)
                    do { try await Task.sleep(for: retryDelay(attempt)) } catch { return }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func receiveConnection(
        exchangeSymbol: String,
        into output: AsyncStream<CryptoSpotPriceUpdate>.Continuation
    ) async -> Bool {
        let connection = connect()
        let activity = RTDSPriceActivity()
        let updates = AsyncStream<CryptoSpotPriceUpdate>.makeStream()
        // These workers have explicitly owned lifetimes. Waiting for a task group
        // here would let a transport stuck inside receive/send block reconnection.
        let reader = Task {
            defer { updates.continuation.finish() }
            do {
                try await connection.send("ping")
                let subscription = RTDSCryptoPriceMapper.subscribeMessage(
                    topic: topic, exchangeSymbol: topic == RTDSCryptoPriceMapper.chainlinkTopic ? nil : exchangeSymbol)
                try Task.checkCancellation()
                try await connection.send(String(decoding: subscription, as: UTF8.self))
                while !Task.isCancelled {
                    let data = try await connection.receive()
                    try Task.checkCancellation()
                    if let point = RTDSCryptoPriceMapper.point(from: data, exchangeSymbol: exchangeSymbol, topic: topic) {
                        await activity.recordPrice(sourceTime: point.date)
                        updates.continuation.yield(.tick(point))
                    } else if let history = RTDSCryptoPriceMapper.history(from: data, exchangeSymbol: exchangeSymbol, topic: topic), !history.isEmpty {
                        // A replay fills the chart but does not establish a live feed.
                        // Letting it reset the deadline can double the wait for a
                        // silent subscription every time the connection is replaced.
                        updates.continuation.yield(.history(history))
                    }
                }
            } catch {
                #if canImport(os)
                if !Task.isCancelled {
                    logger.error("rtds socket dropped: \(String(describing: error), privacy: .public)")
                }
                #endif
            }
        }
        let pinger = Task {
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(5))
                    try Task.checkCancellation()
                    try await connection.send("ping")
                }
            } catch {
                updates.continuation.finish()
            }
        }
        let watchdog = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: watchdogInterval) } catch { return }
                if await activity.isExpired(timeout: activityTimeout, liveTimeout: liveActivityTimeout) {
                    #if canImport(os)
                    let receivedLivePrice = await activity.hasReceivedPrice
                    logger.warning("rtds price deadline expired; topic=\(topic, privacy: .public), symbol=\(exchangeSymbol, privacy: .public), receivedLivePrice=\(receivedLivePrice, privacy: .public)")
                    #endif
                    // Finish independently of the old URLSession callback. Late
                    // frames belong to this finished stream and cannot leak forward.
                    updates.continuation.finish()
                    return
                }
            }
        }
        defer {
            updates.continuation.finish()
            reader.cancel()
            pinger.cancel()
            watchdog.cancel()
            connection.close()
        }
        for await update in updates.stream {
            guard !Task.isCancelled else { break }
            output.yield(update)
        }
        return await activity.hasReceivedPrice
    }

    static func backoff(_ attempt: Int) -> Duration {
        let exponent = min(max(attempt - 1, 0), 6)
        let base = min(5.0, 0.5 * pow(2.0, Double(exponent)))
        return .seconds(base * Double.random(in: 0.8...1.2))
    }
}
