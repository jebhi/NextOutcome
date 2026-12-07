import XCTest
import OrderbookDomain
@testable import OrderbookData

final class MarketSocketRoutingTests: XCTestCase {
    func testBatchedChangesCannotCrossContaminateTwoBooks() {
        let data = Data(#"{"event_type":"price_change","price_changes":[{"asset_id":"a","price":"0.41","size":"5","side":"BUY"},{"asset_id":"b","price":"0.62","size":"7","side":"SELL"},{"asset_id":"a","price":"0.42","size":"0","side":"BUY"}]}"#.utf8)
        let events = MarketSocket.decode(data)
        XCTAssertEqual(events.count, 2)
        var books = ["a": OrderBook(assetID: "a"), "b": OrderBook(assetID: "b")]
        for (asset, event) in events { books[asset] = OrderBookReducer.reduce(books[asset]!, event) }
        XCTAssertEqual(books["a"]?.bids, [.init(price: Decimal(string: "0.41")!, size: 5)])
        XCTAssertTrue(books["a"]!.asks.isEmpty)
        XCTAssertEqual(books["b"]?.asks, [.init(price: Decimal(string: "0.62")!, size: 7)])
        XCTAssertTrue(books["b"]!.bids.isEmpty)
    }
    func testLegacyArrayFramesStillRouteByAsset() {
        let data = Data(#"[{"event_type":"book","asset_id":"a","bids":[{"price":"0.4","size":"10"}],"asks":[{"price":"0.5","size":"10"}]},{"event_type":"last_trade_price","asset_id":"b","price":"0.7"}]"#.utf8)
        let events = MarketSocket.decode(data)
        XCTAssertEqual(events.map(\.0), ["a", "b"])
        let a = OrderBookReducer.reduce(OrderBook(assetID: "a"), events[0].1)
        XCTAssertEqual(a.displayProbability, Decimal(string: "0.45"))
    }
    func testHeartbeatAndMalformedChangesDoNotCreateQuotes() {
        XCTAssertTrue(MarketSocket.decode(Data("PONG".utf8)).isEmpty)
        let data = Data(#"{"event_type":"price_change","price_changes":[{"asset_id":"a","price":"bad","size":"1","side":"BUY"},{"asset_id":"b","price":"0.3","size":"2","side":"UNKNOWN"}]}"#.utf8)
        XCTAssertTrue(MarketSocket.decode(data).isEmpty)
    }

    func testOnlyCompleteLastTradeFramesCarryExecutionDetails() throws {
        let data = Data(#"[{"event_type":"last_trade_price","asset_id":"down","timestamp":"1800000000123","transaction_hash":"0xF1","price":"0.62","size":"20","side":"BUY"},{"event_type":"last_trade_price","asset_id":"up","timestamp":1800000000222,"price":"0.38","size":"7","side":"SELL"},{"event_type":"last_trade_price","asset_id":"down","timestamp":1800000000300,"price":"0.61","size":"10"},{"event_type":"price_change","asset_id":"down","price":"0.6","size":"500","side":"BUY"}]"#.utf8)
        let routed = MarketSocket.decode(data)
        let fills = routed.compactMap { _, event -> RecentTrade? in
            guard case let .lastTrade(_, fill) = event else { return nil }
            return fill
        }
        XCTAssertEqual(fills.map(\.side), [.buy, .sell])
        XCTAssertEqual(fills.map(\.assetID), ["down", "up"])
        XCTAssertEqual(fills[0].transactionHash, "0xf1")
        XCTAssertEqual(fills[0].timestamp.timeIntervalSince1970, 1_800_000_000.123, accuracy: 0.001)
        XCTAssertEqual(fills[0].amountUSD, Decimal(string: "12.4"))
        guard case let .lastTrade(price, fill) = routed[2].1 else { return XCTFail("Missing last price") }
        XCTAssertEqual(price, Decimal(string: "0.61"))
        XCTAssertNil(fill)
    }
}
