//
//  OrderbookMapper.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation
import OrderbookDomain

/// Translates the network DTOs into clean domain types, parsing string-encoded numbers
/// into `Decimal` and normalizing the many WebSocket message shapes into a single stream
/// of `OrderBookEvent`s. Keeping this mapping in one place means the domain never sees the
/// API's quirks.
enum OrderbookMapper {

    // MARK: REST

    /// Maps a REST `/book` response into a reconciled `OrderBook`.
    /// - Parameters:
    ///   - dto: The decoded book response.
    ///   - assetID: The token requested, used as a fallback if the DTO omits it.
    /// - Returns: A sorted, parsed order book.
    static func book(from dto: ClobBookDTO, assetID: String) -> OrderBook {
        OrderBook(
            assetID: dto.assetId ?? assetID,
            bids: sortedBids(dto.bids?.compactMap(level(from:)) ?? []),
            asks: sortedAsks(dto.asks?.compactMap(level(from:)) ?? []),
            lastTradePrice: dto.lastTradePrice.flatMap { Decimal(string: $0) },
            tickSize: dto.tickSize.flatMap { Decimal(string: $0) }
        )
    }

    /// Maps a `/prices-history` response into domain history points.
    /// - Parameter dto: The decoded history response.
    /// - Returns: The parsed price-history points.
    static func priceHistory(from dto: PriceHistoryDTO) -> [PriceHistoryPoint] {
        dto.history.map {
            PriceHistoryPoint(date: Date(timeIntervalSince1970: $0.t), price: Decimal($0.p))
        }
    }

    /// Maps `/v2/trades` DTOs into domain trades. Scoped calls require an echoed condition ID
    /// and optionally require an echoed asset ID before accepting a row.
    /// - Parameters:
    ///   - dtos: The decoded trades.
    ///   - conditionIDs: Allowed conditions, or `nil` for the existing event-filtered endpoint.
    ///   - assetIDs: Optional allowed outcome tokens.
    ///   - fallbackScope: Used only when the response omits condition and asset identity.
    /// - Returns: The parsed recent trades.
    static func recentTrades(
        from dtos: [TradeDTO],
        conditionIDs: Set<String>? = nil,
        assetIDs: Set<String>? = nil,
        fallbackScope: String? = nil
    ) -> [RecentTrade] {
        dtos.compactMap { dto in
            guard let price = dto.price, let size = dto.size,
                  !price.isNaN, !size.isNaN, price >= 0, price <= 1, size > 0 else { return nil }
            let ts = dto.timestamp ?? 0
            guard ts.isFinite, ts > 0 else { return nil }
            guard let sideValue = dto.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let side = RecentTrade.Side(rawValue: sideValue) else { return nil }

            let rawConditionID = dto.conditionId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let conditionID = rawConditionID?.isEmpty == false ? rawConditionID : nil
            let rawAssetID = dto.resolvedAssetID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let assetID = rawAssetID?.isEmpty == false ? rawAssetID : nil
            if let conditionIDs {
                guard let conditionID, conditionIDs.contains(conditionID.lowercased()) else { return nil }
            }
            if let assetIDs {
                guard let assetID, assetIDs.contains(assetID) else { return nil }
            }

            let scope = conditionID?.lowercased() ?? (assetID.map { "asset:\($0)" } ?? fallbackScope ?? "")
            let rawTransactionHash = dto.transactionHash?.trimmingCharacters(in: .whitespacesAndNewlines)
            let transactionHash = rawTransactionHash?.isEmpty == false ? rawTransactionHash : nil
            let identity = [scope, assetID ?? "", transactionHash?.lowercased() ?? "", dto.proxyWallet?.lowercased() ?? "",
                            side.rawValue, dto.outcome ?? "", String(ts),
                            NSDecimalNumber(decimal: price).stringValue,
                            NSDecimalNumber(decimal: size).stringValue].joined(separator: "\u{1f}")
            // Deterministic opaque UI identity, not a security hash. Array order is not identity.
            let hash = identity.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
            let id = "trade-" + String(hash, radix: 16)
            return RecentTrade(
                id: id,
                side: side,
                price: price,
                size: size,
                outcome: dto.outcome ?? "",
                timestamp: Date(timeIntervalSince1970: ts),
                assetID: assetID,
                transactionHash: transactionHash
            )
        }
    }

    /// Maps a `/api/crypto/price-history` response into domain spot-price points.
    /// - Parameter dtos: The decoded spot-price samples.
    /// - Returns: The parsed spot-price points, in the order received.
    static func spotPriceHistory(from dtos: [CryptoSpotPricePointDTO]) -> [CryptoSpotPricePoint] {
        dtos.map {
            CryptoSpotPricePoint(date: Date(timeIntervalSince1970: $0.timestamp / 1000), price: Decimal($0.value))
        }
    }

    /// Maps a `/api/chainlink-candles` response into domain candles, oldest first.
    /// - Parameter dto: The decoded candle page.
    /// - Returns: The parsed candles, sorted ascending by bucket start.
    static func candles(from dto: ChainlinkCandlesResponseDTO) -> [Candle] {
        dto.candles
            .sorted { $0.time < $1.time }
            .map {
                Candle(
                    open: Decimal($0.open),
                    high: Decimal($0.high),
                    low: Decimal($0.low),
                    close: Decimal($0.close),
                    start: Date(timeIntervalSince1970: $0.time)
                )
            }
    }

    /// Maps a `/api/crypto/crypto-price` response into a domain price window.
    /// - Parameter dto: The decoded window snapshot.
    /// - Returns: The parsed price window.
    static func priceWindow(from dto: CryptoPriceWindowDTO) -> CryptoPriceWindow {
        CryptoPriceWindow(
            openPrice: dto.openPrice.map { Decimal($0) },
            closePrice: dto.closePrice.map { Decimal($0) },
            timestamp: Date(timeIntervalSince1970: dto.timestamp / 1000),
            completed: dto.completed
        )
    }

    // MARK: WebSocket → normalized events

    /// Normalizes one raw market-channel message into zero or more `OrderBookEvent`s,
    /// switching on its `eventType`. Unknown or empty messages map to no events.
    /// - Parameter message: The decoded WebSocket message.
    /// - Returns: The events to feed into the reducer (possibly empty).
    static func events(from message: MarketMessageDTO) -> [OrderBookEvent] {
        switch message.eventType {
        case "book":
            return [.snapshot(
                bids: sortedBids(message.bids?.compactMap(level(from:)) ?? []),
                asks: sortedAsks(message.asks?.compactMap(level(from:)) ?? []),
                tickSize: message.tickSize.flatMap { Decimal(string: $0) },
                lastTrade: nil
            )]

        case "price_change":
            if let changes = message.changes, !changes.isEmpty {
                return [.priceChanges(changes.compactMap(change(from:)))]
            }
            if let single = singleChange(from: message) {
                return [.priceChanges([single])]
            }
            return []

        case "tick_size_change":
            guard let raw = message.newTickSize ?? message.tickSize,
                  let value = Decimal(string: raw) else { return [] }
            return [.tickSize(value)]

        case "last_trade_price":
            guard let raw = message.price, let value = Decimal(string: raw) else { return [] }
            return [.lastTrade(value)]

        default:
            return []
        }
    }

    // MARK: Helpers

    /// Parses a REST level DTO into a `PriceLevel`, or `nil` if either number is malformed.
    private static func level(from dto: ClobLevelDTO) -> PriceLevel? {
        guard let price = Decimal(string: dto.price), let size = Decimal(string: dto.size) else { return nil }
        return PriceLevel(price: price, size: size)
    }

    /// Parses a WebSocket level DTO into a `PriceLevel`, or `nil` if malformed.
    private static func level(from dto: WSLevelDTO) -> PriceLevel? {
        guard let price = Decimal(string: dto.price), let size = Decimal(string: dto.size) else { return nil }
        return PriceLevel(price: price, size: size)
    }

    /// Parses a WebSocket change DTO into a `LevelChange`, or `nil` if malformed.
    private static func change(from dto: WSChangeDTO) -> LevelChange? {
        guard let price = Decimal(string: dto.price), let size = Decimal(string: dto.size) else { return nil }
        return LevelChange(side: side(from: dto.side), price: price, size: size)
    }

    /// Builds a `LevelChange` from a message that carries a single change inline (rather
    /// than in the `changes` array), or `nil` if any field is missing/malformed.
    private static func singleChange(from message: MarketMessageDTO) -> LevelChange? {
        guard let side = message.side,
              let priceRaw = message.price, let price = Decimal(string: priceRaw),
              let sizeRaw = message.size, let size = Decimal(string: sizeRaw) else { return nil }
        return LevelChange(side: self.side(from: side), price: price, size: size)
    }

    /// Maps the API's "BUY"/"SELL" string to a `BookSide` (SELL → ask, anything else → bid).
    private static func side(from raw: String) -> BookSide {
        raw.uppercased() == "SELL" ? .ask : .bid
    }

    /// Drops empty levels and sorts bids highest price first.
    private static func sortedBids(_ levels: [PriceLevel]) -> [PriceLevel] {
        levels.filter { $0.size > 0 }.sorted { $0.price > $1.price }
    }

    /// Drops empty levels and sorts asks lowest price first.
    private static func sortedAsks(_ levels: [PriceLevel]) -> [PriceLevel] {
        levels.filter { $0.size > 0 }.sorted { $0.price < $1.price }
    }
}
