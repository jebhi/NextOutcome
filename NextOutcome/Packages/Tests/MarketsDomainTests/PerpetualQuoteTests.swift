import XCTest
import MarketsDomain

final class PerpetualQuoteTests: XCTestCase {
    private var initial: PerpetualMarket {
        PerpetualMarket(id: 3, symbol: "BTC", category: "crypto", markPrice: 100, indexPrice: 99,
            change24h: 0, volume24h: 1000, fundingRate: nil, fundingInterval: "1h", openInterest: 50,
            updatedAt: Date(timeIntervalSince1970: 10))
    }
    private func quote(id: Int = 3, price: Decimal?, time: TimeInterval) -> PerpetualQuote {
        PerpetualQuote(instrumentID: id, markPrice: price, indexPrice: nil, fundingRate: nil, openInterest: nil, timestamp: Date(timeIntervalSince1970: time))
    }
    func testLiveMarkUpdatesDayChangeAndKeepsMarketMetadata() {
        let next = initial.repriced(quote(price: 110, time: 11))
        XCTAssertEqual(next.markPrice, 110); XCTAssertEqual(next.change24h, Decimal(string: "0.1"))
        XCTAssertEqual(next.symbol, "BTC"); XCTAssertEqual(next.volume24h, 1000); XCTAssertEqual(next.indexPrice, 99)
    }
    func testLateOrOtherAssetQuotesCannotReplaceCurrentPrice() {
        XCTAssertEqual(initial.repriced(quote(price: 80, time: 9)).markPrice, 100)
        XCTAssertEqual(initial.repriced(quote(id: 4, price: 80, time: 11)).markPrice, 100)
    }
    func testPartialTickerDoesNotErasePrice() {
        XCTAssertEqual(initial.repriced(quote(price: nil, time: 11)).markPrice, 100)
    }
}
