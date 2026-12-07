import XCTest
import MarketsDomain
@testable import MarketsPresentation

final class PerpetualSearchTests: XCTestCase {
    func testMatchesSymbolNameChineseAndFullWidthInput() {
        for query in ["BTC", "btc/usd", " Bitcoin ", "比特币", "ＢＴＣ", "比特币 BTC"] {
            XCTAssertTrue(PerpetualAssetIdentity.matches("BTC-USDC", query: query), query)
        }
        XCTAssertTrue(PerpetualAssetIdentity.matches("TSLA", query: "特斯拉"))
        XCTAssertTrue(PerpetualAssetIdentity.matches("US100", query: "纳指"))
        XCTAssertTrue(PerpetualAssetIdentity.matches("USA500", query: "S&P 500"))
        XCTAssertFalse(PerpetualAssetIdentity.matches("ETH", query: "比特币"))
    }

    func testMissingOrPunctuationOnlyQueryDoesNotMatchEverything() {
        XCTAssertTrue(PerpetualAssetIdentity.matches("BTC", query: "  "))
        XCTAssertFalse(PerpetualAssetIdentity.matches("BTC", query: "???"))
    }

    func testSortingDoesNotRemoveADecliningSearchMatch() {
        let btc = market(1, "BTC", change: -0.01)
        let eth = market(2, "ETH", change: 0.02)
        XCTAssertEqual(PerpetualBrowsePolicy.sorted([btc, eth], by: .gainers).map(\.id), [2, 1])
        XCTAssertEqual(PerpetualBrowsePolicy.ranking([btc, eth], by: .gainers).map(\.id), [2])
        let matches = [btc, eth].filter { PerpetualAssetIdentity.matches($0.symbol, query: "比特币") }
        XCTAssertEqual(PerpetualBrowsePolicy.sorted(matches, by: .gainers).map(\.id), [1])
    }

    private func market(_ id: Int, _ symbol: String, change: Decimal) -> PerpetualMarket {
        .init(id: id, symbol: symbol, category: "crypto", markPrice: 1, indexPrice: 1, change24h: change,
              volume24h: 1, fundingRate: nil, fundingInterval: "8h", openInterest: nil, updatedAt: nil)
    }
}
