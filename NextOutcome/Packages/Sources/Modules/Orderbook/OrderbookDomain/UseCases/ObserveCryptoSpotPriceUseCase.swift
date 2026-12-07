//
//  ObserveCryptoSpotPriceUseCase.swift
//  NextOutcome
//
//  Created by Sok Pich on 13/07/2026.
//

import Foundation

public protocol CryptoSpotPriceObserving: Sendable {
    func snapshots(symbol: String, eventStart: Date, eventEnd: Date) -> AsyncStream<CryptoSpotPriceSnapshot>
}

/// Streams the live dollar spot-price series: loads REST history alongside the socket,
/// then merges history and live samples and re-yields the growing
/// series. Mirrors `ObserveOrderBookUseCase`'s seed-then-fold contract, but for the real
/// USD price series that drives the BTC live screen's "Price"/"Candles" modes and the
/// "Current Price" header — replacing the previous 5-second REST poll.
public struct ObserveCryptoSpotPriceUseCase: CryptoSpotPriceObserving {
    /// The REST source used to seed the initial history.
    private let repository: CryptoSpotPriceRepository
    /// The realtime source of live spot-price samples.
    private let stream: CryptoSpotPriceStreaming
    private let recoveryInterval: Duration
    private let staleAfter: Duration

    /// Creates the use case.
    /// - Parameters:
    ///   - repository: Supplies the initial REST history seed.
    ///   - stream: Supplies live spot-price samples.
    public init(repository: CryptoSpotPriceRepository, stream: CryptoSpotPriceStreaming,
                recoveryInterval: Duration = .seconds(5), staleAfter: Duration = .seconds(10)) {
        self.repository = repository
        self.stream = stream
        self.recoveryInterval = recoveryInterval
        self.staleAfter = staleAfter
    }

    /// Streams the growing dollar spot-price series for one asset.
    ///
    /// Yields live samples as soon as they arrive and merges REST history when available.
    /// Existing live samples take precedence over history. Cancelling the consuming task
    /// tears down the subscription.
    /// - Parameters:
    ///   - symbol: The asset symbol, e.g. `"BTC"`.
    ///   - eventStart: The window's open time (used to seed the REST history).
    ///   - eventEnd: The window's close time (used to seed the REST history).
    /// - Returns: An async stream of successive spot-price series.
    public func execute(symbol: String, eventStart: Date, eventEnd: Date) -> AsyncStream<[CryptoSpotPricePoint]> {
        AsyncStream { continuation in
            let task = Task {
                var previous: [CryptoSpotPricePoint]?
                for await snapshot in snapshots(symbol: symbol, eventStart: eventStart, eventEnd: eventEnd) {
                    guard !Task.isCancelled else { break }
                    guard previous != snapshot.points else { continue }
                    previous = snapshot.points
                    continuation.yield(snapshot.points)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Keeps the real current quote available before the selected round opens, while
    /// chart history remains restricted to that round's bounds.
    public func snapshots(symbol: String, eventStart: Date, eventEnd: Date) -> AsyncStream<CryptoSpotPriceSnapshot> {
        AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                guard eventStart < eventEnd else { return }
                let window = eventStart...eventEnd
                var series: [CryptoSpotPricePoint] = []
                var latest: CryptoSpotPricePoint?

                // Open the live subscription while REST history is loading. Fold both
                // sources on this task so late history cannot replace a newer live price.
                let updates = AsyncStream<CryptoSpotPriceUpdate>.makeStream()
                let activity = CryptoSpotRecoveryState()
                let producer = Task {
                    await withTaskGroup(of: Void.self) { group in
                        group.addTask {
                            if let history = try? await repository.spotPriceHistory(
                                symbol: symbol, eventStart: eventStart, eventEnd: eventEnd
                            ), !Task.isCancelled {
                                updates.continuation.yield(.history(history))
                            }
                        }
                        group.addTask {
                            await withTaskGroup(of: Void.self) { live in
                                live.addTask {
                                    for await update in stream.priceUpdates(symbol: symbol) {
                                        guard !Task.isCancelled else { break }
                                        let date: Date? = switch update {
                                        case .tick(let point): point.price > 0 && point.date <= eventEnd ? point.date : nil
                                        case .history(let points): points.filter { $0.price > 0 && $0.date <= eventEnd }.map(\.date).max()
                                        }
                                        if let date { await activity.record(date) }
                                        updates.continuation.yield(update)
                                    }
                                    await activity.finish()
                                }
                                if recoveryInterval > .zero { live.addTask {
                                    while !Task.isCancelled {
                                        do { try await Task.sleep(for: recoveryInterval) } catch { return }
                                        guard await activity.needsRecovery(staleAfter: staleAfter) else { continue }
                                        if let points = try? await repository.spotPriceHistory(
                                            symbol: symbol, eventStart: eventStart, eventEnd: eventEnd
                                        ), !Task.isCancelled {
                                            updates.continuation.yield(.history(points))
                                        }
                                    }
                                } }
                                // The socket task is first to complete during normal finite streams.
                                // Cancel recovery when it finishes and await cancellation cleanup.
                                if await live.next() != nil { live.cancelAll() }
                            }
                        }
                        await group.waitForAll()
                    }
                    updates.continuation.finish()
                }
                defer { producer.cancel() }

                for await update in updates.stream {
                    guard !Task.isCancelled else { break }
                    let previous = CryptoSpotPriceSnapshot(points: series, latest: latest)
                    switch update {
                    case .history(let history):
                        series = Self.merge(history: history, existing: series, within: window)
                        var historyLatest: CryptoSpotPricePoint?
                        for point in history where point.price > 0 && point.date <= eventEnd {
                            if historyLatest.map({ point.date >= $0.date }) ?? true { historyLatest = point }
                        }
                        if let candidate = historyLatest,
                           latest.map({ candidate.date > $0.date }) ?? true {
                            latest = candidate
                        }
                    case .tick(let point):
                        guard point.date <= eventEnd, point.price > 0 else { continue }
                        if latest.map({ point.date >= $0.date }) ?? true { latest = point }
                        guard point.date >= eventStart else {
                            let snapshot = CryptoSpotPriceSnapshot(points: series, latest: latest)
                            if snapshot != previous { continuation.yield(snapshot) }
                            continue
                        }
                        if let last = series.last {
                            guard point.date >= last.date else { continue }
                            if point.date == last.date { series[series.count - 1] = point }
                            else { series.append(point) }
                        } else { series.append(point) }
                    }
                    if series.count > 5000 { series.removeFirst(series.count - 5000) }
                    let snapshot = CryptoSpotPriceSnapshot(points: series, latest: latest)
                    if snapshot != previous || series.isEmpty { continuation.yield(snapshot) }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func merge(history: [CryptoSpotPricePoint], existing: [CryptoSpotPricePoint],
                              within window: ClosedRange<Date>) -> [CryptoSpotPricePoint] {
        var byDate: [Date: CryptoSpotPricePoint] = [:]
        for point in history where window.contains(point.date) && point.price > 0 { byDate[point.date] = point }
        for point in existing { byDate[point.date] = point }
        return byDate.values.sorted { $0.date < $1.date }
    }
}
