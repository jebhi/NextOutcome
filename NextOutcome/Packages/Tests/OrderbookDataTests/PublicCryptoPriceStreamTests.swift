import Foundation
import XCTest
import OrderbookDomain
@testable import OrderbookData

final class PublicCryptoPriceStreamTests: XCTestCase {
    func testParsesCoinbaseTickerWithFractionalSeconds() throws {
        let json = """
        {"type":"ticker","product_id":"BTC-USD","price":"43962.06","time":"2026-12-06T05:55:42.123456Z"}
        """
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        let point = PublicCryptoPriceStream.parseCoinbaseTicker(
            data: Data(json.utf8),
            expectedProductID: "BTC-USD",
            isoWithFrac: isoFrac,
            isoPlain: isoPlain
        )
        let unwrapped = try XCTUnwrap(point)
        XCTAssertEqual(unwrapped.price, Decimal(string: "43962.06"))
        XCTAssertEqual(unwrapped.date.timeIntervalSince1970, 1796536542.123, accuracy: 0.01)
    }

    func testIgnoresCoinbaseSubscriptionAckAndMismatchedProduct() {
        let ack = """
        {"type":"subscriptions","channels":[{"name":"ticker","product_ids":["BTC-USD"]}]}
        """
        let other = """
        {"type":"ticker","product_id":"ETH-USD","price":"1386.19","time":"2026-12-06T05:55:42Z"}
        """
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        XCTAssertNil(PublicCryptoPriceStream.parseCoinbaseTicker(
            data: Data(ack.utf8), expectedProductID: "BTC-USD", isoWithFrac: isoFrac, isoPlain: isoPlain
        ))
        XCTAssertNil(PublicCryptoPriceStream.parseCoinbaseTicker(
            data: Data(other.utf8), expectedProductID: "BTC-USD", isoWithFrac: isoFrac, isoPlain: isoPlain
        ))
    }

    func testParsesBinanceMiniTickerFrame() throws {
        let json = """
        {"e":"24hrMiniTicker","E":1796536543021,"s":"BTCUSDT","c":"44014.81000000"}
        """
        let point = PublicCryptoPriceStream.parseBinanceMiniTicker(
            data: Data(json.utf8),
            expectedPair: "btcusdt"
        )
        let unwrapped = try XCTUnwrap(point)
        XCTAssertEqual(unwrapped.price, Decimal(string: "44014.81"))
        XCTAssertEqual(unwrapped.date.timeIntervalSince1970, 1796536543.021, accuracy: 0.001)
    }

    func testPolymarketUSRequestBodyEncodesAssetAndBounds() {
        let data = PublicCryptoSpotPriceObserver.polymarketUSRequestBody(
            symbolLower: "eth",
            from: 1796536500,
            end: 1796536800
        )
        let ascii = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(ascii.contains("crypto:eth"))
    }

    func testParsesBinance1sKlinesChronologically() {
        let json = """
        [
          [1796536502000,"0.04870","0.04880","0.04860","0.04875","100"],
          [1796536500000,"0.04860","0.04870","0.04855","0.04868","120"]
        ]
        """
        let points = PublicCryptoSpotPriceObserver.parseBinance1sKlines(data: Data(json.utf8))
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].date.timeIntervalSince1970, 1796536500, accuracy: 0.001)
        XCTAssertEqual(points[0].price, Decimal(string: "0.04868"))
        XCTAssertEqual(points[1].date.timeIntervalSince1970, 1796536502, accuracy: 0.001)
        XCTAssertEqual(points[1].price, Decimal(string: "0.04875"))
    }
}
