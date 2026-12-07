import XCTest
import MarketsDomain

final class PerpetualRealtimeSeriesTests: XCTestCase {
    private func point(_ time: Double, _ value: Double = 100) -> PerpetualMarkPoint {
        .init(date: Date(timeIntervalSince1970: time), price: value)
    }
    func testBackgroundRetainsVisiblePricesAndNewSeedReanchorsFrozenViewport() {
        var series = PerpetualRealtimeSeries()
        series.append(point(1000), receivedAt: point(1000).date)
        series.disconnected(at: point(1002).date)
        XCTAssertEqual(series.points.map(\.date), [point(1000).date])
        series.seed([point(1999), point(2000)], end: point(2000).date)
        XCTAssertEqual(series.clockTime(at: point(2001).date), point(2000).date)
        XCTAssertEqual(series.points.map(\.date), [point(1999).date, point(2000).date])
        XCTAssertEqual(series.status(at: point(2001).date), .disconnected)
        series.append(point(2002), receivedAt: point(2002).date)
        XCTAssertEqual(series.status(at: point(2002).date), .live)
    }

    func testHighFrequencyObservationsRemainRawUntilChartPixelReduction() {
        var series = PerpetualRealtimeSeries()
        for index in 0..<100 {
            let time = 1000 + Double(index) * 0.1
            series.append(point(time, 100 + Double(index)), receivedAt: Date(timeIntervalSince1970: time))
        }
        XCTAssertEqual(series.points.count, 100)
        XCTAssertEqual(series.points.last?.price, 199)
        XCTAssertGreaterThan(series.points.last!.date.timeIntervalSince(series.points.first!.date), 9)
    }
    func testActualSeedSortsDeduplicatesAndPreservesQuotesReceivedDuringLoad() {
        var series = PerpetualRealtimeSeries()
        series.append(point(1000, 110), receivedAt: Date(timeIntervalSince1970: 1000))
        series.seed([point(980), point(970), point(980, 101), point(2000), point(900, .nan)], end: Date(timeIntervalSince1970: 990))
        XCTAssertEqual(series.points.map(\.date), [970, 980, 1000].map { Date(timeIntervalSince1970: Double($0)) })
        XCTAssertEqual(series.points.map(\.price), [100, 101, 110])
        XCTAssertTrue(series.hasLiveData)
        var seededOnly = PerpetualRealtimeSeries()
        seededOnly.seed([point(980)], end: Date(timeIntervalSince1970: 990))
        XCTAssertFalse(seededOnly.hasLiveData)
        XCTAssertEqual(seededOnly.status(at: Date()), .waiting)
    }
    func testIntrabucketSpikeIsNotDiscardedAndClockCannotCreateObservations() {
        var series = PerpetualRealtimeSeries()
        series.seed([point(999, 100)], end: Date(timeIntervalSince1970: 999))
        let received = Date(timeIntervalSince1970: 2000)
        series.append(point(1000, 110), receivedAt: received)
        series.append(point(1000.05, 130), receivedAt: received.addingTimeInterval(0.05))
        series.append(point(1000.1, 108), receivedAt: received.addingTimeInterval(0.1))
        let source = series.points
        XCTAssertEqual(source.map(\.price), [100, 110, 130, 108])
        _ = series.clockTime(at: received.addingTimeInterval(0.15))
        _ = series.viewport(at: received.addingTimeInterval(10))
        XCTAssertEqual(series.points, source)
    }
    func testDenseWindowIsNotTruncatedByTheOld1500PointDisplayLimit() {
        var series = PerpetualRealtimeSeries()
        for index in 0..<2000 {
            let time = 1000 + Double(index) * 0.01
            series.append(point(time), receivedAt: Date(timeIntervalSince1970: time))
        }
        XCTAssertEqual(series.points.count, 2000)
        XCTAssertEqual(series.points.first?.date, Date(timeIntervalSince1970: 1000))
        series.append(point(1200), receivedAt: Date(timeIntervalSince1970: 1200))
        XCTAssertEqual(series.points.map(\.date), [Date(timeIntervalSince1970: 1200)])
    }
    func testSameTimestampQuoteCorrectionIsRealAndOlderQuotesAreRejected() {
        var series = PerpetualRealtimeSeries()
        series.seed([point(1000, 100)], end: Date(timeIntervalSince1970: 1000))
        series.append(point(1000, 101), receivedAt: Date(timeIntervalSince1970: 2000))
        series.append(point(999, 500), receivedAt: Date(timeIntervalSince1970: 2001))
        XCTAssertEqual(series.points, [point(1000, 101)])
        XCTAssertTrue(series.hasLiveData)
        XCTAssertEqual(series.lastReceipt, Date(timeIntervalSince1970: 2000))
    }
    func testViewportMovesBetweenTicksWithoutExtendingActualTraceThenFreezes() {
        var series = PerpetualRealtimeSeries()
        let receipt = Date(timeIntervalSince1970: 2000)
        series.append(point(1000), receivedAt: receipt)
        let original = series.points
        XCTAssertEqual(series.clockTime(at: receipt.addingTimeInterval(1)).timeIntervalSince1970, 1001)
        XCTAssertEqual(series.points, original)
        XCTAssertEqual(series.status(at: receipt.addingTimeInterval(4)), .stale)
        XCTAssertEqual(series.clockTime(at: receipt.addingTimeInterval(9)).timeIntervalSince1970, 1003)
        series.noteLiveEvent(serverTime: Date(timeIntervalSince1970: 1010), receivedAt: receipt.addingTimeInterval(10))
        series.disconnected(at: receipt.addingTimeInterval(10.5))
        XCTAssertEqual(series.status(at: receipt.addingTimeInterval(12)), .disconnected)
        XCTAssertEqual(series.clockTime(at: receipt.addingTimeInterval(60)).timeIntervalSince1970, 1010.5)
    }
    func testProbabilityAcceptsRealZeroAndOneButPerpetualPriceRejectsZero() {
        var probability = PerpetualRealtimeSeries(allowsZero: true)
        probability.seed([point(998, 0), point(999, 1)], end: Date(timeIntervalSince1970: 999))
        probability.append(point(1000, 0), receivedAt: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(probability.points.map(\.price), [0, 1, 0])
        var price = PerpetualRealtimeSeries()
        price.append(point(1000, 0), receivedAt: Date(timeIntervalSince1970: 1000))
        XCTAssertTrue(price.points.isEmpty)
        XCTAssertFalse(price.hasLiveData)
    }
    func testProbabilityPredecessorSurvivesSeedingAndTheNextLiveTick() {
        var series = PerpetualRealtimeSeries(duration: 300, allowsZero: true, preservesWindowPredecessor: true)
        series.seed([point(600, 0.1), point(660, 0.2), point(780, 0.3), point(1020, 0.4)],
                    end: Date(timeIntervalSince1970: 1020))
        XCTAssertEqual(series.points, [point(660, 0.2), point(780, 0.3), point(1020, 0.4)])

        series.append(point(1021, 0.5), receivedAt: Date(timeIntervalSince1970: 1021))
        XCTAssertEqual(series.points, [point(660, 0.2), point(780, 0.3), point(1020, 0.4), point(1021, 0.5)])

        series.append(point(1081, 0.6), receivedAt: Date(timeIntervalSince1970: 1081))
        XCTAssertEqual(series.points, [point(780, 0.3), point(1020, 0.4), point(1021, 0.5), point(1081, 0.6)])
    }
    func testSparseProbabilitySeedKeepsOnePredecessorWhenLiveQuoteArrivesDuringLoad() {
        var series = PerpetualRealtimeSeries(duration: 300, allowsZero: true, preservesWindowPredecessor: true)
        series.append(point(1000, 0.8), receivedAt: Date(timeIntervalSince1970: 1000))
        series.seed([point(10, 0), point(60, 0.2), point(200, 0.4)], end: Date(timeIntervalSince1970: 999))

        XCTAssertEqual(series.points, [point(200, 0.4), point(1000, 0.8)])
        XCTAssertTrue(series.hasLiveData)

        series.seed([], end: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(series.points, [point(200, 0.4), point(1000, 0.8)])
    }
    func testEmptyProbabilitySeedDoesNotCreateAWindowBoundaryPoint() {
        var series = PerpetualRealtimeSeries(duration: 300, allowsZero: true, preservesWindowPredecessor: true)
        series.seed([], end: Date(timeIntervalSince1970: 1000))
        XCTAssertTrue(series.points.isEmpty)

        series.append(point(1001, 0), receivedAt: Date(timeIntervalSince1970: 1001))
        XCTAssertEqual(series.points, [point(1001, 0)])
    }
    func testDefaultPerpetualTrimStillRemovesAllPointsBeforeItsExistingCutoff() {
        var series = PerpetualRealtimeSeries()
        series.seed([point(878), point(879), point(880), point(1000)], end: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(series.points, [point(879), point(880), point(1000)])

        series.append(point(1002), receivedAt: Date(timeIntervalSince1970: 1002))
        XCTAssertEqual(series.points, [point(1000), point(1002)])
    }
}
