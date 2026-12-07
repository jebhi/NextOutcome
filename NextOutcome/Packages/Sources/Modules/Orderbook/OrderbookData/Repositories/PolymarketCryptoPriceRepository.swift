//
//  PolymarketCryptoPriceRepository.swift
//  NextOutcome
//
//  Created by Sok Pich on 11/07/2026.
//

import Foundation
import Networking
import OrderbookDomain

/// The live implementation of `CryptoSpotPriceRepository`, backed by polymarket.com's own
/// `/api/crypto/*` Next.js API routes — the same ones the web app uses to draw its
/// dollar-denominated price line and candlesticks. Unlike Gamma/Data/CLOB, these aren't a
/// dedicated API host; they're public reads on the main web host (`PolymarketService.web`).
public struct PolymarketCryptoPriceRepository: CryptoSpotPriceRepository {
    /// The shared API client used for all requests.
    private let client: APIClient
    private let twapLookbackSeconds: Int?
    private let variant: String?

    /// Creates the repository.
    /// - Parameter client: The shared `APIClient`.
    public init(client: APIClient, twapLookbackSeconds: Int? = nil, variant: String? = nil) {
        self.client = client
        self.twapLookbackSeconds = twapLookbackSeconds
        self.variant = variant
    }

    /// Fetches the spot-price series from `GET /api/crypto/price-history`.
    public func spotPriceHistory(
        symbol: String,
        eventStart: Date,
        eventEnd: Date
    ) async throws -> [CryptoSpotPricePoint] {
        let endpoint = Endpoint(
            host: .web,
            path: "/api/crypto/price-history",
            extraQueryItems: try CryptoRoundPriceQuery.items(symbol: symbol, start: eventStart, end: eventEnd,
                                            twap: twapLookbackSeconds, variant: variant, isHistory: true)
        )
        let dtos: [CryptoSpotPricePointDTO] = try await client.fetch(endpoint)
        return OrderbookMapper.spotPriceHistory(from: dtos)
    }

    /// Fetches the window's open/close snapshot from `GET /api/crypto/crypto-price`.
    public func priceWindow(
        symbol: String,
        eventStart: Date,
        eventEnd: Date
    ) async throws -> CryptoPriceWindow {
        let endpoint = Endpoint(
            host: .web,
            path: "/api/crypto/crypto-price",
            extraQueryItems: try CryptoRoundPriceQuery.items(symbol: symbol, start: eventStart, end: eventEnd,
                                            twap: twapLookbackSeconds, variant: variant, isHistory: false)
        )
        let dto: CryptoPriceWindowDTO = try await client.fetch(endpoint)
        return OrderbookMapper.priceWindow(from: dto)
    }

    /// Fetches one page of OHLC candles from `GET /api/chainlink-candles` — the feed the
    /// web's candlestick chart draws from. The server requires `limit` to be exactly the
    /// page size; paging back is done with an exclusive millisecond `endTime` cursor
    /// (`before - 1ms`), mirroring how the web requests older pages.
    public func candles(
        symbol: String,
        interval: CandleInterval,
        before: Date?
    ) async throws -> [Candle] {
        var query = [
            "symbol": symbol,
            "interval": Self.wireInterval(interval),
            "limit": String(FetchCryptoCandlesUseCase.pageSize)
        ]
        if let before {
            query["endTime"] = String(Int(before.timeIntervalSince1970 * 1000) - 1)
        }
        let endpoint = Endpoint(host: .web, path: "/api/chainlink-candles", query: query)
        let dto: ChainlinkCandlesResponseDTO = try await client.fetch(endpoint)
        return OrderbookMapper.candles(from: dto)
    }

    /// The candle feed's wire name for an interval ("5m"/"15m").
    private static func wireInterval(_ interval: CandleInterval) -> String {
        switch interval {
        case .fiveMinute: return "5m"
        case .fifteenMinute: return "15m"
        }
    }

}
