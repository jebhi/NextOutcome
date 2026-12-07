import XCTest
import OrderbookDomain
@testable import OrderbookData
import Foundation

final class RTDSCryptoPriceMapperTests: XCTestCase {
    func testDocumentedDecimalStringsDecodeInLiveUpdatesAndReplay() throws {
        let update = Data(#"{"topic":"crypto_prices_twap_sixty","type":"update","payload":{"symbol":"btc/usd","timestamp":1795589372000,"value":"59143.40820150602"}}"#.utf8)
        let quote = try XCTUnwrap(RTDSCryptoPriceMapper.point(from: update, exchangeSymbol: "btc/usd", topic: "crypto_prices_twap_sixty"))
        XCTAssertEqual(quote.price, Decimal(string: "59143.40820150602"))
        XCTAssertEqual(quote.date, Date(timeIntervalSince1970: 1_795_589_372))

        let replay = Data(#"{"topic":"crypto_prices_twap_sixty","type":"subscribe","payload":{"symbol":"btc/usd","data":[{"timestamp":1795589372000,"value":"59143.40820150602"}]}}"#.utf8)
        XCTAssertEqual(RTDSCryptoPriceMapper.history(from: replay, exchangeSymbol: "btc/usd", topic: "crypto_prices_twap_sixty"), [quote])
    }

    func testInvalidDecimalStringCannotBecomeARealPrice() {
        for value in ["NaN", "Infinity", "123invalid", "-1", "0"] {
            let json = Data("{\"topic\":\"crypto_prices_chainlink\",\"type\":\"update\",\"payload\":{\"symbol\":\"btc/usd\",\"timestamp\":1795589372000,\"value\":\"\(value)\"}}".utf8)
            XCTAssertNil(RTDSCryptoPriceMapper.point(from: json, exchangeSymbol: "btc/usd"))
        }
    }
    /// A `crypto_prices_chainlink` `update` frame whose payload symbol matches the target
    /// must decode to a `CryptoSpotPricePoint`: millisecond timestamp → `Date`, `value` →
    /// dollar `Decimal`. (Live wire format captured from the RTDS server: the chainlink
    /// topic keys on lowercase `"btc/usd"`-style pairs.)
    func test_chainlinkUpdate_decodesToPoint() {
        let json = """
        { "topic": "crypto_prices_chainlink", "type": "update", "timestamp": 1710000123999,
          "payload": { "symbol": "btc/usd", "timestamp": 1710000123456, "value": 62464.5 },
          "connection_id": "abc" }
        """.data(using: .utf8)!

        let point = RTDSCryptoPriceMapper.point(from: json, exchangeSymbol: "btc/usd")

        XCTAssertEqual(point?.price, Decimal(62464.5))
        XCTAssertEqual(point?.date, Date(timeIntervalSince1970: 1_710_000_123.456))
    }

    /// A frame for a different asset must be ignored (defense in depth even though the
    /// subscription is server-side filtered by symbol).
    func test_mismatchedSymbol_returnsNil() {
        let json = """
        { "topic": "crypto_prices_chainlink", "type": "update", "timestamp": 1,
          "payload": { "symbol": "eth/usd", "timestamp": 1, "value": 3400 }, "connection_id": "x" }
        """.data(using: .utf8)!

        XCTAssertNil(RTDSCryptoPriceMapper.point(from: json, exchangeSymbol: "btc/usd"))
    }

    /// Non-price frames (connection acks, empty keep-alive frames) must map to no point
    /// rather than crashing.
    func test_nonPriceFrame_returnsNil() {
        let ack = """
        { "topic": "connection", "type": "connected", "timestamp": 1, "connection_id": "x" }
        """.data(using: .utf8)!

        XCTAssertNil(RTDSCryptoPriceMapper.point(from: ack, exchangeSymbol: "btc/usd"))
        XCTAssertNil(RTDSCryptoPriceMapper.point(from: Data("not json".utf8), exchangeSymbol: "btc/usd"))
    }

    /// The app carries plain asset symbols ("BTC", "ETH", …); the chainlink topic keys on
    /// lowercase `"<coin>/usd"` pairs. The mapper must translate, and be idempotent if the
    /// value is already a pair.
    func test_exchangeSymbol_mapsAssetToChainlinkPair() {
        XCTAssertEqual(RTDSCryptoPriceMapper.exchangeSymbol(for: "BTC"), "btc/usd")
        XCTAssertEqual(RTDSCryptoPriceMapper.exchangeSymbol(for: "eth"), "eth/usd")
        XCTAssertEqual(RTDSCryptoPriceMapper.exchangeSymbol(for: "SOL"), "sol/usd")
        XCTAssertEqual(RTDSCryptoPriceMapper.exchangeSymbol(for: "btc/usd"), "btc/usd")
    }

    /// The subscription message must carry `action: "subscribe"` (without it the RTDS server
    /// silently streams nothing — verified against the live server) and target the chainlink
    /// topic. It intentionally does **not** server-filter by symbol: the chainlink topic's
    /// server-side symbol filter was found unreliable against the live feed, so we subscribe
    /// to all symbols and filter client-side in `point(from:exchangeSymbol:)`.
    func test_subscribeMessage_carriesActionAndChainlinkTopic() throws {
        let data = RTDSCryptoPriceMapper.subscribeMessage()
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(root["action"] as? String, "subscribe")
        let subs = try XCTUnwrap(root["subscriptions"] as? [[String: Any]])
        XCTAssertEqual(subs.first?["topic"] as? String, "crypto_prices_chainlink")
    }

    func test_twapSubscriptionRequestsReplayAndDecodesMatchingPastTicks() throws {
        let topic = "crypto_prices_twap_sixty"
        let subscription = RTDSCryptoPriceMapper.subscribeMessage(topic: topic, exchangeSymbol: "btc/usd")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: subscription) as? [String: Any])
        let first = try XCTUnwrap((root["subscriptions"] as? [[String: String]])?.first)
        XCTAssertEqual(first["topic"], topic)
        XCTAssertEqual(first["type"], "*")
        let filter = try XCTUnwrap(first["filters"])
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: Data(filter.utf8)), ["symbol": "btc/usd"])

        let replay = Data("""
        { "topic": "crypto_prices_twap_sixty", "type": "subscribe", "payload": { "symbol": "btc/usd", "data": [
          { "timestamp": 1795306976000, "value": 60198.25 }, { "timestamp": 1795306977000, "value": 60198.5 }
        ] } }
        """.utf8)
        let points = RTDSCryptoPriceMapper.history(from: replay, exchangeSymbol: "btc/usd", topic: topic)
        XCTAssertEqual(points?.map(\.date), [Date(timeIntervalSince1970: 1_795_306_976), Date(timeIntervalSince1970: 1_795_306_977)])
        XCTAssertEqual(points?.map(\.price), [60198.25, 60198.5])
        XCTAssertNil(RTDSCryptoPriceMapper.history(from: replay, exchangeSymbol: "eth/usd", topic: topic))
    }

    func testTwapFiltersUseUnescapedSymbolTextForLiveRouting() throws {
        for topic in ["crypto_prices_twap_thirty", "crypto_prices_twap_sixty"] {
            for symbol in ["BTC", "ETH", "SOL", "XRP"] {
                let pair = RTDSCryptoPriceMapper.exchangeSymbol(for: symbol, topic: topic)
                let data = RTDSCryptoPriceMapper.subscribeMessage(topic: topic, exchangeSymbol: pair)
                let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let subscription = try XCTUnwrap((root["subscriptions"] as? [[String: String]])?.first)
                XCTAssertEqual(subscription["filters"], "{\"symbol\":\"\(pair)\"}", "\(topic) \(symbol)")
            }
        }
    }

    func testBinanceSymbolAndSubscriptionStaySeparateFromOraclePairs() throws {
        XCTAssertEqual(RTDSCryptoPriceMapper.exchangeSymbol(for: "BTC", topic: "crypto_prices"), "BTCUSDT")
        XCTAssertEqual(RTDSCryptoPriceMapper.exchangeSymbol(for: "btc/usdt", topic: "crypto_prices"), "BTCUSDT")
        let data = RTDSCryptoPriceMapper.subscribeMessage(topic: "crypto_prices", exchangeSymbol: "BTCUSDT")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let first = try XCTUnwrap((root["subscriptions"] as? [[String: String]])?.first)
        XCTAssertEqual(first["filters"], "btcusdt")
        XCTAssertEqual(first["type"], "update")
        let frame = Data(#"{"topic":"crypto_prices","type":"update","payload":{"symbol":"btcusdt","timestamp":1000000,"value":100}}"#.utf8)
        XCTAssertEqual(RTDSCryptoPriceMapper.point(from: frame, exchangeSymbol: "BTCUSDT", topic: "crypto_prices")?.price, 100)
        XCTAssertNil(RTDSCryptoPriceMapper.point(from: frame, exchangeSymbol: "BTCUSDT", topic: "crypto_prices_chainlink"))
    }

}
