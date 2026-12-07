import XCTest
import OrderbookDomain
@testable import OrderbookPresentation

final class MarketBuyTradeBufferTests: XCTestCase {
    private let now = 1_800_000_000.0
    private let assets: Set<String> = ["yes", "no"]

    private func fill(_ id: String, _ offset: Double = 0, _ asset: String = "yes",
                      _ side: RecentTrade.Side = .buy, size: Decimal = 20, tx: String? = nil) -> RecentTrade {
        RecentTrade(id: id, side: side, price: Decimal(string: "0.6")!, size: size, outcome: "",
                    timestamp: Date(timeIntervalSince1970: now + offset), assetID: asset, transactionHash: tx)
    }

    func testBothOutcomesWorkWithoutAnInitialSnapshotOrQuote() {
        var buffer = MarketBuyTradeBuffer()
        let rows = [fill("buy-yes"), fill("buy-no", 0.05, "no"), fill("sell", 0, "yes", .sell),
                    fill("other-market", 0, "other"), fill("stale", -16), fill("future", 4)]
        buffer.ingest(rows, from: .socket, assets: assets, now: now)
        XCTAssertEqual(buffer.events.map(\.id), ["buy-yes", "buy-no"])
        XCTAssertEqual(buffer.events.map(\.formattedAmount), ["$12", "$12"])
        XCTAssertFalse(buffer.needsSnapshot(for: assets, at: now))
        XCTAssertTrue(buffer.needsSnapshot(for: assets, at: now + 6))
    }

    func testBootstrapAndSocketOverlapKeepDistinctFillsInSameTransaction() {
        var buffer = MarketBuyTradeBuffer()
        let snapshot = [fill("rest", 0, tx: "0xAb")]
        buffer.ingest(snapshot, from: .snapshot, assets: assets, now: now)
        let socket = [fill("ws", 0.1, tx: "0xab"), fill("different-leg", 0.1, size: 30, tx: "0xab")]
        buffer.ingest(socket, from: .socket, assets: assets, now: now + 1)
        buffer.ingest(socket, from: .socket, assets: assets, now: now + 1)
        buffer.ingest(snapshot, from: .snapshot, assets: assets, now: now + 1)
        XCTAssertEqual(buffer.events.map(\.id), ["rest", "different-leg"])
    }

    func testSnapshotFillsSilentAssetAndRecoversAfterSocketGap() {
        var buffer = MarketBuyTradeBuffer()
        buffer.ingest([fill("live")], from: .socket, assets: assets, now: now)
        buffer.ingest([fill("overlap", 0), fill("other-outcome", 1, "no")],
                      from: .snapshot, assets: assets, now: now + 1)
        let retry = [fill("overlap", 0), fill("during-gap", 5)]
        buffer.ingest(retry, from: .snapshot, assets: assets, now: now + 7)
        buffer.ingest(retry, from: .snapshot, assets: assets, now: now + 8)
        buffer.ingest([fill("hashless-echo", 5.1), fill("resumed", 6.3)], from: .socket,
                      assets: assets, now: now + 8)
        XCTAssertEqual(buffer.events.map(\.id), ["live", "other-outcome", "during-gap", "resumed"])
    }
}
