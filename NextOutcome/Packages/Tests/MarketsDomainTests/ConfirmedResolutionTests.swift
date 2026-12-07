import XCTest
import MarketsDomain

final class ConfirmedResolutionTests: XCTestCase {
    private func market(status: String?, price: Decimal, closed: Bool = true) -> Market {
        .init(id: "m", question: "Test", slug: "test", outcomes: [.init(id: "up", title: "Up", price: price), .init(id: "down", title: "Down", price: 1 - price)],
              volume: 0, liquidity: 0, endDate: nil, isResolved: closed, imageURL: nil, resolutionStatus: status)
    }
    func testClosedButUnconfirmedMarketDoesNotAnnounceTheHighestPriceAsWinner() {
        XCTAssertNil(market(status: nil, price: 0.6).confirmedWinningOutcome)
        XCTAssertNil(market(status: "proposed", price: 1).confirmedWinningOutcome)
    }
    func testConfirmedResolutionRequiresOneFinalOutcome() {
        XCTAssertEqual(market(status: "resolved", price: 1).confirmedWinningOutcome?.id, "up")
        XCTAssertEqual(market(status: "resolved", price: 0).confirmedWinningOutcome?.id, "down")
        XCTAssertNil(market(status: "resolved", price: 0.5).confirmedWinningOutcome)
        XCTAssertNil(market(status: "resolved", price: 1, closed: false).confirmedWinningOutcome)
    }
}
