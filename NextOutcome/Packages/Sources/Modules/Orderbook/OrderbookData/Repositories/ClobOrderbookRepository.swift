//
//  ClobOrderbookRepository.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation
import Networking
import OrderbookDomain
import SharedDomain

/// The live implementation of `OrderbookRepository`, backed by Polymarket's CLOB and data
/// REST APIs. Each method builds an `Endpoint`, fetches via the shared `APIClient`, and
/// maps the DTO into domain types with `OrderbookMapper`.
public struct ClobOrderbookRepository: OrderbookRepository {
    /// The shared API client used for all requests.
    private let client: APIClient

    /// Creates the repository.
    /// - Parameter client: The shared `APIClient`.
    public init(client: APIClient) {
        self.client = client
    }

    /// Fetches a one-shot order-book snapshot for a token from CLOB `GET /book`.
    public func book(assetID: String) async throws -> OrderBook {
        let endpoint = Endpoint(host: .clob, path: "/book", query: ["token_id": assetID])
        let dto: ClobBookDTO = try await client.fetch(endpoint)
        return OrderbookMapper.book(from: dto, assetID: assetID)
    }

    /// Fetches token history at the sampling interval used by the market chart.
    /// - Parameters:
    ///   - assetID: The token to fetch history for.
    ///   - interval: The time window.
    /// - Returns: The parsed history points.
    public func priceHistory(
        assetID: String,
        interval: PriceHistoryInterval
    ) async throws -> [PriceHistoryPoint] {
        try await priceHistory(assetID: assetID, interval: interval, onPartial: nil)
    }

    public func priceHistory(
        assetID: String,
        interval: PriceHistoryInterval,
        onPartial: PriceHistoryPartialHandler?
    ) async throws -> [PriceHistoryPoint] {
        try Task.checkCancellation()
        if interval == .max {
            // Three-hour buckets retain the complete lifetime. Finer buckets only
            // cover the recent month, so replace their overlap without losing older prices.
            let coarse = try await dataPriceHistory(assetID: assetID, interval: .max, bucketSeconds: 10_800)
            try Task.checkCancellation()
            if let onPartial, !coarse.isEmpty {
                await onPartial(coarse)
                try Task.checkCancellation()
            }
            if LowDataPolicy.skipsFineMaxHistory { return coarse }
            do {
                let recent = try await dataPriceHistory(assetID: assetID, interval: .oneMonth, bucketSeconds: 600)
                try Task.checkCancellation()
                guard let first = recent.first?.date, let last = recent.last?.date else { return coarse }
                let outsideRecent = coarse.filter { $0.date < first || $0.date > last }
                return (outsideRecent + recent).sorted { $0.date < $1.date }
            } catch {
                try checkHistoryCancellation(error)
                return coarse
            }
        }

        let baseBucketSeconds: Int
        switch interval {
        case .oneHour, .sixHour: baseBucketSeconds = 60
        case .oneDay: baseBucketSeconds = 300
        case .oneWeek: baseBucketSeconds = 1_800
        case .oneMonth, .max: baseBucketSeconds = 600
        }
        let bucketSeconds = baseBucketSeconds * LowDataPolicy.historyBucketMultiplier
        if interval != .oneMonth {
            // CLOB's recent samples include the minutes still absent from v2's
            // aggregated buckets. v2 remains available for assets without CLOB history.
            do {
                let dto: PriceHistoryDTO = try await client.fetch(Endpoint(
                    host: .clob, path: "/prices-history",
                    query: ["market": assetID, "interval": interval.rawValue, "fidelity": String(bucketSeconds / 60)]
                ))
                try Task.checkCancellation()
                let points = OrderbookMapper.priceHistory(from: dto)
                if !points.isEmpty {
                    let byDate = Dictionary(points.map { ($0.date, $0) }, uniquingKeysWith: { _, latest in latest })
                    return byDate.values.sorted { $0.date < $1.date }
                }
            } catch {
                try checkHistoryCancellation(error)
            }
        }
        return try await dataPriceHistory(assetID: assetID, interval: interval, bucketSeconds: bucketSeconds)
    }

    private func dataPriceHistory(
        assetID: String, interval: PriceHistoryInterval, bucketSeconds: Int
    ) async throws -> [PriceHistoryPoint] {
        var query = ["token_id": assetID, "interval": interval.rawValue,
                     "limit": "1000", "bucket_seconds": String(bucketSeconds)]
        var points: [Date: PriceHistoryPoint] = [:]
        var cursors = Set<String>()
        while true {
            try Task.checkCancellation()
            let result: TokenHistoryPage = try await client.fetch(
                Endpoint(host: .data, path: "/v2/prices-history", query: query)
            )
            try Task.checkCancellation()
            for point in result.data {
                let date = Date(timeIntervalSince1970: point.timestamp)
                points[date] = PriceHistoryPoint(date: date, price: point.price)
            }
            guard let next = result.pagination?.nextCursor, !next.isEmpty else { break }
            guard cursors.insert(next).inserted else { throw HistoryPaginationError.repeatedCursor }
            query["cursor"] = next
        }
        return points.values.sorted { $0.date < $1.date }
    }

    private enum HistoryPaginationError: Error { case repeatedCursor }

    private func checkHistoryCancellation(_ error: Error) throws {
        try Task.checkCancellation()
        let underlying: Error
        if case let APIError.unknown(cause) = error { underlying = cause }
        else { underlying = error }
        if underlying is CancellationError || (underlying as? URLError)?.code == .cancelled {
            throw CancellationError()
        }
    }

    private struct TokenHistoryPage: Decodable {
        struct Point: Decodable {
            let timestamp: TimeInterval
            let price: Decimal
        }

        struct Pagination: Decodable {
            let nextCursor: String?
        }

        let data: [Point]
        let pagination: Pagination?
    }

    /// Fetches authoritative server time from CLOB `GET /time`.
    public func serverTime() async throws -> Date {
        // CLOB `GET /time` returns a bare epoch-seconds integer (e.g. `1783008640`).
        let endpoint = Endpoint(host: .clob, path: "/time")
        let epoch: Double = try await client.fetch(endpoint)
        return Date(timeIntervalSince1970: epoch)
    }

    /// Fetches recent executed trades for an event from data `GET /v2/trades`.
    /// - Parameters:
    ///   - eventID: The event to fetch trades for.
    ///   - limit: The maximum number of trades to return.
    /// - Returns: The parsed recent trades.
    public func recentTrades(eventID: String, limit: Int) async throws -> [RecentTrade] {
        let eventID = eventID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !eventID.isEmpty, limit > 0 else { return [] }
        let endpoint = Endpoint(
            host: .data,
            path: "/v2/trades",
            // The feed can reuse a 300-second response even when the local cache is bypassed.
            query: ["event_id": eventID, "limit": String(limit),
                    "_": String(Int64(Date().timeIntervalSince1970 * 1000))]
        )
        let response: RecentTradesResponseDTO = try await client.fetch(endpoint)
        return OrderbookMapper.recentTrades(from: response.data, fallbackScope: "event:\(eventID)")
    }

    /// Fetches recent trades for at most 20 conditions through the v2 Data API's `condition` filter.
    /// The request always carries an explicit condition scope and never falls back to a global feed.
    public func recentTrades(
        conditionIDs: [String],
        assetIDs: [String]?,
        limit: Int
    ) async throws -> [RecentTrade] {
        let conditions = FetchRecentTradesUseCase.uniqueIDs(conditionIDs, lowercased: true)
        guard conditions.count <= FetchRecentTradesUseCase.maximumConditionIDs else {
            throw FetchRecentTradesUseCase.QueryError.tooManyConditionIDs
        }
        guard conditions.allSatisfy(FetchRecentTradesUseCase.isSingleConditionID) else {
            throw FetchRecentTradesUseCase.QueryError.invalidConditionID
        }
        guard (0...FetchRecentTradesUseCase.maximumLimit).contains(limit) else {
            throw FetchRecentTradesUseCase.QueryError.invalidLimit
        }
        guard !conditions.isEmpty, limit > 0 else { return [] }

        let assets = assetIDs.map { FetchRecentTradesUseCase.uniqueIDs($0, lowercased: false) }
        if let assets, assets.count > FetchRecentTradesUseCase.maximumAssetIDs {
            throw FetchRecentTradesUseCase.QueryError.tooManyAssetIDs
        }
        if let assets, assets.isEmpty { return [] }

        let endpoint = Endpoint(
            host: .data,
            path: "/v2/trades",
            query: [
                "condition": conditions.joined(separator: ","),
                "limit": String(limit),
                "_": String(Int64(Date().timeIntervalSince1970 * 1000))
            ]
        )
        let response: RecentTradesResponseDTO = try await client.fetch(endpoint)
        let trades = OrderbookMapper.recentTrades(
            from: response.data,
            conditionIDs: Set(conditions),
            assetIDs: assets.map { Set($0) }
        )
        return Array(trades.prefix(limit))
    }
}
