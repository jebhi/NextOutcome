import XCTest
import OrderbookDomain
import DesignSystem
@testable import OrderbookPresentation
@testable import DesignSystem

final class BTCRealtimeChartAxisRegressionTests: XCTestCase {
    private let roundStart = Date(timeIntervalSince1970: 0)

    private func configuration(symbol: String? = "BTC") -> RealtimeChartConfiguration {
        let duration = CryptoRealtimeChartProjection.livePriceDuration(roundDuration: 300, symbol: symbol)
        return CryptoRealtimeChartProjection.priceConfiguration(
            start: roundStart,
            end: roundStart.addingTimeInterval(300),
            liveDuration: duration,
            isLive: true,
            baseline: nil,
            baselineLabel: "Price to beat",
            symbol: symbol
        )
    }

    private func sample(
        _ timestamp: Double,
        _ value: Double,
        startsNewSegment: Bool = false
    ) -> RealtimeChartSample {
        .init(timestamp: timestamp, value: value, startsNewSegment: startsNewSegment)
    }

    private func chart(
        _ samples: [RealtimeChartSample],
        configuration: RealtimeChartConfiguration? = nil,
        time: Double,
        reduceMotion: Bool = false
    ) -> RealtimeLineChartModel {
        var configuration = configuration ?? self.configuration()
        configuration.easesLiveTip = true
        let model = RealtimeLineChartModel(configuration: configuration)
        model.layout(width: 776, height: 600)
        model.update(
            series: [.init(id: "btc", name: "BTC/USD", samples: samples)],
            configuration: configuration,
            contextID: "btc-five-minute",
            time: time,
            monotonicTime: 0,
            reduceMotion: reduceMotion
        )
        return model
    }

    func testBTCThreeDollarTenMoveFillsTheMeasuredPricePlotHeight() throws {
        let configuration = configuration()
        XCTAssertEqual(
            CryptoRealtimeChartProjection.livePriceDuration(roundDuration: 300, symbol: "BTC"),
            29.94,
            accuracy: 0.000001
        )
        XCTAssertEqual(configuration.maximumPriceHeightToWidth ?? 0, 404.08 / 776, accuracy: 1e-12)

        let lower = sample(19, 61_280)
        let upper = sample(19.5, 61_283.1)
        let model = chart(
            [lower, upper, sample(20, 61_283.1), sample(21, 61_283.1)],
            configuration: configuration,
            time: 21
        )
        _ = model.frame(at: 0)
        let frame = model.frame(at: 0.75)

        XCTAssertEqual(
            frame.mapping.axis.span,
            3.1,
            accuracy: 0.000001,
            "cursor=\(frame.cursor), time=\(frame.mapping.time), tail=\(String(describing: frame.series.first?.visualTail))"
        )
        XCTAssertEqual(frame.mapping.innerHeight, 404.08, accuracy: 0.000001)
        XCTAssertEqual(frame.mapping.padding, (600 - 404.08) / 2, accuracy: 0.000001)
        let verticalMove = abs(frame.mapping.project(lower).y - frame.mapping.project(upper).y)
        XCTAssertEqual(verticalMove, frame.mapping.innerHeight, accuracy: 0.000001)
    }

    func testSingleFlatAndEmptyBTCSeriesKeepFiniteGeometryWithoutFakeQuotes() throws {
        let singleQuote = sample(100, 61_234.56)
        let single = chart([singleQuote], time: 100).frame(at: 0)
        XCTAssertEqual(single.mapping.axis.span, 0.01, accuracy: 0.0000001)
        XCTAssertEqual(single.series.first?.rawLatest, singleQuote)
        XCTAssertEqual(single.series.first?.visualTail, singleQuote)
        XCTAssertTrue(single.mapping.axis.lower.isFinite)
        XCTAssertTrue(single.mapping.axis.upper.isFinite)

        let flatQuote = sample(100, 61_234.56)
        let flatModel = chart(
            [flatQuote, sample(100.5, flatQuote.value), sample(101, flatQuote.value)],
            time: 101
        )
        _ = flatModel.frame(at: 0)
        let flat = flatModel.frame(at: 0.5)
        XCTAssertEqual(flat.mapping.axis.span, 0.01, accuracy: 0.0000001)
        XCTAssertEqual(flat.series.first?.visualTail?.value, flatQuote.value)

        let empty = chart([], time: 100).frame(at: 0)
        XCTAssertEqual(empty.series.first?.rawPointCount, 0)
        XCTAssertNil(empty.series.first?.visualTail)
        XCTAssertTrue(empty.ticks.isEmpty)
        XCTAssertTrue(empty.mapping.axis.lower.isFinite)
        XCTAssertTrue(empty.mapping.axis.upper.isFinite)
    }

    func testBTCExpandsBothExtremaImmediatelyEvenWithZeroElapsedTime() throws {
        let liveAxis = try XCTUnwrap(configuration().spotPriceAxis.liveAxis)
        var axis = SpotPriceChartAxis()
        axis.fit(low: 100, high: 102, latest: 102, configuration: configuration().spotPriceAxis)
        _ = axis.frame(at: 0, immediate: false)

        axis.fit(low: 90, high: 110, latest: 110, configuration: configuration().spotPriceAxis)
        let expanded = try XCTUnwrap(axis.frame(at: 0, immediate: false))

        XCTAssertEqual(liveAxis.expandRate, 1)
        XCTAssertEqual(expanded.lower, 90, accuracy: 0.000001)
        XCTAssertEqual(expanded.upper, 110, accuracy: 0.000001)
    }

    func testExpiredVisibleExtremeContractsByHalfInAboutHalfASecondWithoutANewTick() throws {
        let samples = [
            sample(0, 100),
            sample(0.05, 110),
            sample(0.55, 100),
            sample(1, 100, startsNewSegment: true),
            sample(29, 100),
            sample(30, 100)
        ]
        var chartConfiguration = configuration()
        chartConfiguration.spotPlaybackDelay = nil
        let model = chart(samples, configuration: chartConfiguration, time: 30)
        let initial = model.frame(at: 0)
        let afterExpiry = model.frame(at: 0.5)

        XCTAssertEqual(initial.mapping.time.lower, 0.06, accuracy: 0.000001)
        XCTAssertGreaterThan(initial.mapping.axis.upper, 109.9)
        XCTAssertGreaterThan(afterExpiry.mapping.time.lower, 0.5)

        let minimumSpan = try XCTUnwrap(chartConfiguration.spotPriceAxis.liveAxis?.minimumSpan)
        let targetUpper = 100 + minimumSpan / 2
        let contractedFraction = (initial.mapping.axis.upper - afterExpiry.mapping.axis.upper)
            / (initial.mapping.axis.upper - targetUpper)
        XCTAssertEqual(contractedFraction, 0.5, accuracy: 0.01)
        XCTAssertEqual(afterExpiry.series.first?.rawLatest, samples.last)
        XCTAssertEqual(afterExpiry.series.first?.visualTail?.value, 100)
        XCTAssertEqual(afterExpiry.series.first?.liveTip?.value, 100)
    }

    func testVisibleExtremaContractionIsConsistentAcrossFrameRatesAndLongFrames() throws {
        let spotConfiguration = configuration().spotPriceAxis

        func contractedAxis(frameTimes: [Double]) throws -> RealtimeChartRange {
            var axis = SpotPriceChartAxis()
            axis.fit(low: 0, high: 10, latest: 10, configuration: spotConfiguration)
            _ = axis.frame(at: 0, immediate: false)
            axis.fit(low: 2, high: 8, latest: 8, configuration: spotConfiguration)

            var result: RealtimeChartRange?
            for time in frameTimes {
                result = axis.frame(at: time, immediate: false)
            }
            return try XCTUnwrap(result)
        }

        let at30FPS = try contractedAxis(frameTimes: (1...15).map { Double($0) / 30 })
        let at60FPS = try contractedAxis(frameTimes: (1...30).map { Double($0) / 60 })
        let at120FPS = try contractedAxis(frameTimes: (1...60).map { Double($0) / 120 })
        let halfSecondLongFrame = try contractedAxis(frameTimes: [0.5])
        XCTAssertEqual(at30FPS.lower, 1, accuracy: 0.015)
        XCTAssertEqual(at30FPS.upper, 9, accuracy: 0.015)
        XCTAssertEqual(at60FPS.lower, at30FPS.lower, accuracy: 0.000001)
        XCTAssertEqual(at60FPS.upper, at30FPS.upper, accuracy: 0.000001)
        XCTAssertEqual(at120FPS.lower, at30FPS.lower, accuracy: 0.000001)
        XCTAssertEqual(at120FPS.upper, at30FPS.upper, accuracy: 0.000001)
        XCTAssertEqual(halfSecondLongFrame.lower, at30FPS.lower, accuracy: 0.000001)
        XCTAssertEqual(halfSecondLongFrame.upper, at30FPS.upper, accuracy: 0.000001)

        let oneAndQuarterSecondFrame = try contractedAxis(frameTimes: [1.25])
        let oneAndQuarterSecondsAt60FPS = try contractedAxis(frameTimes: (1...75).map { Double($0) / 60 })
        XCTAssertEqual(oneAndQuarterSecondFrame.lower, oneAndQuarterSecondsAt60FPS.lower, accuracy: 0.000001)
        XCTAssertEqual(oneAndQuarterSecondFrame.upper, oneAndQuarterSecondsAt60FPS.upper, accuracy: 0.000001)
    }

    func testBTCPlaybackStopsAtTheLastRealQuoteWhenTicksStop() {
        let samples = [sample(100, 60_000), sample(100.8, 60_000)]
        let model = chart(samples, time: 100.8)
        let first = model.frame(at: 0)
        let progressing = model.frame(at: 0.4)
        let caughtUp = model.frame(at: 1)
        let idle = model.frame(at: 2)
        let stale = model.frame(at: 16)

        XCTAssertEqual(first.cursor, 100, accuracy: 0.000001)
        XCTAssertEqual(progressing.cursor, 100.4, accuracy: 0.000001)
        XCTAssertLessThanOrEqual(progressing.cursor, samples.last!.timestamp)
        XCTAssertEqual(progressing.series.first?.visualTail?.value, 60_000)
        XCTAssertEqual(caughtUp.cursor, samples.last!.timestamp, accuracy: 0.000001)
        XCTAssertEqual(idle.cursor, samples.last!.timestamp, accuracy: 0.000001)
        XCTAssertEqual(stale.cursor, samples.last!.timestamp, accuracy: 0.000001)
        XCTAssertTrue(stale.isStale)
        XCTAssertEqual(stale.mapping.axis, idle.mapping.axis)
        XCTAssertEqual(stale.series.first?.rawLatest, samples.last)
        XCTAssertEqual(stale.series.first?.visualTail, samples.last)
        XCTAssertEqual(stale.series.first?.liveTip?.value, samples.last?.value)
    }

    func testRightAxisUsesOneTwoAndFiveDollarStepsWithinMeasuredMargins() throws {
        let cases: [(span: Double, step: Double)] = [(4, 1), (8, 2), (20, 5)]

        for item in cases {
            let basePrice = 60_000.0
            let quotes = [
                sample(99, basePrice),
                sample(99.5, basePrice + item.span),
                sample(100, basePrice + item.span),
                sample(101, basePrice + item.span)
            ]
            let model = chart(quotes, time: 101)
            _ = model.frame(at: 0)
            let frame = model.frame(at: 0.75)
            let values = frame.ticks.map(\.value)
            let steps = zip(values, values.dropFirst()).map { $1 - $0 }

            XCTAssertEqual(
                frame.mapping.axis.span,
                item.span,
                accuracy: 0.000001,
                "cursor=\(frame.cursor), time=\(frame.mapping.time), tail=\(String(describing: frame.series.first?.visualTail))"
            )
            XCTAssertEqual(frame.mapping.innerHeight, 404.08, accuracy: 0.000001)
            XCTAssertEqual(frame.mapping.padding, (600 - 404.08) / 2, accuracy: 0.000001)
            XCTAssertFalse(steps.isEmpty)
            XCTAssertEqual(Set(steps), [item.step])
            XCTAssertLessThanOrEqual(values.count, SpotPriceChartAxis.tickCount)
            XCTAssertTrue(frame.ticks.allSatisfy {
                let y = frame.mapping.tickY(for: $0.value)
                return y >= 0 && y <= frame.mapping.height
            })
        }
    }

    func testReducedMotionFitsTheInterpolatedLeftEdgeWithoutAddingAQuote() throws {
        let samples = [
            sample(70, 110),
            sample(71, 100),
            sample(85, 105),
            sample(100, 105)
        ]
        let model = chart(samples, time: 100, reduceMotion: true)
        let frame = model.frame(at: 0)

        XCTAssertEqual(frame.mapping.time.lower, 70.06, accuracy: 0.000001)
        XCTAssertEqual(frame.mapping.axis.upper, 109.4, accuracy: 0.000001)
        XCTAssertEqual(frame.series.first?.historicalPoints, samples)
        XCTAssertEqual(frame.series.first?.rawLatest, samples.last)
        XCTAssertLessThan(try XCTUnwrap(frame.series.first?.body.first?.x), 0)
    }

    func testOtherAssetsAndNonRollingWindowsKeepTheirExistingProjection() throws {
        XCTAssertEqual(
            CryptoRealtimeChartProjection.livePriceDuration(roundDuration: 300, symbol: "ETH"),
            30
        )
        XCTAssertEqual(
            CryptoRealtimeChartProjection.livePriceDuration(roundDuration: 900, symbol: "BTC"),
            60
        )

        let eth = configuration(symbol: "ETH")
        XCTAssertEqual(eth.window, .rolling(duration: 30))
        XCTAssertEqual(eth.maximumPriceHeightToWidth ?? 0, 0.54, accuracy: 0.000001)
        XCTAssertNil(eth.spotPriceAxis.liveAxis)
        XCTAssertEqual(eth.spotPriceAxis.tracking, .adaptive)

        let nonRollingBTC = CryptoRealtimeChartProjection.priceConfiguration(
            start: roundStart,
            end: roundStart.addingTimeInterval(300),
            liveDuration: nil,
            isLive: true,
            baseline: nil,
            baselineLabel: "Price to beat",
            symbol: "BTC"
        )
        XCTAssertEqual(nonRollingBTC.window, .since(start: 0))
        XCTAssertEqual(nonRollingBTC.lineStyle, .smooth)
        XCTAssertFalse(nonRollingBTC.spotTargetAtPlotEdge)
        XCTAssertNil(nonRollingBTC.maximumPriceHeightToWidth)
        XCTAssertNil(nonRollingBTC.spotPlaybackDelay)
        XCTAssertNil(nonRollingBTC.spotPriceAxis.liveAxis)

        let longerRound = CryptoRealtimeChartProjection.priceConfiguration(
            start: roundStart,
            end: roundStart.addingTimeInterval(900),
            liveDuration: nil,
            isLive: true,
            baseline: nil,
            baselineLabel: "Price to beat",
            symbol: "BTC"
        )
        guard case .automatic = longerRound.axis else {
            return XCTFail("Non-five-minute price views keep the automatic axis")
        }
        XCTAssertEqual(longerRound.window, .fixed(start: 0, end: 900))
    }

    func testLowPriceCoinsScaleProportionallyWithoutAbsoluteCentFloor() throws {
        let cases: [(symbol: String, base: Double, move: Double)] = [
            ("XRP", 0.74, 0.0004),
            ("DOGE", 0.0455, 0.00005),
            ("HBAR", 0.0486, 0.00005),
            ("MICRO", 0.00001, 0.00000002),
        ]
        for item in cases {
            let cfg = configuration(symbol: item.symbol)
            let low = sample(19, item.base)
            let high = sample(19.5, item.base + item.move)
            let model = chart(
                [low, high, sample(20, item.base + item.move), sample(21, item.base + item.move)],
                configuration: cfg,
                time: 21
            )
            _ = model.frame(at: 0)
            let frame = model.frame(at: 0.75)
            // Axis span must scale with the actual price move, not be flattened by a $0.01 floor.
            XCTAssertLessThan(
                frame.mapping.axis.span,
                item.move * 3,
                "\(item.symbol) span \(frame.mapping.axis.span) flattened move \(item.move)"
            )
            let verticalMove = abs(frame.mapping.project(low).y - frame.mapping.project(high).y)
            XCTAssertGreaterThan(
                verticalMove,
                frame.mapping.innerHeight * 0.5,
                "\(item.symbol) vertical move \(verticalMove) too small in innerHeight \(frame.mapping.innerHeight)"
            )
        }
    }
}
