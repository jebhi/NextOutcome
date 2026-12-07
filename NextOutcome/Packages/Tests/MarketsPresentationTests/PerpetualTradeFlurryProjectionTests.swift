import XCTest
import DesignSystem
import MarketsDomain
@testable import MarketsPresentation

final class PerpetualTradeFlurryProjectionTests: XCTestCase {
    private func trade(_ id: Int64, price: String, quantity: String, isBuy: Bool? = true) -> PerpetualExecutedTrade {
        PerpetualExecutedTrade(
            id: id,
            instrumentID: 6,
            price: Decimal(string: price)!,
            quantity: Decimal(string: quantity)!,
            timestamp: Date(timeIntervalSince1970: 1_800_000_000),
            isBuy: isBuy
        )
    }

    func testFiltersTradesBelowOneDollarOfExecutedNotional() {
        XCTAssertNil(PerpetualTradeFlurryProjection.event(for: trade(1, price: "0.999", quantity: "1"), instrumentID: 6))
        XCTAssertNil(PerpetualTradeFlurryProjection.event(for: trade(2, price: "100", quantity: "0.009"), instrumentID: 6))
    }

    func testProjectsOnlyKnownBuyExecutionsFromTheRequestedInstrument() throws {
        let knownSide = try XCTUnwrap(PerpetualTradeFlurryProjection.event(
            for: trade(3, price: "0.5", quantity: "2", isBuy: true),
            instrumentID: 6
        ))
        XCTAssertEqual(knownSide.id, "3")
        XCTAssertEqual(knownSide.amountUSD, 1)
        XCTAssertEqual(knownSide.formattedAmount, "$1")
        XCTAssertTrue(knownSide.isBuy)
        XCTAssertTrue(knownSide.sideIsKnown)

        XCTAssertNil(PerpetualTradeFlurryProjection.event(
            for: trade(4, price: "2", quantity: "1", isBuy: false),
            instrumentID: 6
        ))
        XCTAssertNil(PerpetualTradeFlurryProjection.event(
            for: trade(5, price: "2", quantity: "1", isBuy: nil),
            instrumentID: 6
        ))
        XCTAssertNil(PerpetualTradeFlurryProjection.event(
            for: trade(6, price: "2", quantity: "1", isBuy: true),
            instrumentID: 9
        ))
    }

    func testFreshnessAndEmptySnapshotsUseTheNativeTextTimelinePolicy() throws {
        let now = 1_800_000_000.0
        let fresh = try XCTUnwrap(PerpetualTradeFlurryProjection.event(
            for: trade(7, price: "5", quantity: "2", isBuy: true),
            instrumentID: 6
        ))
        let staleTrade = PerpetualExecutedTrade(
            id: 8,
            instrumentID: 6,
            price: Decimal(5),
            quantity: Decimal(2),
            timestamp: Date(timeIntervalSince1970: now - 16),
            isBuy: true
        )
        let stale = try XCTUnwrap(PerpetualTradeFlurryProjection.event(for: staleTrade, instrumentID: 6))
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        let context = "perps-trades:6:Realtime:Line"

        timeline.ingest([], contextID: context, at: 100, referenceTime: now, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
        timeline.ingest([stale], contextID: context, at: 100.1, referenceTime: now, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
        timeline.ingest([fresh], contextID: context, at: 100.2, referenceTime: now, isActive: true)
        XCTAssertTrue(timeline.hasEntries)
    }

    func testChangingChartContextClearsQueuedTextEntries() throws {
        let event = try XCTUnwrap(PerpetualTradeFlurryProjection.event(
            for: trade(9, price: "5", quantity: "2", isBuy: true),
            instrumentID: 6
        ))
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)

        timeline.ingest([event], contextID: "perps-trades:6:Realtime:Line", at: 100,
                        referenceTime: 1_800_000_000, isActive: true)
        XCTAssertTrue(timeline.hasEntries)
        timeline.ingest([], contextID: "perps-trades:6:1H:Candles", at: 100.1,
                        referenceTime: 1_800_000_000, isActive: true)
        XCTAssertFalse(timeline.hasEntries)
    }

    func testStableExecutionIDPreventsReplay() throws {
        let event = try XCTUnwrap(PerpetualTradeFlurryProjection.event(
            for: trade(10, price: "5", quantity: "2", isBuy: true),
            instrumentID: 6
        ))
        var timeline = RealtimeTradeFlurryTimeline(style: .text, showsRecentSnapshot: true)
        let context = "perps-trades:6:Realtime:Line"

        timeline.ingest([event], contextID: context, at: 100,
                        referenceTime: 1_800_000_000, isActive: true)
        let initialEntryCount = timeline.layers(at: 100.1).count
        timeline.ingest([event], contextID: context, at: 100.2,
                        referenceTime: 1_800_000_000, isActive: true)

        XCTAssertEqual(initialEntryCount, 1)
        XCTAssertEqual(timeline.layers(at: 100.3).count, 1)
    }
}
