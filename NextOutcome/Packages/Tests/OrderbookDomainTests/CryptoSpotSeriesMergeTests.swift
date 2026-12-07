import Foundation
import XCTest
@testable import OrderbookDomain

final class CryptoSpotSeriesMergeTests: XCTestCase {
    private func point(_ time: Double, _ price: Decimal) -> CryptoSpotPricePoint {
        .init(date: Date(timeIntervalSince1970: time), price: price)
    }
    private func merged(_ existing: [CryptoSpotPricePoint], _ incoming: [CryptoSpotPricePoint],
                        reference: Double = 300, end: Double = 300) -> [CryptoSpotPricePoint] {
        CryptoSpotSeriesMerge.merge(existing: existing, incoming: incoming,
                                   start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: end),
                                   reference: Date(timeIntervalSince1970: reference))
    }

    func testReconnectSeedPreservesTheLastNewerPriceAndEarlierHistory() {
        let history = [point(0, 60_000), point(100, 60_100)]
        XCTAssertEqual(merged(history, [point(50, 60_050)]), [history[0], point(50, 60_050), history[1]])
        XCTAssertEqual(merged(history, []), history)
    }

    func testNextLiveTickAdvancesPriceAndSameTimestampCorrectionReplacesIt() {
        let history = [point(0, 60_000), point(100, 60_100)]
        XCTAssertEqual(merged(history, [point(101, 60_101)]).last, point(101, 60_101))
        XCTAssertEqual(merged(history, [point(100, 60_102)]).last, point(100, 60_102))
    }

    func testOtherRoundsAndInvalidPricesCannotChangeTheCurrentRound() {
        let history = [point(100, 60_100)]
        XCTAssertEqual(merged(history, [point(-1, 1), point(301, 2), point(110, 0), point(111, .nan)]), history)
    }

    func testFutureQuoteCannotSuppressTheFollowingCurrentQuote() {
        let history = [point(99, 60_099)]
        let afterFuture = merged(history, [point(130, 60_130)], reference: 100, end: 200)
        XCTAssertEqual(afterFuture, history)

        let recovered = merged(afterFuture, [point(101, 60_101)], reference: 101, end: 200)
        XCTAssertEqual(recovered, history + [point(101, 60_101)])
    }

    func testExistingFutureQuoteIsRemovedBeforeAcceptingCurrentCorrection() {
        let recovered = merged([point(99, 60_099), point(130, 60_130)],
                               [point(101, 60_101), point(101, 60_102)], reference: 101, end: 200)
        XCTAssertEqual(recovered, [point(99, 60_099), point(101, 60_102)])
    }

    func testCurrentTimeAndRoundBoundariesAreInclusive() {
        let points = [point(-1, 1), point(0, 60_000), point(100, 60_100),
                      point(100.001, 60_101), point(200, 60_200), point(201, 60_201)]
        XCTAssertEqual(merged([], points, reference: 100, end: 200), [points[1], points[2]])
        XCTAssertEqual(merged([], points, reference: 300, end: 200), Array(points[1...4]))
    }

    func testHistoricalSeedRetainsEarlierHistoryAndCorrectsDuplicateAtRoundEnd() {
        let history = [point(0, 60_000), point(200, 60_200)]
        let seed = [point(50, 60_050), point(100, 60_100), point(200, 60_201)]
        XCTAssertEqual(merged(history, seed, reference: 500, end: 200),
                       [history[0], seed[0], seed[1], seed[2]])
    }
}
