import XCTest
import Foundation
import OrderbookDomain
import DesignSystem
@testable import OrderbookPresentation

final class CryptoTradeFlurryProjectionTests: XCTestCase {
    func testFilledNotionalIsPriceTimesSharesNotShareCount() {
        let trade = RecentTrade(id: "t", side: .buy, price: 0.4, size: 25, outcome: "Up", timestamp: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(trade.amountUSD, 10)
        let events = CryptoTradeFlurryProjection.events([trade])
        XCTAssertEqual(events.first?.amountUSD, 10)
        XCTAssertEqual(events.first?.timestamp, 1000)
    }
    func testInvalidOrUnconfirmedTradeDoesNotBecomeAnAmount() {
        let invalid = RecentTrade(id: "invalid", side: .sell, price: .nan, size: 25, outcome: "Down", timestamp: Date(timeIntervalSince1970: 1000))
        let unknownTime = RecentTrade(id: "unknown", side: .buy, price: 0.5, size: 25, outcome: "Up", timestamp: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(CryptoTradeFlurryProjection.events([invalid, unknownTime]).isEmpty)
    }

    func testTextUsesReferenceIntegerUSDWhilePreservingExecutedNotional() {
        let trades = [Decimal(string: "0.5")!, Decimal(string: "10.6")!, Decimal(string: "1234")!].enumerated().map {
            RecentTrade(id: String($0.offset), side: .buy, price: 1, size: $0.element,
                        outcome: "Up", timestamp: Date(timeIntervalSince1970: 1000))
        }
        let projected = CryptoTradeFlurryProjection.events(trades, locale: Locale(identifier: "zh_CN"), style: .text)
        XCTAssertEqual(projected.map(\.formattedAmount), ["$0", "$11", "$1,234"])
        XCTAssertEqual(projected.map(\.amountUSD), [0.5, 10.6, 1234])
        XCTAssertEqual(projected.map(\.id), ["0", "1", "2"])
    }

    func testTextProjectionIncludesBuysOnlyAndUsesSharedBuyLabelFormatter() {
        let trades = [
            RecentTrade(id: "buy", side: .buy, price: 0.4, size: 25, outcome: "Up",
                        timestamp: Date(timeIntervalSince1970: 1000)),
            RecentTrade(id: "sell", side: .sell, price: 0.4, size: 25, outcome: "Down",
                        timestamp: Date(timeIntervalSince1970: 1001))
        ]

        let events = CryptoTradeFlurryProjection.events(trades, style: .text)

        XCTAssertEqual(events.map(\.id), ["buy"])
        XCTAssertEqual(events.first?.formattedAmount, RealtimeTradeFlurryEvent.buyAmountText(10))
    }

    func testPillProjectionRetainsBuyAndSellEventsForExistingCallers() {
        let trades = [
            RecentTrade(id: "buy", side: .buy, price: 0.4, size: 25, outcome: "Up",
                        timestamp: Date(timeIntervalSince1970: 1000)),
            RecentTrade(id: "sell", side: .sell, price: 0.5, size: 20, outcome: "Down",
                        timestamp: Date(timeIntervalSince1970: 1001))
        ]

        let events = CryptoTradeFlurryProjection.events(trades)

        XCTAssertEqual(events.map(\.id), ["buy", "sell"])
        XCTAssertEqual(events.map(\.isBuy), [true, false])
    }
}
