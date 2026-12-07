//
//  MarketLiveViewModel.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation
import Observation
import OrderbookDomain
import DesignSystem

/// Drives the live market section on a market detail screen: a live order book plus a
/// price-history chart whose time window the user can change.
///
/// `@MainActor` + `@Observable` so SwiftUI re-renders as the book and history update.
@MainActor
@Observable
public final class MarketLiveViewModel {
    /// Connection status shown alongside the live book.
    public enum Connection {
        /// Establishing the stream.
        case connecting
        /// Receiving live updates.
        case live
        /// The stream ended (no more updates).
        case offline
    }

    /// The latest order book, or `nil` before the first arrives.
    public private(set) var book: OrderBook?
    /// The price-history series for the chart.
    public private(set) var history: [PriceHistoryPoint] = []
    /// The current connection status.
    public private(set) var connection: Connection = .connecting
    /// The chart's selected time window. Changing it reloads the history.
    public var range: ChartTimeRange = .all {
        didSet { if range != oldValue, running { reload() } }
    }
    public private(set) var failed = false
    public private(set) var hasRealtime = false
    public var availableRanges: [ChartTimeRange] { ChartTimeRange.historicalRanges + (hasRealtime ? [.realtime] : []) }

    /// The token this view model streams.
    public var chartAssetID: String { assetID }
    private let assetID: String
    /// Use case that fetches chart history.
    private let fetchHistory: FetchPriceHistoryUseCase
    private var historyTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?
    private var liveHistory: [PriceHistoryPoint] = []
    private var sessionGeneration = 0
    private var generation = 0
    private var running = false

    /// Creates the view model.
    /// - Parameters:
    ///   - assetID: The token to stream.
    ///   - observeBook: Use case supplying live book states.
    ///   - fetchHistory: Use case supplying chart history.
    public init(
        assetID: String,
        observeBook: ObserveOrderBookUseCase,
        fetchHistory: FetchPriceHistoryUseCase
    ) {
        self.assetID = assetID
        self.fetchHistory = fetchHistory
    }

    /// Loads chart history then subscribes to live book updates. No-op if already running.
    public func start(probabilityStream: (any ProbabilityStreaming)? = nil) {
        guard !running else { return }
        running = true
        hasRealtime = false
        liveHistory = []
        sessionGeneration += 1
        let session = sessionGeneration
        if let probabilityStream {
            liveTask = Task { [weak self] in
                guard let self else { return }
                for await event in probabilityStream.liveUpdates(assetID: self.assetID) {
                    guard !Task.isCancelled, self.running, self.sessionGeneration == session else { return }
                    switch event {
                    case .quote(let point):
                        self.hasRealtime = true
                        self.connection = .live
                        if let last = self.liveHistory.last, point.date <= last.date { continue }
                        self.liveHistory.append(point)
                        self.liveHistory = Array(self.liveHistory.filter { $0.date >= point.date.addingTimeInterval(-60) }.suffix(5000))
                        if self.range == .realtime { self.history = self.liveHistory }
                    case .connection(let state):
                        if state != .live {
                            self.hasRealtime = false
                            self.liveHistory = []
                            self.connection = .connecting
                            if self.range == .realtime { self.range = .all }
                        }
                    }
                }
            }
        }
        reload()
    }

    /// Cancels the subscription. Call from the view's teardown.
    public func stop() {
        running = false
        sessionGeneration += 1
        generation += 1
        historyTask?.cancel()
        liveTask?.cancel(); liveTask = nil
        historyTask = nil
    }

    /// Cancels the previous selection. Historical modes never subscribe to live quotes.
    private func reload() {
        generation += 1
        let request = generation
        let selected = range
        let end = Date()
        let start = selected == .all ? Date.distantPast : end.addingTimeInterval(-selected.duration)
        historyTask?.cancel()
        history = []
        failed = false
        connection = selected == .realtime ? .connecting : .offline
        if selected == .realtime { history = liveHistory; return }

        historyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.fetchHistory.execute(assetID: self.assetID, interval: selected.historyInterval)
                guard !Task.isCancelled, request == self.generation else { return }
                let valid = fetched.filter { $0.date >= start && $0.date <= end && $0.price >= 0 && $0.price <= 1 }
                var byDate: [Date: PriceHistoryPoint] = [:]
                for point in valid { byDate[point.date] = point }
                let ordered = byDate.values.sorted { $0.date < $1.date }
                if ordered.count > 1500 {
                    let step = Double(ordered.count - 1) / 1499
                    self.history = (0..<1500).map { ordered[Int((Double($0) * step).rounded())] }
                } else { self.history = ordered }
            } catch {
                guard !Task.isCancelled, request == self.generation else { return }
                self.failed = true
            }
        }
    }

}

public extension ChartTimeRange {
    var historyInterval: PriceHistoryInterval {
        switch self {
        case .realtime, .oneHour: .oneHour
        case .sixHour: .sixHour
        case .oneDay: .oneDay
        case .oneWeek: .oneWeek
        case .oneMonth: .oneMonth
        case .all: .max
        }
    }
}
