import XCTest
import MarketsDomain
@testable import MarketsData

final class PerpetualSocketMapperTests: XCTestCase {
    func testCapturedTickerUsesOfficialShortFieldsAndServerTimestamp() throws {
        let frame = try XCTUnwrap(PerpetualSocketMapper.decode(Data(#"{"ch":"tickers::6","data":{"iid":6,"mark":"57892.6","idx":"57892.44375","last":"57895","mid":"57859","fr":"0.0000125","oi":"148.02659","nxf":1795244400000},"ets":1795243969800,"sq":118562115251,"ts":1795243969801}"#.utf8)))
        XCTAssertEqual(frame.sequence, 118562115251)
        let quote = try XCTUnwrap(frame.ticker)
        XCTAssertEqual(quote.instrumentID, 6)
        XCTAssertEqual(quote.markPrice, Decimal(string: "57892.6"))
        XCTAssertEqual(quote.indexPrice, Decimal(string: "57892.44375"))
        XCTAssertEqual(quote.fundingRate, Decimal(string: "0.0000125"))
        XCTAssertEqual(quote.timestamp?.timeIntervalSince1970 ?? 0, 1795243969.8, accuracy: 0.001)
    }
    func testCapturedTradesKeep64BitIdentityAndExcludeSettlementTicks() throws {
        let frame = try XCTUnwrap(PerpetualSocketMapper.decode(Data(#"{"ch":"trades::6","data":[{"iid":6,"p":"57633","qty":"0.00167","tid":9007199254741117,"ts":1795244003158,"settlement":false},{"iid":6,"p":"57634","qty":"0.001","tid":9007199254741118,"ts":1795244003159,"settlement":true}],"sq":9007199254741119}"#.utf8)))
        XCTAssertEqual(frame.sequence, 9007199254741119)
        XCTAssertEqual(frame.trades.count, 1)
        XCTAssertEqual(frame.trades.first?.id, 9007199254741117)
        XCTAssertEqual(frame.trades.first?.price, Decimal(57633))
        XCTAssertEqual(frame.trades.first?.quantity, Decimal(string: "0.00167"))
    }
    func testAckOrMalformedFrameDoesNotInventLiveMarketData() {
        XCTAssertNil(PerpetualSocketMapper.decode(Data(#"{"id":2,"data":[{"status":"ok"}]}"#.utf8)))
        XCTAssertNil(PerpetualSocketMapper.decode(Data(#"{"ch":"tickers::6","data":{"iid":6,"mark":"NaN"},"ets":1795244003158}"#.utf8)))
        XCTAssertNil(PerpetualSocketMapper.decode(Data("not json".utf8)))
    }
    func testSubscriptionMatchesOfficialPublicRequest() throws {
        let data = PerpetualSocketMapper.subscription(["tickers::6", "trades::6"], subscribe: true)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["id"] as? Int, 2)
        XCTAssertEqual(object["req"] as? String, "sub")
        XCTAssertEqual(object["chs"] as? [String], ["tickers::6", "trades::6"])
    }
    func testTradeBucketsUseActualOHLCAndKeepCloseWhenLateTradeArrives() {
        func trade(_ id: Int64, _ time: Double, _ price: Decimal, _ quantity: Decimal) -> PerpetualPublicTrade {
            .init(id: id, instrumentID: 6, price: price, quantity: quantity, date: Date(timeIntervalSince1970: time))
        }
        var bucket = PerpetualTradeBucket(trade: trade(1, 121, 100, 2), interval: 60)
        bucket.append(trade(2, 122, 110, 3))
        bucket.append(trade(3, 120, 95, 1))
        XCTAssertEqual(bucket.candle.date, Date(timeIntervalSince1970: 120))
        XCTAssertEqual(bucket.candle.open, 95)
        XCTAssertEqual(bucket.candle.high, 110)
        XCTAssertEqual(bucket.candle.low, 95)
        XCTAssertEqual(bucket.candle.close, 110)
        XCTAssertEqual(bucket.candle.volume, 6)
    }
    func testTradeDirectionUsesExplicitSideAndKeepsMissingSideNeutral() throws {
        let rows: [[String: Any]] = [
            ["iid": 6, "tid": 1, "p": "100", "qty": "2", "ts": 1000, "buyside": true],
            ["iid": 6, "tid": 2, "p": "100", "qty": "2", "ts": 1001, "s": "sell"],
            ["iid": 6, "tid": 3, "p": "100", "qty": "2", "ts": 1002],
            ["iid": 6, "tid": 4, "p": "100", "qty": "2", "ts": 1003, "s": 1]
        ]
        let data = try JSONSerialization.data(withJSONObject: ["ch": "trades::6", "data": rows])
        let frame = try XCTUnwrap(PerpetualSocketMapper.decode(data))
        XCTAssertEqual(frame.trades.map(\.isBuy), [true, false, nil, nil])
    }

    func testCapturedExecutedTradesUseLongShortDirection() throws {
        let data = Data(#"{"ch":"trades::6","data":[{"iid":6,"p":"59776","qty":"0.0276","tid":5448292599291626,"ts":1795564364664,"settlement":false,"side":"long"},{"iid":6,"p":"59775","qty":"0.01666","tid":1344765365280197,"ts":1795564368635,"settlement":false,"side":"short"}]}"#.utf8)
        let frame = try XCTUnwrap(PerpetualSocketMapper.decode(data))
        XCTAssertEqual(frame.trades.map(\.isBuy), [true, false])
        XCTAssertEqual(frame.trades[0].price * frame.trades[0].quantity, Decimal(string: "1649.8176"))
        XCTAssertEqual(frame.trades[1].price * frame.trades[1].quantity, Decimal(string: "995.8515"))
    }

}
