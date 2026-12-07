import XCTest
import Foundation
@testable import OrderbookData

final class RecentTradeIdentityTests: XCTestCase {
    private func dto(wallet: String = "wallet", side: String? = "BUY", price: Double = 0.4, size: Double = 25,
                     hash: String? = nil, asset: String? = nil, condition: String? = nil) throws -> TradeDTO {
        var fields: [String: Any] = ["proxyWallet": wallet, "price": price, "size": size, "timestamp": 1000, "outcome": "Up"]
        if let side { fields["side"] = side }
        if let hash { fields["transactionHash"] = hash }
        if let asset { fields["asset"] = asset }
        if let condition { fields["conditionId"] = condition }
        return try JSONDecoder().decode(TradeDTO.self, from: JSONSerialization.data(withJSONObject: fields))
    }
    func testIdentityDoesNotUseResponseIndex() throws {
        let a = try dto(wallet: "a")
        let b = try dto(wallet: "b")
        let first = OrderbookMapper.recentTrades(from: [a, b])
        let reversed = OrderbookMapper.recentTrades(from: [b, a])
        XCTAssertEqual(first[0].id, reversed[1].id)
        XCTAssertEqual(first[1].id, reversed[0].id)
        XCTAssertNotEqual(first[0].id, first[1].id)
    }
    func testDifferentFillsInSameTransactionHaveDistinctIdentity() throws {
        let trades = OrderbookMapper.recentTrades(from: [try dto(size: 25, hash: "tx"), try dto(size: 30, hash: "tx")])
        XCTAssertNotEqual(trades[0].id, trades[1].id)
    }

    func testTradeIdentityIncludesAssetAndConditionAndMapperPreservesRESTFields() throws {
        let first = OrderbookMapper.recentTrades(from: [try dto(hash: "tx", asset: "token-a", condition: "condition-a")]).first
        let second = OrderbookMapper.recentTrades(from: [try dto(hash: "tx", asset: "token-b", condition: "condition-b")]).first

        XCTAssertNotEqual(first?.id, second?.id)
        XCTAssertEqual(first?.assetID, "token-a")
        XCTAssertEqual(first?.transactionHash, "tx")
    }

    func testMissingOrInvalidSideIsNotSilentlyClassifiedAsBuy() throws {
        let missing = try dto(side: nil)
        let invalid = try dto(side: "UNKNOWN")
        let trades = OrderbookMapper.recentTrades(from: [missing, invalid])

        XCTAssertTrue(trades.isEmpty)
    }
}
