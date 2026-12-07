import XCTest
import OrderbookDomain

final class DisplayProbabilityTests: XCTestCase {
    private func book(bid: String, ask: String, last: String? = nil) -> OrderBook {
        OrderBook(assetID: "a", bids: [.init(price: Decimal(string: bid)!, size: 1)],
                  asks: [.init(price: Decimal(string: ask)!, size: 1)],
                  lastTradePrice: last.flatMap { Decimal(string: $0) })
    }
    func testNarrowSpreadUsesMidpointInsteadOfLastTrade() {
        XCTAssertEqual(book(bid: "0.4", ask: "0.5", last: "0.8").displayProbability, Decimal(string: "0.45"))
    }
    func testWideSpreadUsesLastTradeAndDoesNotInventFiftyPercent() {
        XCTAssertEqual(book(bid: "0.1", ask: "0.9", last: "0.31").displayProbability, Decimal(string: "0.31"))
        XCTAssertNil(book(bid: "0.1", ask: "0.9").displayProbability)
        XCTAssertNil(OrderBook(assetID: "a").displayProbability)
    }
    func testCrossedBooksAndInvalidTradesAreRejected() {
        XCTAssertNil(book(bid: "0.7", ask: "0.2").displayProbability)
        XCTAssertNil(book(bid: "0.1", ask: "0.9", last: "1.5").displayProbability)
    }
}
