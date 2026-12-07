import XCTest
import Foundation
import Observation
import MarketsDomain
@testable import MarketsPresentation

private final class PerpetualObservationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var changed: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

final class PerpetualInstrumentPresentationTests: XCTestCase {
    private func market(_ id: Int, mark: Decimal = 100, rate: Decimal = 0,
                        time: TimeInterval = 1000, symbol: String = "BTC", volume: Decimal = 1) -> PerpetualMarket {
        .init(id: id, symbol: symbol, category: "crypto", markPrice: mark, indexPrice: mark,
              change24h: rate, volume24h: volume, fundingRate: 0.001, fundingInterval: "8h",
              openInterest: 10, updatedAt: Date(timeIntervalSince1970: time),
              logoLightURL: URL(string: "https://example.com/\(id).png"), maxLeverage: 50,
              priceDecimals: 2, listedAt: Date(timeIntervalSince1970: 10))
    }
    private func quote(_ id: Int, mark: Decimal?, time: TimeInterval,
                       index: Decimal? = nil, funding: Decimal? = nil) -> PerpetualQuote {
        .init(instrumentID: id, markPrice: mark, indexPrice: index, fundingRate: funding,
              openInterest: nil, timestamp: Date(timeIntervalSince1970: time))
    }

    func testInstrumentIdentityAndUnaffectedLeafSurviveCatalogueRefreshAndOtherQuotes() throws {
        let page = PerpetualBrowsePresentation()
        let catalogue = [market(1), market(2, symbol: "ETH")]
        page.replaceCatalogue(catalogue)
        let first = try XCTUnwrap(page.instrument(1)), second = try XCTUnwrap(page.instrument(2))
        let originalIdentity = second.identity, originalValues = second.values
        let flag = PerpetualObservationFlag()
        withObservationTracking { _ = second.identity; _ = second.values; _ = second.preview } onChange: { flag.set() }
        page.apply([quote(1, mark: 105, time: 1001)])
        XCTAssertFalse(flag.changed)
        XCTAssertEqual(second.identity, originalIdentity)
        XCTAssertEqual(second.values, originalValues)
        page.replaceCatalogue(catalogue)
        XCTAssertTrue(page.instrument(1) === first)
        XCTAssertTrue(page.instrument(2) === second)
        XCTAssertEqual(first.market.markPrice, 105)
        XCTAssertEqual(first.identity.name, "Bitcoin")
        XCTAssertEqual(first.market.maxLeverage, 50)
        XCTAssertEqual(first.market.priceDecimals, 2)
        XCTAssertEqual(first.market.logoLightURL, catalogue[0].logoLightURL)
    }

    func testTimestampOnlyQuotesSuppressValuesPreviewAndPageObservation() throws {
        let page = PerpetualBrowsePresentation()
        page.replaceCatalogue([market(1)])
        let item = try XCTUnwrap(page.instrument(1))
        let flag = PerpetualObservationFlag(), pageFlag = PerpetualObservationFlag()
        let values = item.values, preview = item.preview
        withObservationTracking { _ = item.values; _ = item.preview } onChange: { flag.set() }
        withObservationTracking { _ = page.orders; _ = page.instruments } onChange: { pageFlag.set() }
        page.apply([quote(1, mark: 100, time: 1010)])
        XCTAssertEqual(item.values, values)
        XCTAssertEqual(item.preview, preview)
        XCTAssertFalse(flag.changed)
        XCTAssertFalse(pageFlag.changed)
        XCTAssertEqual(item.market.updatedAt, Date(timeIntervalSince1970: 1010))
    }

    func testRepricesEveryMarkAgainstGenuineRESTDayOpenAndKeepsPartialFields() {
        let item = PerpetualInstrumentPresentation(market(1, mark: 110, rate: 0.1))
        item.apply(quote(1, mark: 120, time: 1001, index: 119))
        XCTAssertEqual(item.market.change24h, 0.2)
        item.apply(quote(1, mark: 130, time: 1002))
        XCTAssertEqual(item.market.change24h, 0.3)
        XCTAssertEqual(item.market.indexPrice, 119)
        let preview = item.preview
        item.apply(quote(1, mark: nil, time: 1003, funding: 0.002))
        XCTAssertEqual(item.market.markPrice, 130)
        XCTAssertEqual(item.market.indexPrice, 119)
        XCTAssertEqual(item.market.change24h, 0.3)
        XCTAssertEqual(item.market.fundingRate, 0.002)
        XCTAssertEqual(item.preview, preview) // Funding time isn't an invented mark.
        XCTAssertFalse(item.apply(quote(1, mark: 5, time: 999)))
        XCTAssertEqual(item.market.markPrice, 130)
        XCTAssertEqual(item.preview, preview)
        XCTAssertFalse(item.apply(quote(2, mark: 999, time: 2000)))
    }

    func testFreshRESTBaselineWinsOlderQuoteAndOlderRESTCannotReplaceIt() {
        let item = PerpetualInstrumentPresentation(market(1, mark: 110, rate: 0.1))
        item.apply(quote(1, mark: 120, time: 1001))
        item.updateBaseline(market(1, mark: 140, rate: 0.4, time: 1010))
        XCTAssertEqual(item.market.markPrice, 140)
        XCTAssertEqual(item.market.change24h, 0.4)
        XCTAssertFalse(item.updateBaseline(market(1, mark: 3, rate: -0.97, time: 1005)))
        item.apply(quote(1, mark: 150, time: 1011))
        XCTAssertEqual(item.market.change24h, 0.5)
        XCTAssertEqual(item.preview.samples.last?.value, 150)
    }

    func testRankingsAndPriceSortUseCurrentRepricedMarketsNotREST() {
        let page = PerpetualBrowsePresentation()
        page.replaceCatalogue([market(1, mark: 110, rate: 0.1), market(2, mark: 105, rate: 0.05, symbol: "ETH")])
        XCTAssertEqual(page.orders.gainers, [1, 2])
        page.apply([quote(1, mark: 90, time: 1001), quote(2, mark: 120, time: 1001)])
        XCTAssertEqual(page.orders.gainers, [2])
        XCTAssertEqual(page.orders.losers, [1])
        XCTAssertEqual(page.orders.sorted[.price], [2, 1])
        XCTAssertEqual(page.orders.sorted[.gainers], [2, 1])
        XCTAssertEqual(page.orders.sorted[.losers], [1, 2])
    }

    func testDraggingAndDecelerationFreezeOnlyOrderThenApplyLatestPendingRank() throws {
        let page = PerpetualBrowsePresentation()
        page.replaceCatalogue([market(1, mark: 110, rate: 0.1), market(2, mark: 105, rate: 0.05, symbol: "ETH")])
        let oldOrders = page.orders
        let item = try XCTUnwrap(page.instrument(1))
        page.setScrolling(true) // tracking/interacting/decelerating share this lease.
        page.apply([quote(1, mark: 90, time: 1001), quote(2, mark: 120, time: 1001)])
        XCTAssertEqual(page.orders, oldOrders)
        XCTAssertEqual(item.market.markPrice, 90)
        XCTAssertEqual(item.values.direction, -1)
        XCTAssertEqual(item.preview.samples.last?.value, 90)
        page.setScrolling(true) // drag -> deceleration must not flush.
        page.apply([quote(1, mark: 160, time: 1002), quote(2, mark: 95, time: 1002)])
        XCTAssertEqual(page.orders, oldOrders)
        XCTAssertEqual(item.market.markPrice, 160)
        page.setScrolling(false)
        XCTAssertEqual(page.orders.gainers, [1])
        XCTAssertEqual(page.orders.losers, [2])
        XCTAssertEqual(page.orders.sorted[.price], [1, 2])
        XCTAssertEqual(page.orders, PerpetualBrowsePolicy.orders(page.currentMarkets, now: .now))
    }

    func testQuotesBeforeCatalogueRetainActualMarkTimeAndRejectOlderPartialRecovery() throws {
        let page = PerpetualBrowsePresentation()
        page.apply([quote(1, mark: 130, time: 1002), quote(1, mark: nil, time: 1003, funding: 0.002)])
        page.apply([quote(1, mark: 5, time: 1001)])
        page.replaceCatalogue([market(1, mark: 110, rate: 0.1)])
        let item = try XCTUnwrap(page.instrument(1))
        XCTAssertEqual(item.market.markPrice, 130)
        XCTAssertEqual(item.market.change24h, 0.3)
        XCTAssertEqual(item.market.fundingRate, 0.002)
        XCTAssertEqual(item.preview.samples.last?.timestamp, 1002)
        XCTAssertEqual(item.preview.samples.last?.value, 130)
    }

    func testPartialRESTMarkUsesExistingDayOpenInsteadOfRebasingOnOldRate() {
        let item = PerpetualInstrumentPresentation(market(1, mark: 110, rate: 0.1))
        item.updateBaseline(.init(id: 1, symbol: "BTC", category: "crypto", markPrice: 120,
            indexPrice: nil, change24h: nil, volume24h: nil, fundingRate: nil,
            fundingInterval: "8h", openInterest: nil, updatedAt: Date(timeIntervalSince1970: 1001)))
        XCTAssertEqual(item.market.change24h, 0.2)
        item.apply(quote(1, mark: 130, time: 1002))
        XCTAssertEqual(item.market.change24h, 0.3)
        XCTAssertEqual(item.market.indexPrice, 110)
    }

    func testAllRootPageSceneUncoveredGatesAndIndependentDiscoverPreviewGate() {
        var eligible = PerpetualBrowsePolicy.Eligibility(rootActive: true, rootUncovered: true,
            pageVisible: true, sceneActive: true, discover: true, searching: false)
        XCTAssertTrue(eligible.browseActive)
        XCTAssertTrue(eligible.previewActive)
        for key: WritableKeyPath<PerpetualBrowsePolicy.Eligibility, Bool> in [\.rootActive, \.rootUncovered, \.pageVisible, \.sceneActive] {
            var disabled = eligible; disabled[keyPath: key] = false
            XCTAssertFalse(disabled.browseActive)
            XCTAssertFalse(disabled.previewActive)
        }
        eligible.discover = false
        XCTAssertTrue(eligible.browseActive)
        XCTAssertFalse(eligible.previewActive)
        eligible.discover = true; eligible.searching = true
        XCTAssertTrue(eligible.browseActive)
        XCTAssertFalse(eligible.previewActive)
    }
}
