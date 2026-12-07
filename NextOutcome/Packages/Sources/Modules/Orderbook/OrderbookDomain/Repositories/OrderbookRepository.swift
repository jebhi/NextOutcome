//
//  OrderbookRepository.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation

/// Receives a nonempty coarse lifetime snapshot for the asset in the current request.
public typealias PriceHistoryPartialHandler = @Sendable ([PriceHistoryPoint]) async -> Void

/// REST reads for the CLOB order book and historical prices.
public protocol OrderbookRepository: Sendable {
    /// One-shot order-book snapshot (used before the socket's first `book` arrives).
    func book(assetID: String) async throws -> OrderBook
    /// Historical price series for the chart.
    func priceHistory(assetID: String, interval: PriceHistoryInterval) async throws -> [PriceHistoryPoint]
    /// Returns final history, optionally delivering a coarse snapshot once for `.max`.
    /// The request awaits the callback before returning its final result.
    func priceHistory(
        assetID: String,
        interval: PriceHistoryInterval,
        onPartial: PriceHistoryPartialHandler?
    ) async throws -> [PriceHistoryPoint]
    /// Authoritative CLOB server time (`GET /time`, epoch seconds). Used as the single
    /// source of truth for the live countdown so it can't drift with the device clock.
    func serverTime() async throws -> Date
    /// Recent executed trades for an event, newest first (data `/v2/trades` feed).
    func recentTrades(eventID: String, limit: Int) async throws -> [RecentTrade]
    /// Recent executed trades scoped to condition IDs, newest first.
    /// Optional asset IDs further filter the response after the condition-scoped request.
    func recentTrades(conditionIDs: [String], assetIDs: [String]?, limit: Int) async throws -> [RecentTrade]
}

public extension OrderbookRepository {
    /// Repositories with only a final result use their existing fetch once.
    func priceHistory(
        assetID: String,
        interval: PriceHistoryInterval,
        onPartial: PriceHistoryPartialHandler?
    ) async throws -> [PriceHistoryPoint] {
        try Task.checkCancellation()
        let history = try await priceHistory(assetID: assetID, interval: interval)
        try Task.checkCancellation()
        return history
    }

    /// Safe compatibility default for lightweight repositories without scoped trade data.
    func recentTrades(conditionIDs: [String], assetIDs: [String]?, limit: Int) async throws -> [RecentTrade] {
        []
    }
}

/// Realtime port: a reconnecting stream of normalized book events for one token.
/// The concrete socket lives in the Data layer; Domain only sees this protocol.
public protocol MarketStreaming: Sendable {
    /// Opens a reconnecting stream of normalized book events for one token.
    /// - Parameter assetID: The token to subscribe to.
    /// - Returns: An async stream of `OrderBookEvent`s to feed into the reducer.
    func events(assetID: String) -> AsyncStream<OrderBookEvent>
}
