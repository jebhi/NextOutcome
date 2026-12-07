import XCTest
import DesignSystem
import MarketsDomain
import OrderbookDomain
@testable import MarketsPresentation

final class ProbabilityHistoryProjectionTests: XCTestCase {
    private func date(_ time: Double) -> Date {
        Date(timeIntervalSince1970: time)
    }

    private func point(_ time: Double, _ value: Double = 0.5) -> PerpetualMarkPoint {
        .init(date: date(time), price: value)
    }

    func testAllWaitsForHistoryWhenRecentSeedAndLiveQuotesArriveFirst() {
        let pending = ProbabilityHistorySnapshot()
        let recent = ["yes": [point(9_700, 0.4), point(10_000, 0.6)]]

        XCTAssertFalse(pending.matches(assets: ["yes"], range: .all))
        XCTAssertTrue(pending.chartHistories(assets: ["yes"], range: .all, recent: recent, end: date(10_000)).isEmpty)

        let loaded = ProbabilityHistorySnapshot(assets: ["yes"], range: .all,
                                                points: ["yes": [point(100, 0.1), point(9_700, 0.3)]])
        let displayed = loaded.chartHistories(assets: ["yes"], range: .all, recent: recent, end: date(10_000))
        XCTAssertEqual(displayed["yes"], [point(100, 0.1), point(9_700, 0.4), point(10_000, 0.6)])
    }

    func testHistoricalSnapshotCannotAppearUnderADifferentRangeOrMarket() {
        let loaded = ProbabilityHistorySnapshot(assets: ["yes"], range: .oneHour,
                                                points: ["yes": [point(9_700)]])
        let recent = ["yes": [point(10_000)], "other": [point(10_000)]]

        XCTAssertTrue(loaded.chartHistories(assets: ["yes"], range: .all, recent: recent, end: date(10_000)).isEmpty)
        XCTAssertTrue(loaded.chartHistories(assets: ["other"], range: .oneHour, recent: recent, end: date(10_000)).isEmpty)
        XCTAssertEqual(loaded.chartHistories(assets: ["yes"], range: .oneHour, recent: recent, end: date(10_000))["yes"],
                       [point(9_700), point(10_000)])
    }

    func testFailedHistoryDoesNotDisplayARecentOnlySeriesInAll() {
        let loaded = ProbabilityHistorySnapshot(assets: ["yes", "no"], range: .all,
                                                points: ["yes": [point(100, 0.1)]], failedAssets: ["no"])
        let recent = ["yes": [point(10_000, 0.6)], "no": [point(10_000, 0.4)]]

        let displayed = loaded.chartHistories(assets: ["yes", "no"], range: .all, recent: recent, end: date(10_000))

        XCTAssertEqual(displayed["yes"], [point(100, 0.1), point(10_000, 0.6)])
        XCTAssertEqual(displayed["no"], [])
    }

    func testCompletedEmptyHistoryCanShowSubsequentRealQuotes() {
        let loaded = ProbabilityHistorySnapshot(assets: ["yes"], range: .all, points: ["yes": []])

        let displayed = loaded.chartHistories(assets: ["yes"], range: .all,
                                              recent: ["yes": [point(10_000, 0.6)]], end: date(10_000))

        XCTAssertEqual(displayed["yes"], [point(10_000, 0.6)])
    }

    func testMinuteSamplesRetainTheLastRealPointBeforeTheWindow() {
        let source = stride(from: 0, through: 360, by: 60).map {
            PriceHistoryPoint(date: date(Double($0)), price: Decimal($0) / 1000)
        }

        let result = ProbabilityHistoryProjection.normalized(source, start: date(95), end: date(335))

        XCTAssertEqual(result, [point(60, 0.06), point(120, 0.12), point(180, 0.18), point(240, 0.24), point(300, 0.3)])
        XCTAssertFalse(result.contains { $0.date == date(95) || $0.date == date(335) })
    }

    func testExactLeftBoundaryReplacesOlderPredecessorAndIncludesTheEnd() {
        let source = [point(60), point(120, 0), point(180, 1), point(240)]

        let result = ProbabilityHistoryProjection.window(source, start: date(120), end: date(180))

        XCTAssertEqual(result, [point(120, 0), point(180, 1)])
    }

    func testSparseWindowKeepsOnePredecessorAndGenuineInteriorSamples() {
        let source = [point(0, 0.1), point(60, 0.2), point(300, 0.8), point(900, 0.9)]

        let result = ProbabilityHistoryProjection.window(source, start: date(100), end: date(500))

        XCTAssertEqual(result, [point(60, 0.2), point(300, 0.8)])
    }

    func testWindowWithoutInteriorSamplesKeepsOnlyTheLastEarlierObservation() {
        let source = [point(0, 0.1), point(60, 0.2), point(90, 0.3), point(900, 0.9)]

        let result = ProbabilityHistoryProjection.window(source, start: date(100), end: date(500))

        XCTAssertEqual(result, [point(90, 0.3)])
    }

    func testEmptyAndFutureOnlyResponsesStayEmpty() {
        XCTAssertTrue(ProbabilityHistoryProjection.normalized([], start: date(100), end: date(500)).isEmpty)
        XCTAssertTrue(ProbabilityHistoryProjection.window([], start: date(100), end: date(500)).isEmpty)
        XCTAssertTrue(ProbabilityHistoryProjection.window([point(501)], start: date(100), end: date(500)).isEmpty)
    }

    func testResponseNormalizationSortsDeduplicatesAndRejectsInvalidProbabilities() {
        let source = [
            PriceHistoryPoint(date: date(180), price: 1),
            PriceHistoryPoint(date: date(120), price: Decimal(string: "0.2")!),
            PriceHistoryPoint(date: date(60), price: 0),
            PriceHistoryPoint(date: date(120), price: Decimal(string: "0.4")!),
            PriceHistoryPoint(date: date(150), price: .nan),
            PriceHistoryPoint(date: date(160), price: -1),
            PriceHistoryPoint(date: date(170), price: 2),
            PriceHistoryPoint(date: date(175), price: Decimal(string: "1.0000000000000000000000000001")!),
            PriceHistoryPoint(date: date(.infinity), price: Decimal(string: "0.5")!)
        ]

        let result = ProbabilityHistoryProjection.normalized(source, start: date(60), end: date(180))

        XCTAssertEqual(result, [point(60, 0), point(120, 0.4), point(180, 1)])
    }

    func testMergedSamplesAreNormalizedBeforeChoosingThePredecessor() {
        let source = [
            point(180, 1), point(60, 0.1), point(90, 0.2), point(120, 0.3),
            point(90, 0.4), point(120, 0.5), point(90, .nan), point(95, -0.1),
            point(100, 1.1), point(150, .infinity), point(.nan, 0.5)
        ]

        let result = ProbabilityHistoryProjection.window(source, start: date(100), end: date(180))

        XCTAssertEqual(result, [point(90, 0.4), point(120, 0.5), point(180, 1)])
    }

    func testValidHistoricalBucketCadencesRemainConnectedWithoutInventingSamples() {
        let history = [point(0, 0.1), point(10_800, 0.2), point(11_400, 0.3),
                       point(12_000, 0.4), point(12_060, 0.5)]

        let samples = ProbabilityHistoryProjection.chartSamples(history)
        let reduced = RealtimeChartReducer.reduce(samples, in: .init(lower: 0, upper: 12_060), pixelWidth: 2)

        XCTAssertEqual(samples.map(\.timestamp), history.map { $0.date.timeIntervalSince1970 })
        XCTAssertEqual(samples.map(\.value), history.map(\.price))
        XCTAssertTrue(samples.allSatisfy { !$0.startsNewSegment })
        XCTAssertTrue(reduced.allSatisfy { !$0.startsNewSegment })
        XCTAssertTrue(reduced.allSatisfy { samples.contains($0) })
    }

    func testHistorySeedArrivingAfterFirstQuoteStillConnectsLaterRealQuotes() {
        var live = PerpetualRealtimeSeries(duration: 300, staleAfter: 15, allowsZero: true,
                                          preservesWindowPredecessor: true)
        var continuity = ProbabilitySeriesContinuity()
        let seed = [point(9_660, 0.1), point(9_720, 0.2), point(9_780, 0.3), point(9_840, 0.4)]
        live.append(point(9_900, 0.5), receivedAt: date(9_900))
        continuity.receivedQuote(at: date(9_900))
        live.seed(seed, end: date(9_900))

        let initial = ProbabilityHistoryProjection.chartSamples(live.points, segmentStarts: continuity.segmentStarts)
        XCTAssertEqual(initial.map(\.timestamp), [9_660, 9_720, 9_780, 9_840, 9_900])
        XCTAssertTrue(initial.allSatisfy { !$0.startsNewSegment })

        live.append(point(9_901, 0.6), receivedAt: date(9_901))
        continuity.receivedQuote(at: date(9_901))
        let next = ProbabilityHistoryProjection.chartSamples(live.points, segmentStarts: continuity.segmentStarts)

        XCTAssertEqual(next.map(\.timestamp), [9_660, 9_720, 9_780, 9_840, 9_900, 9_901])
        XCTAssertEqual(next.last?.value, 0.6)
        XCTAssertTrue(next.allSatisfy { !$0.startsNewSegment })
    }

    func testConfirmedDisconnectStartsOnlyTheFirstReconnectedObservation() {
        var continuity = ProbabilitySeriesContinuity()
        continuity.disconnected()
        continuity.receivedQuote(at: date(100))
        continuity.disconnected()
        continuity.disconnected()
        continuity.receivedQuote(at: date(160))
        continuity.receivedQuote(at: date(161))
        let history = [point(0), point(60), point(100), point(160), point(161)]

        let samples = ProbabilityHistoryProjection.chartSamples(history, segmentStarts: continuity.segmentStarts)
        let reduced = RealtimeChartReducer.reduce(samples, in: .init(lower: 0, upper: 161), pixelWidth: 1)

        XCTAssertEqual(samples.map(\.startsNewSegment), [false, false, false, true, false])
        XCTAssertTrue(reduced.contains { $0.timestamp == 160 && $0.startsNewSegment })
        XCTAssertEqual(continuity.segmentStarts, [date(160)])
    }

    func testUnchangedOrInvalidQuoteCannotConsumePendingDisconnect() {
        var continuity = ProbabilitySeriesContinuity()
        continuity.receivedQuote(at: date(100))
        continuity.disconnected()
        continuity.receivedQuote(at: date(100))
        continuity.receivedQuote(at: date(99))
        continuity.receivedQuote(at: date(.nan))
        continuity.receivedQuote(at: date(160))

        XCTAssertEqual(continuity.segmentStarts, [date(160)])
    }

    func testQuietConnectedFeedDoesNotBecomeATimeGap() {
        var continuity = ProbabilitySeriesContinuity()
        continuity.receivedQuote(at: date(100))
        continuity.receivedQuote(at: date(1_000))

        let samples = ProbabilityHistoryProjection.chartSamples([point(100), point(1_000)],
                                                                 segmentStarts: continuity.segmentStarts)

        XCTAssertTrue(continuity.segmentStarts.isEmpty)
        XCTAssertTrue(samples.allSatisfy { !$0.startsNewSegment })
    }

    func testGapBoundarySurvivesMergedHistoryAndWindowPruning() {
        let history = [point(90, 0.1), point(120, 0.2), point(180, 0.3), point(240, 0.4)]
        let window = ProbabilityHistoryProjection.window(history, start: date(150), end: date(240))

        let samples = ProbabilityHistoryProjection.chartSamples(window, segmentStarts: [date(160)])

        XCTAssertEqual(samples.map(\.timestamp), [120, 180, 240])
        XCTAssertEqual(samples.map(\.startsNewSegment), [false, true, false])
    }
}
