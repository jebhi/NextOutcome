import XCTest
@testable import MarketsPresentation

final class CryptoAssetVisualPresentationTests: XCTestCase {
    func test_shortcutLabelsAndSymbolsAreDefinedForEveryAsset() {
        let expected: [(CryptoAsset, String, String)] = [
            (.bitcoin, "Bitcoin", "bitcoinsign.circle.fill"),
            (.ethereum, "ETH", "diamond.fill"),
            (.solana, "SOL", "sun.max.fill"),
            (.xrp, "XRP", "arrow.triangle.2.circlepath")
        ]

        for (asset, title, systemImage) in expected {
            XCTAssertEqual(asset.title, title)
            XCTAssertEqual(asset.systemImage, systemImage)
        }
    }
}
