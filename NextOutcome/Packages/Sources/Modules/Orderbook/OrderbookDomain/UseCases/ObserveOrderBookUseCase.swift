//
//  ObserveOrderBookUseCase.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation

/// Loads REST and socket data concurrently and folds events through the reducer.
public struct ObserveOrderBookUseCase: Sendable {
    /// The REST source used to seed the initial snapshot.
    private let repository: OrderbookRepository
    /// The realtime source of incremental book events.
    private let stream: MarketStreaming

    /// Creates the use case.
    /// - Parameters:
    ///   - repository: Supplies the initial REST snapshot.
    ///   - stream: Supplies live socket events.
    public init(repository: OrderbookRepository, stream: MarketStreaming) {
        self.repository = repository
        self.stream = stream
    }

    /// Streams reconciled order-book states for one token.
    ///
    /// Yields live data while REST is loading. A live snapshot takes precedence over
    /// a late REST seed. Cancelling the consuming task tears down both sources.
    /// - Parameter assetID: The token to observe.
    /// - Returns: An async stream of successive `OrderBook` states.
    public func execute(assetID: String) -> AsyncStream<OrderBook> {
        AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                var book = OrderBook(assetID: assetID)
                var receivedLiveSnapshot = false
                var awaitingREST = true
                var pending: [OrderBookEvent] = []
                let inputs = AsyncStream<BookInput>.makeStream()
                let producer = Task {
                    await withTaskGroup(of: Void.self) { group in
                        group.addTask {
                            let snapshot = try? await repository.book(assetID: assetID)
                            if !Task.isCancelled { inputs.continuation.yield(.seed(snapshot)) }
                        }
                        group.addTask {
                            for await event in stream.events(assetID: assetID) {
                                guard !Task.isCancelled else { break }
                                inputs.continuation.yield(.event(event))
                            }
                        }
                        await group.waitForAll()
                    }
                    inputs.continuation.finish()
                }
                defer { producer.cancel() }
                for await input in inputs.stream {
                    guard !Task.isCancelled else { return }
                    switch input {
                    case .seed(let snapshot):
                        awaitingREST = false
                        if !receivedLiveSnapshot, let snapshot {
                            book = pending.reduce(snapshot, OrderBookReducer.reduce)
                        }
                        pending.removeAll()
                    case .event(let event):
                        if case .snapshot = event {
                            receivedLiveSnapshot = true
                            pending.removeAll()
                        } else if awaitingREST && !receivedLiveSnapshot {
                            pending.append(event)
                        }
                        book = OrderBookReducer.reduce(book, event)
                    }
                    continuation.yield(book)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private enum BookInput: Sendable {
        case seed(OrderBook?)
        case event(OrderBookEvent)
    }
}
