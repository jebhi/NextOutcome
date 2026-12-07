import XCTest
import OrderbookDomain
import DesignSystem
@testable import OrderbookPresentation

final class CryptoRealtimeChartProjectionTests: XCTestCase {
    func testRoundDurationSelectsUsdAxisAndSmoothFullWindowPath() {
        let start = Date(timeIntervalSince1970: 1000)
        func config(round: Double, lookback: Double?) -> RealtimeChartConfiguration {
            CryptoRealtimeChartProjection.priceConfiguration(start: start, end: start.addingTimeInterval(round),
                liveDuration: lookback, isLive: true, baseline: 90_000, baselineLabel: "Target")
        }
        let live = config(round: 300, lookback: 60)
        XCTAssertEqual(live.axis, .spotPriceUSD)
        XCTAssertNil(live.spotPriceAxis.liveAxis)
        XCTAssertNil(live.spotPriceAxis.axisPaddingRatio)
        XCTAssertNil(live.spotPriceAxis.minimumVisualRange)
        XCTAssertEqual(live.window, .rolling(duration: 60))
        XCTAssertEqual(live.lineStyle, .spotPriceSpline)
        let round = config(round: 300, lookback: nil)
        XCTAssertEqual(round.window, .since(start: 1000))
        XCTAssertEqual(round.lineStyle, .smooth)
        XCTAssertEqual(round.liveEnd, 1300)
        XCTAssertEqual(round.baseline, 90_000)
        let longer = config(round: 900, lookback: nil)
        XCTAssertEqual(longer.window, .fixed(start: 1000, end: 1900))
        XCTAssertEqual(longer.lineStyle, .smooth)
        XCTAssertNotEqual(longer.axis, live.axis)
    }

    private func point(_ time: Double, _ price: Decimal) -> CryptoSpotPricePoint {
        .init(date: Date(timeIntervalSince1970: time), price: price)
    }

    func testUSDSourceRejectsZeroNegativeAndNonfiniteWithoutAProbabilityClamp() {
        let samples = CryptoRealtimeChartProjection.samples([
            point(10, 0), point(11, -1), point(12, .nan), point(13, 42)
        ])
        XCTAssertEqual(samples, [.init(timestamp: 13, value: 42)])
    }

    func testSortAndDuplicateCorrectionRetainRealTimesValuesAndExtrema() {
        let samples = CryptoRealtimeChartProjection.samples([
            point(3, 100), point(1, 90), point(2, 150), point(3, 102)
        ])
        XCTAssertEqual(samples.map(\.timestamp), [1, 2, 3])
        XCTAssertEqual(samples.map(\.value), [90, 150, 102])
    }

    func testFutureTailCannotSuppressTheFollowingCurrentPriceAndTime() {
        let futureTail = [point(99, 60_099), point(130, 60_130)]
        let firstReference = Date(timeIntervalSince1970: 100)
        let first = CryptoRealtimeChartProjection.samples(futureTail, reference: firstReference)
        XCTAssertEqual(first.last, .init(timestamp: 99, value: 60_099))
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: CryptoRealtimeChartProjection.latestDate(in: first),
            reference: firstReference, end: Date(timeIntervalSince1970: 200), closed: false), 100)

        let nextReference = Date(timeIntervalSince1970: 101)
        let next = CryptoRealtimeChartProjection.samples(futureTail + [point(101, 60_101), point(101, 60_102)],
                                                        reference: nextReference)
        XCTAssertEqual(next.last, .init(timestamp: 101, value: 60_102))
        XCTAssertEqual(CryptoRealtimeChartProjection.latestDate(in: next), nextReference)
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: CryptoRealtimeChartProjection.latestDate(in: next),
            reference: nextReference, end: Date(timeIntervalSince1970: 200), closed: false), 101)
    }

    func testCurrentTimestampIsIncludedAndHistoricalQuotesKeepTheirOriginalTimes() {
        let points = [point(0, 60_000), point(100, 60_100), point(100.001, 60_101), point(200, 60_200)]
        let current = CryptoRealtimeChartProjection.samples(points, reference: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(current.map(\.timestamp), [0, 100])
        let historical = CryptoRealtimeChartProjection.samples(points, reference: Date(timeIntervalSince1970: 500))
        XCTAssertEqual(historical.map(\.timestamp), points.map { $0.date.timeIntervalSince1970 })
        XCTAssertEqual(historical.map(\.value), [60_000, 60_100, 60_101, 60_200])
    }

    func testLongQuoteGapStaysConnectedInThePricePath() {
        let samples = CryptoRealtimeChartProjection.samples([
            point(100, 90), point(115, 91), point(131, 92)
        ])
        XCTAssertEqual(samples.map(\.startsNewSegment), [false, false, false])
    }

    func testPenTraceRequiresLiveWindowAndMissingExplicitBounds() throws {
        let source = [RealtimeChartSample(timestamp: 10, value: 100),
                      RealtimeChartSample(timestamp: 10.8, value: 108)]
        XCTAssertNil(CryptoRealtimeChartProjection.penTraceProjection(source, liveWindow: nil,
            liveStart: nil, liveEnd: nil))
        XCTAssertNil(CryptoRealtimeChartProjection.penTraceProjection(source, liveWindow: 1,
            liveStart: 10, liveEnd: nil))
        XCTAssertNil(CryptoRealtimeChartProjection.penTraceProjection(source, liveWindow: 1,
            liveStart: nil, liveEnd: 11))

        let trace = try XCTUnwrap(CryptoRealtimeChartProjection.penTraceProjection(source,
            liveWindow: 1, liveStart: nil, liveEnd: nil))
        XCTAssertEqual(trace.count, 9)
        for (actual, expected) in zip(trace.map(\.timestamp), (0...8).map { 11.25 + Double($0) * 0.1 }) {
            XCTAssertEqual(actual, expected, accuracy: 1e-9)
        }
        for (actual, expected) in zip(trace.map(\.value), (0...8).map { 100 + Double($0) }) {
            XCTAssertEqual(actual, expected, accuracy: 1e-9)
        }
        XCTAssertEqual(trace.last?.value ?? .nan, source.last?.value ?? .nan, accuracy: 1e-9)
        XCTAssertEqual(trace.last?.timestamp ?? .nan, 12.05, accuracy: 1e-9)
    }

    func testPenTraceHermitePointsAndIdleFrameKeepSourceAndTipSeparate() throws {
        let hermiteSource = [RealtimeChartSample(timestamp: 100, value: 60_000),
                             RealtimeChartSample(timestamp: 100.8, value: 60_008),
                             RealtimeChartSample(timestamp: 101.6, value: 60_020)]
        let hermite = try XCTUnwrap(CryptoRealtimeChartProjection.penTraceProjection(hermiteSource,
            liveWindow: 300, liveStart: nil, liveEnd: nil))
        XCTAssertEqual(hermite.count, 17)
        XCTAssertEqual(hermite[0], .init(timestamp: 101.25, value: 60_000))
        XCTAssertEqual(hermite[8].timestamp, 102.05, accuracy: 1e-9)
        XCTAssertEqual(hermite[9].timestamp, 102.15, accuracy: 1e-9)
        XCTAssertEqual(hermite[9].value, 60_009, accuracy: 1e-9)
        XCTAssertEqual(hermite.last, .init(timestamp: 102.85, value: 60_020))

        let source = [RealtimeChartSample(timestamp: 100, value: 60_000),
                      RealtimeChartSample(timestamp: 100.8, value: 60_008)]
        let trace = try XCTUnwrap(CryptoRealtimeChartProjection.penTraceProjection(source,
            liveWindow: 300, liveStart: nil, liveEnd: nil))
        XCTAssertEqual(trace.count, 9)
        XCTAssertEqual(trace.last, .init(timestamp: 102.05, value: 60_008))

        let start = Date(timeIntervalSince1970: 100)
        var configuration = CryptoRealtimeChartProjection.priceConfiguration(
            start: start, end: start.addingTimeInterval(300), liveDuration: nil,
            isLive: true, baseline: nil, baselineLabel: "Target")
        configuration.easesLiveTip = false
        let chart = RealtimeLineChartModel(configuration: configuration)
        chart.layout(width: 320, height: 160)
        let first = RealtimeChartSeries(id: "btc", name: "USD", samples: [source[0]],
            penTraceSamples: try XCTUnwrap(CryptoRealtimeChartProjection.penTraceProjection([source[0]],
                liveWindow: 1, liveStart: nil, liveEnd: nil)))
        chart.update(series: [first], configuration: configuration, contextID: "five-minute",
                     time: 101.25, monotonicTime: 0)
        let firstFrame = chart.frame(at: 0)

        let betweenMessagesFrame = chart.frame(at: 0.4)
        XCTAssertGreaterThan(betweenMessagesFrame.cursor, firstFrame.cursor)
        let second = RealtimeChartSeries(id: "btc", name: "USD", samples: source,
                                         penTraceSamples: trace)
        chart.update(series: [second], configuration: configuration, contextID: "five-minute",
                     time: 102.05, monotonicTime: 0.8)
        let quoteFrame = chart.frame(at: 0.8)
        let idleFrame = chart.frame(at: 1.8)

        XCTAssertEqual(quoteFrame.series[0].historicalPoints, source)
        XCTAssertEqual(quoteFrame.series[0].penTracePoints, trace)
        XCTAssertEqual(quoteFrame.series[0].liveTarget, source.last)
        XCTAssertNil(quoteFrame.series[0].liveTip)
        XCTAssertEqual(idleFrame.series[0].historicalPoints, source)
        XCTAssertEqual(idleFrame.series[0].penTracePoints, trace)
        XCTAssertEqual(idleFrame.series[0].liveTarget, source.last)
        XCTAssertNil(idleFrame.series[0].liveTip)
        XCTAssertEqual(idleFrame.series[0].visualTail, trace.last)
        XCTAssertGreaterThan(idleFrame.cursor, quoteFrame.cursor)

        func values(_ points: [RealtimeChartSample]) -> String {
            points.map { "\($0.timestamp):\($0.value)" }.joined(separator: ",")
        }
        func path(_ frame: RealtimeChartFrame) -> String {
            frame.series[0].renderedPathPoints.map { "\($0.x):\($0.y)" }.joined(separator: ",")
        }
        func summary(_ frame: RealtimeChartFrame) -> String {
            let item = frame.series[0]
            let target = item.liveTarget.map { String($0.value) } ?? "nil"
            let tip = item.liveTip.map { String($0.value) } ?? "nil"
            return [
                "history=[\(values(item.historicalPoints))]",
                "penTrace=[\(values(item.penTracePoints ?? []))]",
                "target=\(target)",
                "liveTip=\(tip)",
                "cursor=\(frame.cursor)",
                "path=[\(path(frame))]"
            ].joined(separator: " ")
        }
        let records = [
            "message t=100 \(summary(firstFrame))",
            "frame t=100.4 no-message \(summary(betweenMessagesFrame))",
            "message t=100.8 \(summary(quoteFrame))",
            "frame t=101.8 no-message \(summary(idleFrame))"
        ]
        print("PEN_TRACE_ACCEPTANCE\n" + records.joined(separator: "\n"))
    }

    func testDistantTargetDoesNotFlattenTheRecordedLivePriceRange() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let target = 1743.57
        let configuration = CryptoRealtimeChartProjection.priceConfiguration(
            start: start, end: start.addingTimeInterval(900), liveDuration: 60,
            isLive: true, baseline: target, baselineLabel: "Target")
        guard case .automatic(let policy) = configuration.axis else {
            return XCTFail("The longer round must retain its automatic price scale")
        }
        let range = try XCTUnwrap(RealtimeChartAxisCalculator.automatic(
            values: [1747.02, 1749.00], baseline: target, policy: policy))

        XCTAssertGreaterThan(range.lower, target)
        XCTAssertLessThanOrEqual(range.lower, 1747.02)
        XCTAssertGreaterThanOrEqual(range.upper, 1749.00)
        XCTAssertEqual(configuration.baseline, target)
    }

    func testSubMicroDollarTicksKeepTheirRequestedPrecision() {
        let locale = Locale(identifier: "en_US_POSIX")
        let labels = [0.00000025, 0.00000050, 0.00000075].map { value in
            CryptoRealtimeChartProjection.axisLabel(value, precision: 8, locale: locale)
        }
        XCTAssertEqual(labels, ["$0.00000025", "$0.00000050", "$0.00000075"])
        XCTAssertEqual(Set(labels).count, 3)
        XCTAssertEqual(CryptoRealtimeChartProjection.inspectionLabel(0.0000000125, locale: locale), "$0.0000000125")
        XCTAssertEqual(CryptoRealtimeChartProjection.inspectionLabel(1747.5, locale: locale), "$1,747.50")
    }

    func testFreshnessAndClockFollowTheNewestValidQuoteThroughIrregularArrivals() {
        let reference = Date(timeIntervalSince1970: 120)
        let samples = CryptoRealtimeChartProjection.samples([point(110, 42), point(100, 41)])
        let latest = CryptoRealtimeChartProjection.latestDate(in: samples)
        XCTAssertEqual(latest, Date(timeIntervalSince1970: 110))
        XCTAssertFalse(CryptoRealtimeChartProjection.isStale(last: latest, reference: reference))

        let invalidTail = CryptoRealtimeChartProjection.samples([point(100, 41), point(130, .nan)])
        let lastValid = CryptoRealtimeChartProjection.latestDate(in: invalidTail)
        XCTAssertTrue(CryptoRealtimeChartProjection.isStale(last: lastValid, reference: reference))
        XCTAssertEqual(CryptoRealtimeChartProjection.time(
            last: lastValid, reference: nil, end: Date(timeIntervalSince1970: 300), closed: false), 100)
    }

    func testClosingFreezesAtLastRealQuoteRatherThanInventingRoundEndPrice() {
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: Date(timeIntervalSince1970: 290),
            reference: Date(timeIntervalSince1970: 310), end: Date(timeIntervalSince1970: 300), closed: true), 290)
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: Date(timeIntervalSince1970: 300),
            reference: Date(timeIntervalSince1970: 310), end: Date(timeIntervalSince1970: 300), closed: true), 300)
    }

    func testLiveServerClockIsBoundedByAuthoritativeEnd() {
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: Date(timeIntervalSince1970: 290),
            reference: Date(timeIntervalSince1970: 310), end: Date(timeIntervalSince1970: 300), closed: false), 300)
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: Date(timeIntervalSince1970: 290),
            reference: Date(timeIntervalSince1970: 295), end: Date(timeIntervalSince1970: 300), closed: false), 295)
    }

    func testFutureSourceTimestampCannotAdvanceTheServerClockOrKeepTheFeedFresh() {
        let future = Date(timeIntervalSince1970: 130)
        let reference = Date(timeIntervalSince1970: 100)
        let end = Date(timeIntervalSince1970: 200)
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: future, reference: reference, end: end, closed: false), 100)
        XCTAssertEqual(CryptoRealtimeChartProjection.time(last: future, reference: reference, end: end, closed: true), 100)
        XCTAssertTrue(CryptoRealtimeChartProjection.isStale(last: future, reference: reference))
    }

    func testStalenessUsesSourceTimeAndMissingReferenceDoesNotGuess() {
        let last = Date(timeIntervalSince1970: 100)
        XCTAssertFalse(CryptoRealtimeChartProjection.isStale(last: last, reference: nil))
        XCTAssertFalse(CryptoRealtimeChartProjection.isStale(last: last, reference: Date(timeIntervalSince1970: 115)))
        XCTAssertTrue(CryptoRealtimeChartProjection.isStale(last: last, reference: Date(timeIntervalSince1970: 116)))
    }
}
