import XCTest
import MarketsDomain
import TradingDomain
@testable import MarketsPresentation

final class CryptoResolvedContextTests: XCTestCase {
    private func event(symbol: String? = "eth", start: Date? = Date(timeIntervalSince1970: 1000), end: Date? = Date(timeIntervalSince1970: 1300),
                       duration: TimeInterval? = 300, twap: Bool? = true, lookback: Int? = 60, series: String? = "eth-up-or-down-5m") -> Event {
        let config = symbol.map { CryptoMarketConfiguration(asset: $0, duration: duration, twapEnabled: twap, twapLookbackSeconds: lookback) }
        let market = Market(id: "m", question: "Test round", slug: "eth-updown-5m-1000",
                            outcomes: [.init(id: "down", title: "Down", price: 0.5), .init(id: "up", title: "Up", price: 0.5)],
                            volume: 1, liquidity: 1, endDate: end, isResolved: false, imageURL: nil,
                            resolutionSource: "https://data.chain.link/streams/eth-usd-twap-60s-streams", eventStartTime: start, cryptoMarketConfig: config)
        return Event(id: "e", title: "Test", slug: "unknown-round", markets: [market], volume: 1, imageURL: nil, recurrence: series, seriesID: "99")
    }
    func testExplicitAssetAndDatesWorkWithoutCoinTags() throws {
        let target = try XCTUnwrap(CryptoUpDownNavigationTarget(event: event()))
        XCTAssertEqual(target.symbol, "ETH")
        XCTAssertEqual(target.windowInterval, 300)
        XCTAssertEqual(target.market.cryptoMarketConfig?.duration, 300)
        XCTAssertEqual(target.commentScope, .series(id: "99"))
        XCTAssertEqual(target.liveContext.twapLookbackSeconds, 60)
        XCTAssertEqual(target.liveContext.priceVariant, "fiveminute")
        XCTAssertEqual(target.tradeSide(for: .up), .no, "The named Up token can be second in the wire array")
    }
    func testIncompleteMetadataDoesNotGuessBTCFiveMinutesOrAFutureDate() {
        XCTAssertNil(CryptoUpDownNavigationTarget(event: event(symbol: nil, start: nil, duration: nil, series: nil)))
        XCTAssertNil(CryptoUpDownNavigationTarget(event: event(end: nil)))
        XCTAssertNil(CryptoUpDownNavigationTarget(event: event(symbol: "unknown")))
    }
    func testUnsupportedOracleAndConflictingDurationsStayUnresolved() {
        XCTAssertNil(CryptoUpDownNavigationTarget(event: event(lookback: 10)))
        XCTAssertNil(CryptoUpDownNavigationTarget(event: event(duration: 900)))
    }
    func testExplicitDisabledTwapWinsOverTheLegacyResolutionURL() throws {
        let target = try XCTUnwrap(CryptoUpDownNavigationTarget(event: event(twap: false)))
        XCTAssertNil(target.liveContext.twapLookbackSeconds)
    }

    @MainActor
    func testUpDownCallbacksSelectTheNewRoundsActualPaperTradingTokens() throws {
        for round in ["old", "new"] {
            let market = Market(
                id: "\(round)-market", question: "Ethereum Up or Down", slug: "eth-updown-5m-1000",
                outcomes: [.init(id: "\(round)-down", title: "Down", price: 0.4),
                           .init(id: "\(round)-up", title: "Up", price: 0.6)],
                volume: 1, liquidity: 1, endDate: Date(timeIntervalSince1970: 1_300),
                isResolved: false, imageURL: nil, eventStartTime: Date(timeIntervalSince1970: 1_000),
                cryptoMarketConfig: .init(asset: "eth", duration: 300, twapEnabled: false, twapLookbackSeconds: nil)
            )
            let event = Event(id: "\(round)-event", title: "Round", slug: "\(round)-event-slug",
                              markets: [market], volume: 1, imageURL: nil)
            let target = try XCTUnwrap(CryptoUpDownNavigationTarget(event: event))
            let up = TradeSheetViewModel(market: target.market, side: try XCTUnwrap(target.tradeSide(for: .up)),
                                        submitter: SimulatedTradeSubmitter())
            let down = TradeSheetViewModel(market: target.market, side: try XCTUnwrap(target.tradeSide(for: .down)),
                                          submitter: SimulatedTradeSubmitter())
            XCTAssertEqual(target.liveContext.eventID, "\(round)-event")
            XCTAssertEqual(target.liveContext.assetID, "\(round)-up")
            XCTAssertEqual(up.instrument?.marketID, "\(round)-market")
            XCTAssertEqual(up.instrument?.assetID, "\(round)-up")
            XCTAssertEqual(down.instrument?.marketID, "\(round)-market")
            XCTAssertEqual(down.instrument?.assetID, "\(round)-down")
        }
    }
}
