//
//  RTDSCryptoPriceMapper.swift
//  NextOutcome
//
//  Created by Sok Pich on 13/07/2026.
//

import Foundation
import OrderbookDomain

/// A message from Polymarket's RTDS feed (`wss://ws-live-data.polymarket.com`).
/// The envelope is `{ topic, type, timestamp, payload, connection_id }`; only `topic`,
/// `type`, and `payload` matter here. `payload` is optional so connection acks / status
/// frames (which carry none) decode cleanly to "no point".
struct RTDSMessageDTO<Payload: Decodable>: Decodable {
    let topic: String
    let type: String
    let payload: Payload?
}

/// The `crypto_prices` / `crypto_prices_chainlink` `update` payload:
/// `{ symbol, timestamp(ms), value }`.
struct RTDSCryptoPricePayloadDTO: Decodable {
    /// Exchange pair, e.g. `"BTCUSDT"`.
    let symbol: String
    /// Unix timestamp in milliseconds for the update.
    let timestamp: Double
    /// The spot price in US dollars at that time.
    let value: RTDSCryptoPriceValue
}

private struct RTDSCryptoPriceHistoryDTO: Decodable {
    struct Sample: Decodable { let timestamp: Double; let value: RTDSCryptoPriceValue }
    let symbol: String
    let data: [Sample]
}

/// RTDS documents decimal strings and also sends JSON numbers on the oracle topics.
struct RTDSCryptoPriceValue: Decodable {
    let decimal: Decimal

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Decimal.self) {
            decimal = number
            return
        }
        let text = try container.decode(String.self)
        guard Double(text)?.isFinite == true,
              let number = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), number.isFinite else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid RTDS price")
        }
        decimal = number
    }
}

/// Pure translation between RTDS crypto-price frames and the domain's `CryptoSpotPricePoint`,
/// plus the app-symbol → exchange-pair mapping. Kept separate from `RTDSSocket` so the
/// decode/mapping is unit-testable without any live connection.
enum RTDSCryptoPriceMapper {
    /// The Chainlink-oracle topic on the legacy RTDS feed.
    static let chainlinkTopic = "crypto_prices_chainlink"
    static let binanceTopic = "crypto_prices"

    /// Maps a plain asset symbol the app carries (`"BTC"`, `"ETH"`, …) to the pair the
    /// chainlink topic keys on — a lowercase `"<coin>/usd"` (e.g. `"btc/usd"`), as observed
    /// on the live RTDS feed. Idempotent if the value is already a pair.
    /// - Parameter symbol: The app's asset symbol.
    /// - Returns: The RTDS chainlink pair symbol.
    static func exchangeSymbol(for symbol: String, topic: String = chainlinkTopic) -> String {
        if topic == binanceTopic {
            let pair = symbol.uppercased().replacingOccurrences(of: "/", with: "").replacingOccurrences(of: "-", with: "")
            return pair.hasSuffix("USDT") ? pair : pair + "USDT"
        }
        let lower = symbol.lowercased()
        return lower.contains("/") ? lower : lower + "/usd"
    }

    /// Builds the legacy RTDS subscription frame. Oracle filters contain serialized
    /// JSON text with an unescaped pair slash; Binance filters contain the pair directly.
    /// Oracle subscriptions include both the initial history and subsequent updates.
    static func subscribeMessage(topic: String = chainlinkTopic, exchangeSymbol: String? = nil) -> Data {
        var subscription = ["topic": topic, "type": "update"]
        if let exchangeSymbol, topic == binanceTopic {
            subscription["filters"] = exchangeSymbol.lowercased()
        } else if let exchangeSymbol {
            // RTDS replays history for escaped pair text but only routes live updates
            // when the JSON string inside filters contains an unescaped slash.
            let filter = try? JSONSerialization.data(
                withJSONObject: ["symbol": exchangeSymbol], options: [.withoutEscapingSlashes])
            subscription["type"] = "*"
            subscription["filters"] = filter.map { String(decoding: $0, as: UTF8.self) }
        }
        let payload: [String: Any] = [
            "action": "subscribe",
            "subscriptions": [subscription],
        ]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    /// Decodes one raw RTDS frame into a spot-price point, keeping only frames whose payload
    /// matches `exchangeSymbol`. Malformed or non-price frames map to `nil`.
    /// - Parameters:
    ///   - data: The raw frame bytes.
    ///   - exchangeSymbol: The exchange pair to keep (e.g. `"BTCUSDT"`).
    /// - Returns: The decoded point, or `nil` if the frame isn't a matching price update.
    static func point(from data: Data, exchangeSymbol: String, topic: String = chainlinkTopic) -> CryptoSpotPricePoint? {
        guard
            let message = try? JSONDecoder().decode(RTDSMessageDTO<RTDSCryptoPricePayloadDTO>.self, from: data),
            let payload = message.payload,
            message.topic == topic, message.type == "update", payload.symbol.caseInsensitiveCompare(exchangeSymbol) == .orderedSame
        else { return nil }
        return Self.point(timestamp: payload.timestamp, value: payload.value.decimal)
    }

    static func history(from data: Data, exchangeSymbol: String, topic: String) -> [CryptoSpotPricePoint]? {
        guard let message = try? JSONDecoder().decode(RTDSMessageDTO<RTDSCryptoPriceHistoryDTO>.self, from: data),
              message.topic == topic, message.type == "subscribe", let payload = message.payload,
              payload.symbol.caseInsensitiveCompare(exchangeSymbol) == .orderedSame else { return nil }
        return payload.data.compactMap { Self.point(timestamp: $0.timestamp, value: $0.value.decimal) }
    }

    private static func point(timestamp: Double, value: Decimal) -> CryptoSpotPricePoint? {
        guard timestamp.isFinite, timestamp > 0, value.isFinite, value > 0 else { return nil }
        return .init(date: Date(timeIntervalSince1970: timestamp / 1000), price: value)
    }
}
