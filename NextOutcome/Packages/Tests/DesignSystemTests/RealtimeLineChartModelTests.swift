import XCTest
@testable import DesignSystem

final class RealtimeLineChartModelTests: XCTestCase {
    private func sample(_ t: Double, _ v: Double, gap: Bool = false) -> RealtimeChartSample {
        .init(timestamp: t, value: v, startsNewSegment: gap)
    }
    private func series(_ samples: [RealtimeChartSample], id: String = "a", version: UInt64 = 0) -> RealtimeChartSeries {
        .init(id: id, name: id.uppercased(), samples: samples, pointsVersion: version)
    }
    private func configuration(live: Bool = true, axis: RealtimeChartAxis = .fixed(min: 0, max: 100)) -> RealtimeChartConfiguration {
        .init(window: .fixed(start: 0, end: 30), axis: axis, isLive: live, staleAfter: 30)
    }
    private func model(_ samples: [RealtimeChartSample], config: RealtimeChartConfiguration? = nil, time: Double = 10) -> RealtimeLineChartModel {
        let config = config ?? configuration()
        let model = RealtimeLineChartModel(configuration: config)
        model.layout(width: 300, height: 120)
        model.update(series: [series(samples)], configuration: config, contextID: "round-a", time: time, monotonicTime: 0)
        return model
    }
    private func update(_ model: RealtimeLineChartModel, _ samples: [RealtimeChartSample], mono: Double,
                        time: Double = 10, config: RealtimeChartConfiguration? = nil, version: UInt64 = 0,
                        context: String = "round-a", active: Bool = true, reduced: Bool = false) {
        model.update(series: [series(samples, version: version)], configuration: config ?? model.configuration,
                     contextID: context, time: time, monotonicTime: mono, isActive: active, reduceMotion: reduced)
    }
    private var history: [RealtimeChartSample] { (0...10).map { sample(Double($0), Double($0)) } }

    func testSpotAxisPriceRelativeFloorIgnoresDistantReference() throws {
        var axis = SpotPriceChartAxis()
        axis.fit(low: 100_000, high: 100_000, latest: 100_000)
        let flat = try XCTUnwrap(axis.frame(at: 0, immediate: false))
        XCTAssertEqual(flat.span, 10.3, accuracy: 1e-8)
        axis.fit(low: 0.21, high: 0.21, latest: 0.21)
        XCTAssertEqual(try XCTUnwrap(axis.frame(at: 1, immediate: true)).span, 0.0103, accuracy: 1e-12)
        var config = configuration(axis: .spotPriceUSD)
        config.baseline = 99_950
        let chart = model([sample(10, 100_000)], config: config)
        let range = chart.frame(at: 0).mapping.axis
        XCTAssertEqual(range.lower, 99_949.25, accuracy: 1e-8)
        XCTAssertEqual(range.upper, 100_000.75, accuracy: 1e-8)

        config.baseline = 61_597
        let changingPrices = model([sample(10, 61_540), sample(11, 61_575)], config: config)
        let frame = changingPrices.frame(at: 0)
        XCTAssertEqual(frame.mapping.axis.lower, 61_539.145, accuracy: 1e-8)
        XCTAssertEqual(frame.mapping.axis.upper, 61_597.855, accuracy: 1e-8)
        XCTAssertTrue(frame.mapping.axis.lower < 61_540)
        XCTAssertTrue(frame.mapping.axis.upper > 61_597)
    }

    func testSpotAxisExpandsWithRecoveredTimeConstantAndWaitsBeforeNarrowing() throws {
        var axis = SpotPriceChartAxis()
        axis.fit(low: 100, high: 102, latest: 102)
        let first = try XCTUnwrap(axis.frame(at: 0, immediate: false))
        axis.fit(low: 100, high: 112, latest: 112)
        let expandingFactor = 1 - exp(-0.1 / 0.3)
        let expanded = try XCTUnwrap(axis.frame(at: 0.1, immediate: false))
        let expectedLower = first.lower + (99.82 - first.lower) * expandingFactor
        let expectedUpper = 112 + 0.015 * (112.18 - 99.82)
        XCTAssertEqual(expanded.lower, expectedLower, accuracy: 1e-9)
        XCTAssertEqual(expanded.upper, expectedUpper, accuracy: 1e-9)

        axis.fit(low: 105, high: 106, latest: 106)
        let waiting = try XCTUnwrap(axis.frame(at: 0.2, immediate: false))
        XCTAssertLessThan(waiting.lower, 104.985)
        XCTAssertGreaterThan(waiting.upper, 106.015)
        let beforeContract = try XCTUnwrap(axis.frame(at: 4.19, immediate: false))
        XCTAssertLessThan(beforeContract.lower, 104.985)
        let contracted = try XCTUnwrap(axis.frame(at: 4.29, immediate: false))
        let contractingFactor = 1 - exp(-0.1 / 1.2)
        XCTAssertEqual(contracted.lower, beforeContract.lower + (104.985 - beforeContract.lower) * contractingFactor, accuracy: 1e-9)
        XCTAssertLessThan(contracted.upper, beforeContract.upper)
    }

    func testConfiguredLiveAxisUsesHeadroomRatesAndMinimumSpan() throws {
        var axis = SpotPriceChartAxis()
        var config = RealtimeChartSpotAxisConfiguration(
            liveAxis: .init(headroom: 0.1, expandRate: 0.2, contractRate: 0.1, snap: 0, minimumSpan: 20))
        axis.fit(low: 100, high: 110, latest: 110, configuration: config)
        let first = try XCTUnwrap(axis.frame(at: 0, immediate: false))
        XCTAssertEqual(first, .init(lower: 93, upper: 117))

        axis.fit(low: 100, high: 120, latest: 120, configuration: config)
        let expanded = try XCTUnwrap(axis.frame(at: 0.1, immediate: false))
        let expansionFraction = 1 - pow(1 - 0.2, 6)
        XCTAssertEqual(expanded.lower, 93 + 5 * expansionFraction, accuracy: 1e-9)
        XCTAssertEqual(expanded.upper, 117 + 5 * expansionFraction, accuracy: 1e-9)

        config = .init(liveAxis: .init(headroom: 0.1, expandRate: 0.2, contractRate: 0.1, snap: 0, minimumSpan: 0))
        axis.fit(low: 105, high: 110, latest: 110, configuration: config)
        let waiting = try XCTUnwrap(axis.frame(at: 0.2, immediate: false))
        XCTAssertLessThan(waiting.lower, 104.5)
        XCTAssertGreaterThan(waiting.upper, 110.5)
        let beforeContract = try XCTUnwrap(axis.frame(at: 4.19, immediate: false))
        let contracted = try XCTUnwrap(axis.frame(at: 4.29, immediate: false))
        let contractionFraction = 1 - pow(1 - 0.1, 6)
        XCTAssertEqual(contracted.lower, beforeContract.lower + (104.5 - beforeContract.lower) * contractionFraction, accuracy: 1e-9)
        XCTAssertEqual(contracted.upper, beforeContract.upper + (110.5 - beforeContract.upper) * contractionFraction, accuracy: 1e-9)
    }

    func testPriceMappingUsesRecoveredVerticalPaddingAndNormalizedAxis() {
        let mapping = RealtimeChartMapping(time: .init(lower: 0, upper: 10),
                                          axis: .init(lower: 0, upper: 100),
                                          width: 300, height: 200, padding: 10)
        XCTAssertEqual(mapping.project(sample(5, 0)).y, 190, accuracy: 1e-9)
        XCTAssertEqual(mapping.project(sample(5, 25)).y, 145, accuracy: 1e-9)
        XCTAssertEqual(mapping.project(sample(5, 100)).y, 10, accuracy: 1e-9)
        let priceMapping = RealtimeChartMapping(time: mapping.time, axis: mapping.axis,
                                                width: mapping.width, height: mapping.height,
                                                padding: mapping.padding, clampsValuesToAxis: true)
        XCTAssertEqual(priceMapping.project(sample(5, -5)).y, 190, accuracy: 1e-9)
        XCTAssertEqual(priceMapping.project(sample(5, 105)).y, 10, accuracy: 1e-9)
    }

    func testSpotTipEasesWithoutChangingQuotesAndSnapsAfterGap() throws {
        let config = RealtimeChartConfiguration(window: .rolling(duration: 60), axis: .spotPriceUSD,
                                                easesLiveTip: true, staleAfter: nil, continuousLiveUpdates: true)
        let chart = model([sample(10, 100)], config: config)
        _ = chart.frame(at: 0)
        let quotes = [sample(10, 100), sample(10.12, 102)]
        update(chart, quotes, mono: 0.12, time: 10.12)
        let frame = chart.frame(at: 0.12)
        let displayed = try XCTUnwrap(frame.series.first?.visualTail)
        XCTAssertEqual(displayed.value, 100 + 2 * (1 - exp(-1.0)), accuracy: 1e-9)
        XCTAssertEqual(frame.series.first?.rawLatest, quotes.last)
        XCTAssertEqual(frame.series.first?.liveTip, displayed)
        XCTAssertEqual(try XCTUnwrap(frame.series.first?.head.last).y, frame.mapping.project(displayed).y, accuracy: 1e-9)
        XCTAssertEqual(chart.frame(at: 0.8).series.first?.visualTail?.value, 102)
    }

    func testSpotTipDoesNotEaseOrFollowCursorWithoutExplicitGate() throws {
        let config = RealtimeChartConfiguration(window: .rolling(duration: 60), axis: .spotPriceUSD,
                                                staleAfter: nil, continuousLiveUpdates: true)
        let chart = model([sample(10, 100)], config: config, time: 10)
        _ = chart.frame(at: 0)
        let quotes = [sample(10, 100), sample(10.8, 108)]
        update(chart, quotes, mono: 0.8, time: 10.8)

        let onReceipt = chart.frame(at: 0.8)
        XCTAssertEqual(onReceipt.series.first?.historicalPoints, quotes)
        XCTAssertEqual(onReceipt.series.first?.liveTarget, quotes.last)
        XCTAssertNil(onReceipt.series.first?.liveTip)
        XCTAssertEqual(onReceipt.series.first?.visualTail, quotes.last)

        let oneSecondLater = chart.frame(at: 1.8)
        XCTAssertEqual(oneSecondLater.series.first?.historicalPoints, quotes)
        XCTAssertEqual(oneSecondLater.series.first?.rawLatest, quotes.last)
        XCTAssertNil(oneSecondLater.series.first?.liveTip)
        XCTAssertEqual(oneSecondLater.series.first?.visualTail, quotes.last)
        XCTAssertGreaterThan(oneSecondLater.cursor, onReceipt.cursor)
    }

    func testSpotRoundWindowExpandsToCursorAndInspectionResumesFromHeldRange() throws {
        let config = RealtimeChartConfiguration(window: .since(start: 100), axis: .spotPriceUSD, liveEnd: 400,
            staleAfter: nil, continuousLiveUpdates: true, liveClockResumeDuration: 0.35)
        let chart = model([sample(100, 10)], config: config, time: 100)
        let opening = chart.frame(at: 0)
        XCTAssertEqual(opening.mapping.time, .init(lower: 99, upper: 100))
        let running = chart.frame(at: 30)
        XCTAssertEqual(running.mapping.time, .init(lower: 100, upper: 130))
        XCTAssertEqual(try XCTUnwrap(running.series.first?.head.last).x, running.mapping.width, accuracy: 1e-8)
        _ = chart.beginInspection(fraction: 0.5, at: 30)
        update(chart, [sample(100, 10), sample(150, 11)], mono: 50, time: 150)
        XCTAssertEqual(chart.frame(at: 50).mapping.time, running.mapping.time)
        chart.endInspection(at: 50)
        XCTAssertEqual(chart.frame(at: 50).mapping.time, running.mapping.time)
        XCTAssertEqual(chart.frame(at: 50.36).mapping.time.upper, 150.36, accuracy: 1e-8)
        XCTAssertEqual(chart.frame(at: 301).mapping.time, .init(lower: 100, upper: 400))
    }

    func testSpotSplineUsesLimitedPreviousSecantAndCurrentPriceSlope() throws {
        let a = RealtimeChartPoint(x: 0, y: 2), b = RealtimeChartPoint(x: 6, y: 8)
        let c = RealtimeChartPoint(x: 12, y: 2)
        let points = [a, b, c]
        let start = try XCTUnwrap(SpotPriceSpline.controls(in: points, endingAt: 1))
        XCTAssertEqual(start.0, .init(x: 2, y: 4))
        XCTAssertEqual(start.1, .init(x: 4, y: 6))
        let end = try XCTUnwrap(SpotPriceSpline.controls(in: points, endingAt: 2))
        XCTAssertEqual(end.0, .init(x: 8, y: 8))
        XCTAssertEqual(end.1, .init(x: 10, y: 4))
        let firstSegment = try XCTUnwrap(SpotPriceSpline.controls(in: [a, b], endingAt: 1))
        XCTAssertEqual(firstSegment.0, .init(x: 2, y: 4))
        XCTAssertEqual(firstSegment.1, .init(x: 4, y: 6))
        XCTAssertNil(SpotPriceSpline.controls(in: [a,.init(x: 1, y: 8),c], endingAt: 1))
        let split = [a, b, RealtimeChartPoint(x: 12, y: 2, startsNewSegment: true)]
        XCTAssertNotNil(SpotPriceSpline.controls(in: split, endingAt: 1))
        XCTAssertNil(SpotPriceSpline.controls(in: split, endingAt: 2))
    }

    func testSpotSplineHoldsFlatBeforeSparseQuoteDropAndKeepsOneContinuousCurve() throws {
        let points = [RealtimeChartPoint(x: 0, y: 10),
                      RealtimeChartPoint(x: 6, y: 10),
                      RealtimeChartPoint(x: 36, y: 40)]
        let controls = try XCTUnwrap(SpotPriceSpline.controls(in: points, endingAt: 2))
        XCTAssertEqual(controls.0, .init(x: 16, y: 10))
        XCTAssertEqual(controls.1, .init(x: 26, y: 30))
    }

    func testSpotSplineLimitsPreviousSlopeToThreeTimesCurrentSlope() throws {
        let points = [RealtimeChartPoint(x: 0, y: 0),
                      RealtimeChartPoint(x: 6, y: 60),
                      RealtimeChartPoint(x: 36, y: 90)]
        let controls = try XCTUnwrap(SpotPriceSpline.controls(in: points, endingAt: 2))
        XCTAssertEqual(controls.0.x, 16)
        XCTAssertEqual(controls.0.y, 90)
        XCTAssertEqual(controls.1, .init(x: 26, y: 80))
    }

    func testAssetReleaseFollowsMovingLiveClockWithRecoveredCubicTiming() {
        let config = RealtimeChartConfiguration(window: .rolling(duration: 10), axis: .fixed(min: 0, max: 100),
                                                 staleAfter: nil, liveClockResumeDuration: 0.35)
        let model = model(history, config: config)
        let held = model.frame(at: 0).mapping.time
        _ = model.beginInspection(fraction: 0.4, at: 0)
        update(model, history + [sample(30, 40)], mono: 20, time: 30)
        XCTAssertEqual(model.frame(at: 20).mapping.time, held)
        model.endInspection(at: 20)
        XCTAssertEqual(model.frame(at: 20).mapping.time, held)
        let quarter = model.frame(at: 20.0875)
        XCTAssertEqual(quarter.mapping.time.upper, 10 + (30.0875 - 10) * 0.0625, accuracy: 0.000001)
        XCTAssertEqual(quarter.driverMode, .transition)
        // A quote arriving mid-return must not restart the elapsed duration.
        update(model, history + [sample(30, 40), sample(30.175, 42)], mono: 20.175, time: 30.175)
        XCTAssertEqual(model.frame(at: 20.175).mapping.time.upper, 20.0875, accuracy: 0.000001)
        XCTAssertEqual(model.frame(at: 20.35).mapping.time.upper, 30.35, accuracy: 0.000001)
        XCTAssertNil(model.inspection)
    }

    func testAssetReleaseCanBeInterruptedFromItsCurrentVisualPosition() {
        let config = RealtimeChartConfiguration(window: .rolling(duration: 10), staleAfter: nil, liveClockResumeDuration: 0.35)
        let model = model(history, config: config)
        _ = model.beginInspection(fraction: 0.5, at: 0)
        update(model, history + [sample(20, 15)], mono: 10, time: 20)
        model.endInspection(at: 10)
        let halfway = model.frame(at: 10.175).mapping.time
        _ = model.beginInspection(fraction: 0.5, at: 10.175)
        XCTAssertEqual(model.frame(at: 11).mapping.time, halfway)
        model.endInspection(at: 11)
        XCTAssertEqual(model.frame(at: 11).mapping.time, halfway)
        XCTAssertEqual(model.frame(at: 11.35).mapping.time.upper, 21.35, accuracy: 0.000001)
    }

    func testAssetReleaseSettlesImmediatelyWithReducedMotionOrExpiredRound() {
        for expired in [false, true] {
            var config = RealtimeChartConfiguration(window: .rolling(duration: 10), staleAfter: nil, liveClockResumeDuration: 0.35)
            if expired { config.liveEnd = 15 }
            let model = model(history, config: config)
            _ = model.beginInspection(fraction: 0.5, at: 0)
            update(model, history + [sample(15, 20)], mono: 5, time: 15, reduced: !expired)
            model.endInspection(at: 5)
            let frame = model.frame(at: 5)
            XCTAssertEqual(frame.mapping.time.upper, 15, accuracy: 0.000001)
            XCTAssertEqual(frame.driverMode, .stopped)
        }
    }

    func testRecoveredGeometryFixtureAndUnclampedValues() {
        let map = RealtimeChartMapping(time: .init(lower: 100, upper: 200), axis: .init(lower: 10, upper: 20), width: 200, height: 100, padding: 8)
        XCTAssertEqual(map.project(sample(150, 15)), .init(x: 100, y: 50))
        XCTAssertEqual(map.project(sample(100, 20)), .init(x: 0, y: 8))
        XCTAssertEqual(map.project(sample(200, 10)), .init(x: 200, y: 92))
        XCTAssertEqual(map.project(sample(50, 25)).x, -100)
        XCTAssertEqual(map.project(sample(50, 25)).y, -34)
    }

    func testReferenceAffineEqualsDirectProjectionForTranslationScaleAndPadding() {
        let reference = RealtimeChartMapping(time: .init(lower: 100, upper: 200), axis: .init(lower: 10, upper: 20), width: 200, height: 100, padding: 8)
        let current = RealtimeChartMapping(time: .init(lower: 125, upper: 325), axis: .init(lower: -5, upper: 25), width: 340, height: 190, padding: 12)
        let transform = current.transform(from: reference)
        for input in [sample(100, 10), sample(150, 17), sample(230, 30, gap: true)] {
            let affine = transform.applying(to: reference.project(input)), direct = current.project(input)
            XCTAssertEqual(affine.x, direct.x, accuracy: 0.0000001)
            XCTAssertEqual(affine.y, direct.y, accuracy: 0.0000001)
            XCTAssertEqual(affine.startsNewSegment, direct.startsNewSegment)
        }
    }

    func testGeometryUsesOneMicroUnitMinimumAxisRange() {
        let map = RealtimeChartMapping(time: .init(lower: 0, upper: 1), axis: .init(lower: 0, upper: 0), width: 100, height: 100, padding: 10)
        XCTAssertEqual(map.project(sample(0.5, 0.0000005)).y, 50, accuracy: 0.0000001)
        let current = RealtimeChartMapping(time: .init(lower: 0, upper: 1), axis: .init(lower: 0.0000002, upper: 0.0000007), width: 200, height: 120, padding: 8)
        let affine = current.transform(from: map).applying(to: map.project(sample(0.5, 0.0000005)))
        let direct = current.project(sample(0.5, 0.0000005))
        XCTAssertEqual(affine.x, direct.x, accuracy: 0.0000001)
        XCTAssertEqual(affine.y, direct.y, accuracy: 0.0000001)
    }

    func testReducerUsesTimePixelsNotEqualSampleCounts() {
        var input = (0..<500).map { sample(Double($0) / 1000, 10) }
        input[1].value = -90; input[498].value = 150
        input.append(contentsOf: [sample(15, 14), sample(80, 12), sample(100, 13)])
        let reduced = RealtimeChartReducer.reduce(input, in: .init(lower: 0, upper: 100), pixelWidth: 10)
        XCTAssertEqual(reduced.first, input.first); XCTAssertEqual(reduced.last, input.last)
        XCTAssertTrue(reduced.contains(input[1])); XCTAssertTrue(reduced.contains(input[498]))
        XCTAssertTrue(reduced.contains(sample(15, 14))); XCTAssertTrue(reduced.contains(sample(80, 12)))
        XCTAssertLessThanOrEqual(reduced.count, 7)
        XCTAssertTrue(reduced.allSatisfy(input.contains))
    }

    func testReducerPreservesChronologicalMinMaxEvenWhenMaxPrecedesMin() {
        let input = [sample(0, 3), sample(0.01, 8), sample(0.02, -4), sample(0.03, 5), sample(1, 7)]
        let reduced = RealtimeChartReducer.reduce(input, in: .init(lower: 0, upper: 10), pixelWidth: 1)
        XCTAssertEqual(reduced, [input[0], input[1], input[2], input[4]])
    }

    func testReducerNeverJoinsSeparateSegmentsWithinSamePixel() {
        let input = [sample(0, 2), sample(0.01, 4), sample(0.02, 9, gap: true), sample(0.03, 7)]
        let reduced = RealtimeChartReducer.reduce(input, in: .init(lower: 0, upper: 100), pixelWidth: 1)
        XCTAssertEqual(reduced, input)
        XCTAssertTrue(reduced[2].startsNewSegment)
    }

    func testNormalizationSortsDeduplicatesAndKeepsInvalidDataGap() {
        let normalized = RealtimeChartReducer.normalized([sample(2, 2), sample(1, 1), sample(2, 3), sample(3, .nan), sample(4, 0), sample(10, -2)], maximumGap: 3)
        XCTAssertEqual(normalized.map(\.timestamp), [1, 2, 4, 10])
        XCTAssertEqual(normalized[1].value, 3)
        XCTAssertTrue(normalized[2].startsNewSegment); XCTAssertTrue(normalized[3].startsNewSegment)
        XCTAssertEqual(normalized[2].value, 0); XCTAssertEqual(normalized[3].value, -2)
    }

    func testVisibleNeighborsAreRealAndGapRemainsExplicit() {
        let input = [sample(0, 1), sample(1, 2), sample(9, 3, gap: true), sample(10, 4)]
        XCTAssertEqual(RealtimeChartReducer.visible(input, in: .init(lower: 3, upper: 7)), [input[1], input[2]])
    }

    func testFixedProbabilityAxisPreservesBothZeroAndOne() {
        let input = [sample(0, 0), sample(1, 1)]
        let model = model(input, config: configuration(live: false, axis: .fixed(min: 0, max: 1)), time: 1)
        let frame = model.frame(at: 0)
        XCTAssertEqual(frame.mapping.axis, .init(lower: 0, upper: 1))
        XCTAssertEqual(frame.series[0].body[0].y, 112)
        XCTAssertEqual(frame.series[0].body[1].y, 8)
        XCTAssertEqual(frame.series[0].rawLatest, input.last)
    }

    func testRollingProbabilityKeepsRealPredecessorAndConnectsBodyToLiveHeadAfterNextTick() throws {
        var config = RealtimeChartConfiguration(window: .rolling(duration: 300), axis: .fixed(min: 0, max: 1),
                                               lineStyle: .stepEnd, staleAfter: 15)
        config.presentation = .marketDetail
        let input = [sample(660, 0.2), sample(780, 0.3), sample(960, 0.4), sample(1020, 0.5)]
        let chart = model(input, config: config, time: 1020)
        let initial = chart.frame(at: 0)

        XCTAssertEqual(initial.mapping.time, .init(lower: 720, upper: 1020))
        XCTAssertEqual(initial.series[0].body, input.dropLast().map(initial.mapping.project))
        XCTAssertLessThan(try XCTUnwrap(initial.series[0].body.first).x, 0)
        XCTAssertGreaterThan(initial.series[0].body[1].x, 0)
        XCTAssertEqual(initial.series[0].head.first, initial.series[0].body.last)
        XCTAssertEqual(initial.series[0].head.last, initial.mapping.project(input.last!))

        let appended = input + [sample(1021, 0.6)]
        update(chart, appended, mono: 1, time: 1021)
        let next = chart.frame(at: 1)
        let projection = next.series[0]
        let body = projection.body.map(projection.bodyTransform.applying)

        XCTAssertEqual(next.mapping.time, .init(lower: 721, upper: 1021))
        let first = try XCTUnwrap(body.first)
        let last = try XCTUnwrap(body.last)
        let headStart = try XCTUnwrap(projection.head.first)
        XCTAssertEqual(first.x, next.mapping.project(input[0]).x, accuracy: 0.000001)
        XCTAssertEqual(first.y, next.mapping.project(input[0]).y, accuracy: 0.000001)
        XCTAssertEqual(last.x, next.mapping.project(input.last!).x, accuracy: 0.000001)
        XCTAssertEqual(last.y, next.mapping.project(input.last!).y, accuracy: 0.000001)
        XCTAssertEqual(headStart.x, last.x, accuracy: 0.000001)
        XCTAssertEqual(headStart.y, last.y, accuracy: 0.000001)
        XCTAssertEqual(projection.rawLatest, appended.last)
        XCTAssertTrue((body + projection.head).allSatisfy { !$0.startsNewSegment })
        XCTAssertEqual(chart.beginInspection(fraction: 0, at: 1)?.values.first?.sample, input[0])
    }

    func testStaticProbabilityClipsRealPredecessorAndAppendsSparseLiveSamplesContinuously() throws {
        var config = RealtimeChartConfiguration(window: .fixed(start: 720, end: 1080), axis: .fixed(min: 0, max: 1),
                                               isLive: false, lineStyle: .stepEnd)
        config.presentation = .marketDetail
        let history = [sample(660, 0.2), sample(780, 0.3), sample(960, 0.4)]
        let chart = model(history, config: config, time: 960)
        let initial = chart.frame(at: 0)

        XCTAssertEqual(initial.series[0].body, history.map(initial.mapping.project))
        XCTAssertLessThan(try XCTUnwrap(initial.series[0].body.first).x, 0)
        XCTAssertTrue(initial.series[0].head.isEmpty)

        let appended = history + [sample(1020, 0.5), sample(1080, 0.6)]
        update(chart, appended, mono: 1, time: 1080)
        let next = chart.frame(at: 1)

        XCTAssertEqual(next.mapping.time, .init(lower: 720, upper: 1080))
        XCTAssertEqual(next.series[0].bodyUpdate, .fold)
        XCTAssertEqual(next.series[0].body, appended.map(next.mapping.project))
        XCTAssertEqual(try XCTUnwrap(next.series[0].body.last).x, next.mapping.width)
        XCTAssertTrue(next.series[0].body.allSatisfy { !$0.startsNewSegment })
        XCTAssertTrue(next.series[0].head.isEmpty)
        XCTAssertEqual(chart.beginInspection(fraction: 0, at: 1)?.values.first?.sample, history[0])
    }

    func testAutomaticAxisAcceptsSignedAndZeroValuesCallerOwnsPriceFiltering() {
        let axis = RealtimeChartAxisCalculator.automatic(values: [-4, 0, 7, .nan], baseline: nil, policy: .init(paddingFraction: 0, minimumRelativeSpan: 0))
        XCTAssertEqual(axis, .init(lower: -4, upper: 7))
        XCTAssertNil(RealtimeChartAxisCalculator.automatic(values: [.nan, .infinity], baseline: 7, policy: .init()))
    }

    func testAutomaticAxisIncludesBenchmarkAndConstantValueHasFiniteSpan() {
        let axis = RealtimeChartAxisCalculator.automatic(values: [100, 101], baseline: 90, policy: .init(paddingFraction: 0, minimumRelativeSpan: 0))!
        XCTAssertEqual(axis.lower, 90); XCTAssertEqual(axis.upper, 101)
        let constant = RealtimeChartAxisCalculator.automatic(values: [0, 0], baseline: nil, policy: .init())!
        XCTAssertTrue(constant.lower.isFinite); XCTAssertTrue(constant.upper.isFinite)
        XCTAssertGreaterThanOrEqual(constant.upper - constant.lower, 0.000001)
    }

    func testNumericTicksHaveIndependentPrecisionForProbabilityAndPrice() {
        let probability = RealtimeChartAxisCalculator.ticks(in: .init(lower: 0, upper: 1))
        XCTAssertEqual(probability.map(\.value), [0, 0.5, 1])
        XCTAssertTrue(probability.allSatisfy { $0.precision == 1 })
        let price = RealtimeChartAxisCalculator.ticks(in: .init(lower: 1000, upper: 1200))
        XCTAssertTrue(price.allSatisfy { $0.precision == 0 })
        XCTAssertTrue(zip(price, price.dropFirst()).allSatisfy { $0.value < $1.value })
    }

    func testBodyVersionStaysStableAcrossQuotesAndManyFrames() {
        let model = model(history)
        let original = model.frame(at: 0).series[0]
        var input = history; input.append(sample(10.1, 13))
        update(model, input, mono: 0.1, time: 10.1)
        for index in 0...40 {
            let projection = model.frame(at: 0.1 + Double(index) / 120).series[0]
            XCTAssertEqual(projection.bodyVersion, original.bodyVersion)
            XCTAssertEqual(projection.body, original.body)
            XCTAssertEqual(projection.bodyUpdate, .unchanged)
        }
        XCTAssertNotEqual(model.frame(at: 0.4).series[0].head, original.head)
    }

    func testFoldingWaitsAtLeastOneSecondAndAppendsRatherThanRebuilds() {
        let model = model(history)
        let before = model.frame(at: 0).series[0]
        var input = history; input.append(sample(10.2, 20))
        update(model, input, mono: 0.2, time: 10.2)
        XCTAssertEqual(model.frame(at: 0.7).series[0].bodyVersion, before.bodyVersion)
        let folded = model.frame(at: 1.2).series[0]
        XCTAssertEqual(folded.bodyUpdate, .fold)
        XCTAssertEqual(folded.bodyBaseVersion, before.bodyVersion)
        XCTAssertEqual(folded.appendFromIndex, before.body.count)
        XCTAssertEqual(Array(folded.body.prefix(before.body.count)), before.body)
        XCTAssertGreaterThan(folded.body.count, before.body.count)
    }

    func testStaticHistoryAppendsConfirmedSamplesInsideTheExistingWindow() {
        let model = model(history, config: configuration(live: false))
        let before = model.frame(at: 0).series[0]
        let appended = history + [sample(11, 18), sample(12, 24)]

        update(model, appended, mono: 0.1)
        let after = model.frame(at: 0.1)

        XCTAssertEqual(after.series[0].rawLatest, appended.last)
        XCTAssertTrue(after.series[0].head.isEmpty)
        XCTAssertEqual(after.series[0].bodyUpdate, .fold)
        XCTAssertGreaterThan(after.series[0].bodyVersion, before.bodyVersion)
        XCTAssertEqual(after.series[0].body.last, after.mapping.project(appended.last!))
        XCTAssertEqual(Array(after.series[0].body.prefix(before.body.count)), before.body)
    }

    func testHistoricalMiddleCorrectionInvalidatesEvenWithVersionZeroAndSameEndpointsCount() {
        let model = model(history)
        let before = model.frame(at: 0).series[0]
        var corrected = history; corrected[4].value = 88
        update(model, corrected, mono: 0.1)
        let after = model.frame(at: 0.1).series[0]
        XCTAssertEqual(after.bodyUpdate, .rebuild)
        XCTAssertGreaterThan(after.bodyVersion, before.bodyVersion)
        XCTAssertTrue(after.body.contains(model.frame(at: 0.1).mapping.project(corrected[4])))
    }

    func testPointsVersionOnlyDoesNotNeedlesslyRebuildIdenticalBody() {
        let model = model(history)
        let before = model.frame(at: 0).series[0]
        update(model, history, mono: 0.1, version: 4)
        XCTAssertEqual(model.frame(at: 0.1).series[0].bodyVersion, before.bodyVersion)
    }

    func testPrependedSeedRebuildsAnchorsInsteadOfLosingOriginalPrefix() {
        let model = model(Array(history.dropFirst(2)))
        let before = model.frame(at: 0).series[0].bodyVersion
        update(model, history, mono: 0.1)
        let after = model.frame(at: 0.1)
        XCTAssertGreaterThan(after.series[0].bodyVersion, before)
        XCTAssertEqual(after.series[0].body.first, after.mapping.project(history[0]))
    }

    func testSmallAxisChangeUsesAffineWithoutBakingAndMajorChangeBakes() {
        var config = configuration(axis: .fixed(min: 0, max: 100)); config.axisTransitionDuration = 0
        let model = model(history, config: config)
        let before = model.frame(at: 0).series[0]
        config.axis = .fixed(min: 0, max: 100.5)
        update(model, history, mono: 0.1, config: config)
        let small = model.frame(at: 0.1)
        XCTAssertEqual(small.series[0].bodyVersion, before.bodyVersion)
        XCTAssertNotEqual(small.series[0].bodyTransform, .identity)
        let affine = small.series[0].bodyTransform.applying(to: small.series[0].body[4])
        XCTAssertEqual(affine.y, small.mapping.project(history[4]).y, accuracy: 0.000001)
        config.axis = .fixed(min: 0, max: 200)
        update(model, history, mono: 0.2, config: config)
        let baked = model.frame(at: 0.2)
        XCTAssertEqual(baked.series[0].bodyUpdate, .bake)
        XCTAssertGreaterThan(baked.series[0].bodyVersion, before.bodyVersion)
        XCTAssertEqual(baked.series[0].bodyReference, baked.mapping)
        XCTAssertEqual(baked.series[0].bodyTransform, .identity)
        XCTAssertEqual(baked.series[0].body[4].y, baked.mapping.project(history[4]).y, accuracy: 0.000001)
    }

    func testAutomaticAxisRetargetStartsContinuouslyAndRetainsExtreme() {
        let model = model(history, config: configuration(axis: .automatic(.init(minimumRelativeSpan: 0))))
        let before = model.frame(at: 0)
        var input = history; input.append(sample(10.1, 90))
        update(model, input, mono: 0.1, time: 10.1)
        let initial = model.frame(at: 0.1)
        XCTAssertEqual(initial.mapping.axis, before.mapping.axis)
        let later = model.frame(at: 0.5)
        XCTAssertGreaterThan(later.mapping.axis.upper, 90)
        XCTAssertEqual(later.series[0].rawLatest?.value, 90)
    }

    func testRemovingSeriesRecalculatesStaticAutomaticAxisWithoutAdvancingClock() {
        let config = configuration(live: false,
                                   axis: .automatic(.init(paddingFraction: 0, minimumRelativeSpan: 0)))
        let model = model(history, config: config)
        let retained = series(history)
        let removed = series([sample(0, -80), sample(10, 120)], id: "removed")
        model.update(series: [retained, removed], configuration: config,
                     contextID: "round-a", time: 10, monotonicTime: 0)
        XCTAssertEqual(model.frame(at: 0).mapping.axis, .init(lower: -80, upper: 120))

        model.update(series: [retained], configuration: config,
                     contextID: "round-a", time: 10, monotonicTime: 0)
        let frame = model.frame(at: 0)

        XCTAssertEqual(model.clock.elapsed, 0)
        XCTAssertEqual(frame.series.map(\.id), [retained.id])
        XCTAssertEqual(frame.mapping.axis, .init(lower: 0, upper: 10))
        XCTAssertEqual(frame.series[0].rawLatest, retained.samples.last)
        XCTAssertEqual(frame.driverMode, .stopped)
    }

    func testRemovingSeriesRetargetsLiveAutomaticAxisFromCurrentVisualRange() {
        let config = configuration(axis: .automatic(.init(paddingFraction: 0, minimumRelativeSpan: 0)))
        let model = model(history, config: config)
        let retained = series(history)
        let removed = series([sample(0, -80), sample(10, 120)], id: "removed")
        model.update(series: [retained, removed], configuration: config,
                     contextID: "round-a", time: 10, monotonicTime: 0)
        let before = model.frame(at: 0)

        model.update(series: [retained], configuration: config,
                     contextID: "round-a", time: 10, monotonicTime: 0)
        let initial = model.frame(at: 0)
        let settled = model.frame(at: config.axisTransitionDuration)

        XCTAssertEqual(initial.mapping.axis, before.mapping.axis)
        XCTAssertEqual(initial.driverMode, .transition)
        XCTAssertEqual(settled.mapping.axis, .init(lower: 0, upper: 10))
        XCTAssertEqual(settled.series[0].rawLatest, retained.samples.last)
    }

    func testLayoutAndWindowChangesClearBodyReferenceCache() {
        let model = model(history)
        let before = model.frame(at: 0).series[0].bodyVersion
        model.layout(width: 500, height: 200)
        let resized = model.frame(at: 0)
        XCTAssertGreaterThan(resized.series[0].bodyVersion, before)
        XCTAssertEqual(resized.series[0].bodyReference.width, 500)
        var config = model.configuration; config.window = .fixed(start: -10, end: 30)
        update(model, history, mono: 0.1, config: config)
        XCTAssertEqual(model.frame(at: 0.1).series[0].bodyUpdate, .rebuild)
    }

    func testTailHasExactlyOneVisualInterpolationAndRawReadoutNeverChanges() {
        let model = model([sample(9, 10), sample(10, 20)])
        _ = model.frame(at: 0)
        let input = [sample(9, 10), sample(10, 20), sample(10.1, 40)]
        update(model, input, mono: 0.1, time: 10.1)
        let beginning = model.frame(at: 0.1).series[0]
        XCTAssertEqual(beginning.visualTail?.value, 20)
        XCTAssertEqual(beginning.rawLatest?.value, 40)
        let middle = model.frame(at: 0.21).series[0]
        XCTAssertEqual(middle.visualTail?.value ?? 0, 30, accuracy: 0.000001)
        XCTAssertEqual(middle.rawLatest, input.last)
        XCTAssertEqual(model.frame(at: 0.4).series[0].visualTail?.value, 40)
    }

    func testTailRetargetPreservesVisualPositionAndSignedVelocity() {
        let model = model([sample(9, 10), sample(10, 20)])
        _ = model.frame(at: 0)
        var input = [sample(9, 10), sample(10, 20), sample(10.1, 40)]
        update(model, input, mono: 0.1, time: 10.1)
        let previous = model.frame(at: 0.18).series[0].visualTail!.value
        let minus = model.frame(at: 0.1799).series[0].visualTail!.value // backwards monotonic calls do not rewind
        XCTAssertEqual(previous, minus)
        input.append(sample(10.18, 5))
        update(model, input, mono: 0.18, time: 10.18)
        XCTAssertEqual(model.frame(at: 0.18).series[0].visualTail!.value, previous, accuracy: 0.000001)
        XCTAssertGreaterThan(model.frame(at: 0.18001).series[0].visualTail!.value, previous)
        XCTAssertEqual(model.frame(at: 0.5).series[0].visualTail?.value, 5)
    }

    func testNewDataGapStartsNewTailWithoutInterpolatingAcrossGap() {
        var config = configuration(); config.maximumGap = 2
        let model = model([sample(9, 10), sample(10, 20)], config: config)
        _ = model.frame(at: 0)
        update(model, [sample(9, 10), sample(10, 20), sample(20, 60)], mono: 0.1, time: 20)
        let frame = model.frame(at: 0.1)
        XCTAssertEqual(frame.series[0].visualTail?.value, 60)
        XCTAssertTrue(frame.series[0].visualTail?.startsNewSegment ?? false)
        XCTAssertTrue(frame.series[0].head.last?.startsNewSegment ?? false)
    }

    func testTwoSeriesTailTransitionsAreIndependentAndIdentitySurvivesReorder() {
        let config = configuration()
        let model = RealtimeLineChartModel(configuration: config); model.layout(width: 300, height: 120)
        let a = series([sample(10, 10)], id: "asset-a"), b = series([sample(10, 80)], id: "asset-b")
        model.update(series: [a, b], configuration: config, contextID: "round-a", time: 10, monotonicTime: 0)
        _ = model.frame(at: 0)
        var nextA = a; nextA.samples.append(sample(10.1, 30))
        model.update(series: [b, nextA], configuration: config, contextID: "round-a", time: 10.1, monotonicTime: 0.1)
        let frame = model.frame(at: 0.21)
        XCTAssertEqual(frame.series.map(\.id), ["asset-b", "asset-a"])
        XCTAssertEqual(frame.series[0].visualTail?.value, 80)
        XCTAssertEqual(frame.series[1].visualTail?.value ?? 0, 20, accuracy: 0.000001)
    }

    func testInspectionReturnsGenuineNearestRawForEachSeriesNotTweenValues() {
        let config = configuration(axis: .fixed(min: 0, max: 1))
        let model = RealtimeLineChartModel(configuration: config); model.layout(width: 300, height: 120)
        let a = series([sample(0, 0), sample(10, 1)], id: "a"), b = series([sample(0, 0.8), sample(9, 0.2)], id: "b")
        model.update(series: [a, b], configuration: config, contextID: "round-a", time: 10, monotonicTime: 0)
        let inspection = model.beginInspection(fraction: 9.5 / 30, at: 0)!
        XCTAssertEqual(inspection.values[0].sample, a.samples[1]); XCTAssertEqual(inspection.values[1].sample, b.samples[1])
        XCTAssertEqual(inspection.values.map(\.id), ["a", "b"])
        XCTAssertNotEqual(inspection.values[0].sample?.value, 0.95)
    }

    func testInspectionInsideGapIsUnavailableAndExactGapEndpointIsReal() {
        let model = model([sample(1, 10), sample(9, 90, gap: true)])
        XCTAssertNil(model.beginInspection(fraction: 5.0 / 30, at: 0)?.values[0].sample)
        XCTAssertEqual(model.inspect(fraction: 9.0 / 30)?.values[0].sample, sample(9, 90, gap: true))
    }

    func testMarketDetailInspectionUsesCausalObservationsAtOneCursorTime() {
        var config = configuration(axis: .fixed(min: 0, max: 1))
        config.presentation = .marketDetail
        config.lineStyle = .stepEnd
        let model = RealtimeLineChartModel(configuration: config)
        model.layout(width: 390, height: 206)
        let a = series([sample(0, 0.4), sample(10, 0.6)], id: "a")
        let b = series([sample(3, 0.7), sample(9, 0.3)], id: "b")
        model.update(series: [a, b], configuration: config, contextID: "nba", time: 10, monotonicTime: 0)
        let inspection = model.beginInspection(fraction: 8.5 / 30, at: 0)!
        XCTAssertEqual(inspection.timestamp, 8.5, accuracy: 0.000001)
        XCTAssertEqual(inspection.values[0].sample, a.samples[0])
        XCTAssertEqual(inspection.values[1].sample, b.samples[0])
        XCTAssertEqual(model.inspect(fraction: 10.0 / 30)?.values[0].sample, a.samples[1])
        XCTAssertNil(model.inspect(fraction: 2.0 / 30)?.values[1].sample)
    }

    func testMarketDetailInspectionRespectsGapsAndPresentationChangeClearsInspection() {
        var config = configuration(axis: .fixed(min: 0, max: 1))
        config.presentation = .marketDetail
        let input = series([sample(1, 0.2), sample(9, 0.8, gap: true)])
        let model = RealtimeLineChartModel(configuration: config)
        model.layout(width: 390, height: 206)
        model.update(series: [input], configuration: config, contextID: "nba", time: 10, monotonicTime: 0)
        XCTAssertNil(model.beginInspection(fraction: 8.5 / 30, at: 0)?.values[0].sample)
        XCTAssertEqual(model.inspect(fraction: 9.0 / 30)?.values[0].sample, input.samples[1])
        config.presentation = .standard
        model.update(series: [input], configuration: config, contextID: "nba", time: 10, monotonicTime: 0.1)
        XCTAssertNil(model.inspection)
        XCTAssertEqual(model.beginInspection(fraction: 9.5 / 30, at: 0.1)?.values[0].sample, input.samples[1])
    }

    func testPointAdjacentLabelsKeepTheirPositionsWhenSourceOrderDiffersFromYOrder() {
        let bounds = CGRect(x: 0, y: 24, width: 390, height: 206)
        let upper = CGRect(x: 300, y: 40, width: 70, height: 24)
        let lower = CGRect(x: 300, y: 170, width: 70, height: 24)

        let resolved = RealtimeChartInspectionLabelLayout.resolve([lower, upper], in: bounds)

        XCTAssertEqual(resolved, [lower, upper])
        XCTAssertTrue(resolved.allSatisfy { bounds.contains($0) })
    }

    func testMarketDetailCapsulesAtSamePointRemainSeparatedAndClampedAtBothEdges() {
        let bounds = CGRect(x: 0, y: 24, width: 390, height: 206)
        for cursor in [CGFloat(0), CGFloat(390)] {
            let preferred = (0..<4).map { index in
                CGRect(x: cursor - CGFloat(120 + index * 15) - 10, y: 214, width: CGFloat(120 + index * 15), height: 26)
            }
            let resolved = RealtimeChartInspectionLabelLayout.resolve(preferred, in: bounds)
            XCTAssertEqual(resolved.count, 4)
            for rect in resolved { XCTAssertTrue(bounds.contains(rect)) }
            for (first, second) in zip(resolved, resolved.dropFirst()) {
                XCTAssertLessThanOrEqual(first.maxY + 4, second.minY)
                XCTAssertFalse(first.intersects(second))
            }
        }
    }

    func testMarketDetailCapsulesFitShortPlotsAndOversizedText() {
        let bounds = CGRect(x: 0, y: 24, width: 180, height: 60)
        let preferred = Array(repeating: CGRect(x: -80, y: -5, width: 280, height: 26), count: 4)
        let resolved = RealtimeChartInspectionLabelLayout.resolve(preferred, in: bounds)
        for rect in resolved { XCTAssertTrue(bounds.contains(rect)) }
        for (first, second) in zip(resolved, resolved.dropFirst()) { XCTAssertFalse(first.intersects(second)) }
    }

    func testMarketDetailBadgesFlipTogetherWhenOnlyTheShorterNamesFitOnTheLeft() {
        let bounds = CGRect(x: 0, y: 24, width: 390, height: 206)
        let preferred = [120, 170, 140, 110].map {
            CGRect(x: 0, y: 170, width: CGFloat($0), height: 24)
        }
        let cursor: CGFloat = 150
        let resolved = RealtimeChartInspectionLabelLayout.resolve(preferred, in: bounds, cursorX: cursor, gap: 6)

        for rect in resolved {
            XCTAssertEqual(rect.minX, cursor + 10)
            XCTAssertTrue(bounds.contains(rect))
        }
        for (first, second) in zip(resolved, resolved.dropFirst()) {
            XCTAssertGreaterThanOrEqual(second.minY - first.maxY, 6)
        }
    }

    func testMarketDetailBadgesShareTheCursorEdgeOnBothSides() {
        let bounds = CGRect(x: 0, y: 24, width: 390, height: 206)
        let preferred = [120, 170, 140, 110].map {
            CGRect(x: 0, y: 210, width: CGFloat($0), height: 24)
        }
        for cursor in [CGFloat(0), CGFloat(390)] {
            let resolved = RealtimeChartInspectionLabelLayout.resolve(preferred, in: bounds, cursorX: cursor, gap: 6)
            for rect in resolved {
                XCTAssertTrue(bounds.contains(rect))
                if cursor == 0 { XCTAssertEqual(rect.minX, cursor + 10) }
                else { XCTAssertEqual(rect.maxX, cursor - 10) }
            }
        }
    }

    func testInspectionFreezesMappingBodyAndTailWhileInputBuffersThenReleasesLive() {
        var config = configuration(); config.window = .rolling(duration: 10)
        let model = model(history, config: config)
        let original = model.frame(at: 0)
        _ = model.beginInspection(fraction: 0.5, at: 0)
        var input = history; input.append(sample(20, 60))
        update(model, input, mono: 10, time: 20)
        let frozen = model.frame(at: 10)
        XCTAssertEqual(frozen.mapping, original.mapping)
        XCTAssertEqual(frozen.series[0].body, original.series[0].body)
        XCTAssertEqual(frozen.series[0].visualTail, original.series[0].visualTail)
        XCTAssertEqual(frozen.driverMode, .stopped)
        model.endInspection(at: 10)
        let first = model.frame(at: 10)
        XCTAssertEqual(first.mapping, original.mapping)
        XCTAssertEqual(first.series[0].rawLatest, input.last)
        XCTAssertNil(first.inspection)
        let released = model.frame(at: 10.6)
        XCTAssertEqual(released.mapping.time.upper, 20.6, accuracy: 0.000001)
        XCTAssertEqual(released.series[0].visualTail?.value, 60)
        XCTAssertNotEqual(released.driverMode, .transition)
    }

    func testHeldInspectionKeepsItsDomainWhileNewQuotesExtendTheSameRange() throws {
        var config = configuration(live: false)
        config.presentation = .marketDetail
        let chart = model(history, config: config)
        let original = chart.frame(at: 0)
        let selection = try XCTUnwrap(chart.beginInspection(fraction: 0.5, at: 0))
        var input = history + [sample(31, 60)]
        config.window = .fixed(start: 0, end: 40)
        update(chart, input, mono: 1, time: 31, config: config)
        input.append(sample(32, 80))
        config.window = .fixed(start: -5, end: 45)
        update(chart, input, mono: 2, time: 32, config: config)

        let held = chart.frame(at: 2)
        XCTAssertEqual(held.inspection, selection)
        XCTAssertEqual(held.mapping, original.mapping)
        XCTAssertEqual(held.series[0].body, original.series[0].body)
        XCTAssertEqual(chart.inspect(fraction: 2)?.timestamp, original.mapping.time.upper)
        XCTAssertEqual(chart.inspection?.values[0].sample, history.last)
        XCTAssertEqual(chart.inspect(fraction: 0.2)?.timestamp, 6)

        chart.endInspection(at: 2)

        XCTAssertNil(chart.inspection)
        XCTAssertEqual(chart.frame(at: 2).series[0].rawLatest, input.last)
        let resumed = chart.frame(at: 3)
        XCTAssertEqual(resumed.mapping.time, .init(lower: -5, upper: 45))
        XCTAssertEqual(resumed.series[0].rawLatest, input.last)
        XCTAssertEqual(resumed.series[0].visualTail?.value, 80)
    }

    func testSelectedRangeChangeClearsHeldInspectionAndDiscardsItsPendingSeries() {
        let chart = model(history)
        _ = chart.beginInspection(fraction: 0.5, at: 0)
        var config = configuration()
        config.window = .fixed(start: 0, end: 40)
        update(chart, history + [sample(31, 60)], mono: 1, time: 31, config: config)
        config.window = .fixed(start: -100, end: 40)
        let selectedRange = [sample(-90, 20), sample(32, 30)]

        update(chart, selectedRange, mono: 2, time: 32, config: config, context: "round-a:one-hour")

        let frame = chart.frame(at: 2)
        XCTAssertNil(frame.inspection)
        XCTAssertEqual(frame.series[0].rawLatest, selectedRange.last)
        XCTAssertEqual(frame.mapping.time, .init(lower: -100, upper: 40))
        XCTAssertFalse(frame.series[0].body.contains { $0.y == frame.mapping.project(sample(31, 60)).y })
    }

    func testChangingRollingDurationCancelsInspection() {
        var config = configuration()
        config.window = .rolling(duration: 10)
        let chart = model(history, config: config)
        _ = chart.beginInspection(fraction: 0.5, at: 0)
        config.window = .rolling(duration: 30)

        update(chart, history, mono: 1, config: config)

        XCTAssertNil(chart.inspection)
    }

    func testCancelledInspectionAppliesBufferedQuotesAndLatestDomain() {
        let chart = model(history)
        _ = chart.beginInspection(fraction: 0.5, at: 0)
        let input = history + [sample(31, 60), sample(32, 80)]
        var config = configuration()
        config.window = .fixed(start: -5, end: 45)
        update(chart, input, mono: 1, time: 32, config: config)

        chart.cancelInspection()

        XCTAssertNil(chart.inspection)
        XCTAssertEqual(chart.frame(at: 1).series[0].rawLatest, input.last)
        XCTAssertEqual(chart.frame(at: 2).mapping.time, .init(lower: -5, upper: 45))
        XCTAssertEqual(chart.frame(at: 2).series[0].visualTail?.value, 80)
    }

    func testReleaseStartsFromExactTailFrozenMidTransition() {
        let model = model([sample(9, 10), sample(10, 20)])
        _ = model.frame(at: 0)
        var input = [sample(9, 10), sample(10, 20), sample(10.1, 40)]
        update(model, input, mono: 0.1, time: 10.1)
        let visual = model.frame(at: 0.18).series[0].visualTail!
        _ = model.beginInspection(fraction: 0.3, at: 0.18)
        input.append(sample(12, 80)); update(model, input, mono: 2, time: 12)
        model.endInspection(at: 2)
        XCTAssertEqual(model.frame(at: 2).series[0].visualTail?.value ?? 0, visual.value, accuracy: 0.000001)
    }

    func testContextResetDiscardsInspectionPendingInputAndOldTail() {
        let model = model(history)
        _ = model.beginInspection(fraction: 0.5, at: 0)
        update(model, history + [sample(20, 99)], mono: 1, time: 20)
        update(model, [sample(100, 4)], mono: 2, time: 100, context: "round-b")
        let frame = model.frame(at: 2)
        XCTAssertNil(frame.inspection); XCTAssertEqual(frame.series[0].rawLatest, sample(100, 4))
        XCTAssertEqual(frame.series[0].visualTail?.value, 4)
        XCTAssertFalse(frame.series[0].head.contains { $0.y == frame.mapping.project(sample(20, 99)).y })
    }

    func testCancelInspectionAppliesLatestBufferAndClearsSelection() {
        let model = model(history)
        _ = model.beginInspection(fraction: 0.5, at: 0)
        update(model, history + [sample(11, 22)], mono: 1, time: 11)
        model.cancelInspection()
        let frame = model.frame(at: 1)
        XCTAssertNil(frame.inspection); XCTAssertEqual(frame.series[0].rawLatest, sample(11, 22))
        XCTAssertEqual(frame.series[0].visualTail?.value, 22)
    }

    func testMonotonicClockCorrectionsPauseResumeAndBackwardsTick() {
        var clock = RealtimeChartClock()
        clock.reset(time: 100, monotonicTime: 5, isActive: true)
        clock.advance(to: 6); XCTAssertEqual(clock.displayTime, 101); XCTAssertEqual(clock.elapsed, 1)
        clock.update(time: 90, monotonicTime: 6, isActive: true); XCTAssertEqual(clock.displayTime, 101)
        clock.advance(to: 5); XCTAssertEqual(clock.displayTime, 101); XCTAssertEqual(clock.elapsed, 1)
        clock.update(time: 101, monotonicTime: 7, isActive: false)
        clock.advance(to: 100); XCTAssertEqual(clock.displayTime, 102); XCTAssertEqual(clock.elapsed, 2)
        clock.update(time: 150, monotonicTime: 100, isActive: true)
        clock.advance(to: 100.5); XCTAssertEqual(clock.elapsed, 2.5); XCTAssertEqual(clock.displayTime, 150.5)
    }

    func testPauseDoesNotConsumeTimeOrKeepDriverRunning() {
        var config = configuration(); config.window = .rolling(duration: 10)
        let model = model(history, config: config)
        let before = model.frame(at: 0)
        model.pause(at: 0)
        let paused = model.frame(at: 50)
        XCTAssertEqual(paused.mapping, before.mapping); XCTAssertEqual(paused.driverMode, .stopped)
        XCTAssertEqual(model.clock.elapsed, 0)
        update(model, history, mono: 50, time: 60, active: true)
        XCTAssertEqual(model.clock.elapsed, 0)
        XCTAssertEqual(model.clock.displayTime, 60)
    }

    func testReduceMotionSettlesTailAxisAndViewportAndStopsDriver() {
        let model = model(history, config: configuration(axis: .automatic()))
        _ = model.frame(at: 0)
        let input = history + [sample(10.1, 90)]
        update(model, input, mono: 0.1, time: 10.1)
        _ = model.frame(at: 0.1)
        update(model, input, mono: 0.15, time: 10.15, reduced: true)
        let reduced = model.frame(at: 0.15)
        XCTAssertEqual(reduced.series[0].visualTail?.value, 90)
        XCTAssertGreaterThan(reduced.mapping.axis.upper, 90)
        XCTAssertEqual(reduced.driverMode, .stopped)
        update(model, input, mono: 0.16, time: 10.16, reduced: false)
        XCTAssertNotEqual(model.frame(at: 0.16).driverMode, .transition)
    }

    func testClosedChartIsStationaryAndDoesNotInventSamples() {
        let config = configuration(live: false)
        let model = model(history, config: config)
        let before = model.frame(at: 0), later = model.frame(at: 100)
        XCTAssertEqual(before.mapping, later.mapping); XCTAssertEqual(before.series[0].body, later.series[0].body)
        XCTAssertEqual(later.driverMode, .stopped); XCTAssertTrue(later.series[0].head.isEmpty)
        XCTAssertEqual(later.series[0].rawLatest, history.last)
    }

    func testLiveEndBoundsRollingViewportAndStopsWithoutClosingSample() {
        var config = configuration(); config.window = .rolling(duration: 10); config.liveEnd = 12
        let model = model(history, config: config)
        _ = model.frame(at: 0)
        let ended = model.frame(at: 3)
        XCTAssertEqual(ended.mapping.time.upper, 12)
        XCTAssertEqual(ended.driverMode, .stopped)
        XCTAssertEqual(ended.series[0].rawLatest?.timestamp, 10)
        XCTAssertEqual(ended.series[0].visualTail?.timestamp, 10)
        XCTAssertEqual(model.frame(at: 50).mapping, ended.mapping)
    }

    func testStaleStopsAtConfiguredBoundAndNeverExtendsTailWithFakePoint() {
        var config = configuration(); config.window = .rolling(duration: 10); config.staleAfter = 2
        let model = model(history, config: config)
        _ = model.frame(at: 0)
        let stale = model.frame(at: 5)
        XCTAssertTrue(stale.isStale)
        XCTAssertEqual(stale.series[0].rawLatest?.timestamp, 10)
        XCTAssertEqual(stale.series[0].visualTail?.timestamp, 10)
        let settled = model.frame(at: 5.6)
        XCTAssertEqual(settled.driverMode, .stopped)
        XCTAssertEqual(settled.mapping.time.upper, 12)
        XCTAssertEqual(model.frame(at: 100).mapping, settled.mapping)
        XCTAssertEqual(model.frame(at: 100).series[0].rawLatest, history.last)
    }

    func testEmptyDataDoesNotSynthesizeQuoteOrBaselineHistory() {
        var config = configuration(); config.baseline = 35
        let model = model([], config: config)
        let frame = model.frame(at: 0)
        XCTAssertTrue(frame.series[0].body.isEmpty); XCTAssertTrue(frame.series[0].head.isEmpty)
        XCTAssertNil(frame.series[0].rawLatest); XCTAssertNil(frame.series[0].visualTail)
        XCTAssertEqual(frame.driverMode, .stopped)
    }

    func testCompactAndStaticConfigurationsKeepSameProductionProjection() {
        let config = RealtimeChartConfiguration.sparkline(window: .fixed(start: 0, end: 10), axis: .fixed(min: 0, max: 100))
        XCTAssertFalse(config.isLive); XCTAssertFalse(config.showsAxes); XCTAssertFalse(config.allowsInspection)
        let model = model(history, config: config)
        XCTAssertEqual(model.frame(at: 0).series[0].body.last?.x, 300)
        XCTAssertNil(model.beginInspection(fraction: 0.5, at: 0))
    }

    func testGestureLeaseRestoresAllOriginalCombinationsIncludingInitiallyDisabled() {
        for mask in 0..<8 {
            var scroll = mask & 1 != 0, pan = mask & 2 != 0, pop = mask & 4 != 0
            let expected = [scroll, pan, pop]
            let lease = RealtimeChartGestureLease()
            lease.acquire([
                .init(read: { scroll }, write: { scroll = $0; pan = $0 }),
                .init(read: { pan }, write: { pan = $0 }),
                .init(read: { pop }, write: { pop = $0 })
            ])
            XCTAssertEqual([scroll, pan, pop], [false, false, false])
            lease.restore(); XCTAssertEqual([scroll, pan, pop], expected)
            lease.restore(); XCTAssertEqual([scroll, pan, pop], expected)
            XCTAssertFalse(lease.isAcquired)
        }
    }

    func testGestureLeaseAcquireIsIdempotentAndReusableAfterCancel() {
        var flag = true
        let lease = RealtimeChartGestureLease(), value = RealtimeChartGestureLease.Flag(read: { flag }, write: { flag = $0 })
        lease.acquire([value]); lease.acquire([value]); lease.restore(); XCTAssertTrue(flag)
        flag = false; lease.acquire([value]); lease.restore(); XCTAssertFalse(flag)
    }

    func testRepeatedIdenticalServerAnchorDoesNotResetMonotonicDisplayTime() {
        var config = configuration(); config.window = .rolling(duration: 10)
        let model = model(history, config: config)
        _ = model.frame(at: 0)
        for tick in 1...20 {
            let mono = Double(tick) / 10
            update(model, history, mono: mono, time: 10)
            let frame = model.frame(at: mono)
            XCTAssertEqual(model.clock.displayTime, 10 + mono, accuracy: 0.000001)
            XCTAssertEqual(frame.mapping.time.upper, 10 + mono, accuracy: 0.000001)
        }
    }

    func testInactiveQuotesRemainRawAndResumeUsesOwnerTrueAnchorWithoutConsumingPause() {
        var config = configuration(); config.window = .rolling(duration: 10); config.staleAfter = nil
        let model = model(history, config: config)
        _ = model.frame(at: 0.5); model.pause(at: 0.5)
        let input = history + [sample(20, 40)]
        update(model, input, mono: 10, time: 20, active: false)
        let inactive = model.frame(at: 100)
        XCTAssertEqual(inactive.driverMode, .stopped)
        XCTAssertEqual(inactive.series[0].rawLatest, input.last)
        XCTAssertEqual(inactive.series[0].visualTail?.value, 40)
        XCTAssertEqual(model.clock.elapsed, 0.5, accuracy: 0.000001)
        // Same source anchor + receipt elapsed is calibrated by the renderer on re-entry.
        update(model, input, mono: 100, time: 110, active: true)
        XCTAssertEqual(model.clock.displayTime, 110)
        XCTAssertEqual(model.clock.elapsed, 0.5, accuracy: 0.000001)
        let resumed = model.frame(at: 100.5)
        XCTAssertEqual(resumed.series[0].rawLatest, input.last)
        XCTAssertEqual(resumed.series[0].visualTail?.timestamp, 20)
        XCTAssertEqual(model.clock.elapsed, 1, accuracy: 0.000001)
    }

    func testZoomOutPreparesRealHistoryBeforeItEntersTransitioningViewport() {
        let input = (-20...10).map { sample(Double($0), Double($0 + 30)) }
        var config = configuration()
        let model = model(input, config: config)
        let original = model.frame(at: 0)
        XCTAssertGreaterThan(original.series[0].body.first!.x, -200)
        config.window = .fixed(start: -20, end: 30)
        update(model, input, mono: 0.1, config: config)
        _ = model.frame(at: 0.1)
        let expanded = model.frame(at: 0.5)
        let first = expanded.series[0].bodyTransform.applying(to: expanded.series[0].body.first!)
        XCTAssertEqual(first.x, 0, accuracy: 0.000001)
        XCTAssertEqual(first.y, expanded.mapping.project(input[0]).y, accuracy: 0.000001)
    }

    func testScrubIntentExactTimerAndEarlyHorizontalThresholds() {
        var timer = RealtimeChartScrubIntent(at: 0)
        XCTAssertEqual(timer.update(horizontal: 0, vertical: 0, at: 0.119), .pending)
        XCTAssertEqual(timer.update(horizontal: 0, vertical: 0, at: 0.12), .inspecting)
        var horizontal = RealtimeChartScrubIntent(at: 0)
        XCTAssertEqual(horizontal.update(horizontal: 15, vertical: 0, at: 0.01), .pending)
        XCTAssertEqual(horizontal.update(horizontal: -15.01, vertical: 2, at: 0.02), .inspecting)
        var diagonal = RealtimeChartScrubIntent(at: 0)
        XCTAssertEqual(diagonal.update(horizontal: 20, vertical: 19, at: 0.01), .pending)
        var vertical = RealtimeChartScrubIntent(at: 0)
        XCTAssertEqual(vertical.update(horizontal: 1, vertical: -16, at: 0.01), .scrolling)
        XCTAssertEqual(vertical.update(horizontal: 30, vertical: 0, at: 1), .scrolling)
    }

    func testActiveScrubKeepsInspectionAcrossEveryPlotEdgeUntilRelease() throws {
        let plot = CGRect(x: 20, y: 24, width: 300, height: 200)
        var intent = RealtimeChartScrubIntent(at: 0)
        XCTAssertNil(intent.inspectionFraction(at: CGPoint(x: 170, y: 124), in: plot))
        XCTAssertEqual(intent.update(horizontal: 16, vertical: 0, at: 0.02), .inspecting)
        let chart = model(history)
        let began = try XCTUnwrap(intent.inspectionFraction(at: CGPoint(x: 170, y: 124), in: plot))
        XCTAssertNotNil(chart.beginInspection(fraction: began, at: 0))

        for (point, fraction) in [
            (CGPoint(x: -100, y: 124), 0.0),
            (CGPoint(x: 500, y: 124), 1.0),
            (CGPoint(x: 170, y: -100), 0.5),
            (CGPoint(x: 170, y: 500), 0.5),
            (CGPoint(x: 80, y: 124), 0.2)
        ] {
            let resolved = try XCTUnwrap(intent.inspectionFraction(at: point, in: plot))
            XCTAssertEqual(resolved, fraction, accuracy: 0.000001)
            XCTAssertNotNil(chart.inspect(fraction: resolved))
            XCTAssertNotNil(chart.frame(at: 1).inspection)
        }
        chart.endInspection(at: 2)
        XCTAssertNil(chart.frame(at: 2).inspection)
    }

    func testVerticalScrollNeverAcquiresAnInspectionFraction() {
        let plot = CGRect(x: 0, y: 0, width: 300, height: 200)
        var intent = RealtimeChartScrubIntent(at: 0)
        XCTAssertEqual(intent.update(horizontal: 0, vertical: 16, at: 0.02), .scrolling)
        XCTAssertNil(intent.inspectionFraction(at: CGPoint(x: 150, y: 400), in: plot))
        XCTAssertEqual(intent.update(horizontal: 400, vertical: 200, at: 1), .scrolling)
        XCTAssertNil(intent.inspectionFraction(at: CGPoint(x: 400, y: 150), in: plot))
    }

    func testMarketDetailHeldScrubKeepsFrozenQuotesThroughOutsideMovesAndRapidReversal() throws {
        let plot = CGRect(x: 20, y: 24, width: 300, height: 200)
        var config = configuration(axis: .fixed(min: 0, max: 1))
        config.presentation = .marketDetail
        let observations = [sample(0, 0.1), sample(10, 0.2), sample(20, 0.3), sample(30, 0.4)]
        let chart = model(observations, config: config, time: 30)
        var intent = RealtimeChartScrubIntent(at: 0)
        XCTAssertEqual(intent.update(horizontal: 16, vertical: 0, at: 0.02), .inspecting)
        let initial = try XCTUnwrap(intent.inspectionFraction(at: CGPoint(x: 170, y: 124), in: plot))
        XCTAssertEqual(chart.beginInspection(fraction: initial, at: 0.02)?.values[0].sample, observations[1])
        let heldMapping = chart.frame(at: 0.02).mapping
        let moves: [(CGPoint, Double, RealtimeChartSample)] = [
            (CGPoint(x: -200, y: 124), 0, observations[0]),
            (CGPoint(x: 620, y: -200), 30, observations[3]),
            (CGPoint(x: 140, y: -200), 12, observations[1]),
            (CGPoint(x: 290, y: 600), 27, observations[2]),
            (CGPoint(x: 80, y: 124), 6, observations[0]),
            (CGPoint(x: 230, y: 124), 21, observations[2])
        ]
        var newest = observations.last!
        for (index, move) in moves.enumerated() {
            let monotonicTime = 0.03 + Double(index) * 0.01
            newest = sample(31 + Double(index), 0.9)
            update(chart, observations + [newest], mono: monotonicTime, time: newest.timestamp,
                   config: config, version: UInt64(index + 1))
            XCTAssertEqual(intent.update(horizontal: Double(move.0.x - 170), vertical: Double(move.0.y - 124),
                                         at: monotonicTime), .inspecting)
            let fraction = try XCTUnwrap(intent.inspectionFraction(at: move.0, in: plot))
            let selection = try XCTUnwrap(chart.inspect(fraction: fraction))
            XCTAssertEqual(selection.timestamp, move.1, accuracy: 0.000001)
            XCTAssertEqual(selection.values[0].sample, move.2)
            let frame = chart.frame(at: monotonicTime)
            XCTAssertEqual(frame.mapping, heldMapping)
            XCTAssertEqual(frame.inspection, selection)
            XCTAssertEqual(frame.series[0].rawLatest, observations.last)
        }

        chart.endInspection(at: 0.1)
        let released = chart.frame(at: 0.1)
        XCTAssertNil(released.inspection)
        XCTAssertEqual(released.series[0].rawLatest, newest)
    }

    func testPerpetualPresentationUsesDenserAxisTicksWithoutRebuildingBodyDuringScroll() {
        var config = RealtimeChartConfiguration(window: .rolling(duration: 120), axis: .fixed(min: 0, max: 100),
                                               isLive: true, continuousLiveUpdates: true)
        config.presentation = .perpetualLive
        let chart = model(history, config: config, time: 10)
        let first = chart.frame(at: 0)
        XCTAssertEqual(first.ticks, RealtimeChartAxisCalculator.ticks(in: first.mapping.axis, count: 6))
        let moving = chart.frame(at: 0.2)
        XCTAssertEqual(first.series[0].bodyVersion, moving.series[0].bodyVersion)
        XCTAssertLessThan(moving.mapping.project(sample(5, 5)).x, first.mapping.project(sample(5, 5)).x)
    }

    func testSpotPriceAxisUsesFiveDollarTickSpacingForThirtyDollarRange() {
        let points = [
            sample(1, 61_280),
            sample(2, 61_310)
        ]
        var config = RealtimeChartConfiguration(
            window: .rolling(duration: 60),
            axis: .spotPriceUSD,
            isLive: true,
            continuousLiveUpdates: true
        )
        config.presentation = .marketDetail
        let chart = model(points, config: config, time: 10)
        let frame = chart.frame(at: 0)

        let values = frame.ticks.map(\.value)
        let differences = zip(values, values.dropFirst()).map { $1 - $0 }
        XCTAssertGreaterThanOrEqual(values.first ?? .infinity, 61_275)
        XCTAssertLessThanOrEqual(values.last ?? -.infinity, 61_315)
        XCTAssertEqual(values.count, 7)
        XCTAssertEqual(Set(differences), [5.0])
    }

    func testSpotTicksCoverDisplayedAxisWhileOutlierScrollsOut() throws {
        let points = [sample(0.05, 60_000), sample(28, 61_280), sample(29, 61_310)]
        let config = RealtimeChartConfiguration(window: .rolling(duration: 30), axis: .spotPriceUSD,
                                                staleAfter: nil, continuousLiveUpdates: true)
        let chart = model(points, config: config, time: 30)
        let initial = chart.frame(at: 0)
        var frame = chart.frame(at: 0.1)
        XCTAssertEqual(frame.mapping.axis, initial.mapping.axis,
                       "A narrower target should wait before replacing the displayed range.")
        for step in 2...160 {
            frame = chart.frame(at: Double(step) / 10)
            let range = frame.mapping.axis
            let first = try XCTUnwrap(frame.ticks.first?.value)
            let last = try XCTUnwrap(frame.ticks.last?.value)
            XCTAssertLessThanOrEqual(frame.ticks.count, SpotPriceChartAxis.tickCount)
            XCTAssertGreaterThanOrEqual(first, range.lower - 1e-8)
            XCTAssertLessThanOrEqual(last, range.upper + 1e-8)
            XCTAssertGreaterThanOrEqual(last - first, range.span * 0.55,
                                        "Ticks must span the displayed range at frame \(step).")
        }

        XCTAssertEqual(frame.mapping.axis.lower, 61_279.55, accuracy: 1e-7)
        XCTAssertEqual(frame.mapping.axis.upper, 61_310.4635, accuracy: 1e-7)
        XCTAssertEqual(frame.ticks.map(\.value), Array(stride(from: 61_280.0, through: 61_310, by: 5)))
    }

}
