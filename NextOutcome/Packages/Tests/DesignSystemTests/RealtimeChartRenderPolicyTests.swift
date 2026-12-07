import XCTest
@testable import DesignSystem

final class RealtimeChartRenderPolicyTests: XCTestCase {
    func testForcedUpdateAndLayoutNeverBypassOffscreenVisibility() {
        for force in [false, true] {
            XCTAssertFalse(RealtimeChartRenderPolicy.shouldPaint(force: force, visible: false, hasLayout: true))
            XCTAssertFalse(RealtimeChartRenderPolicy.shouldPaint(force: force, visible: true, hasLayout: false))
            XCTAssertTrue(RealtimeChartRenderPolicy.shouldPaint(force: force, visible: true, hasLayout: true))
        }
    }

    func testPreviewFastPathIsOnlyStaticNoninteractiveBareChartConfiguration() {
        let preview = RealtimeChartConfiguration.sparkline(window: .fixed(start: 0, end: 86400), isLive: false)
        XCTAssertTrue(RealtimeChartRenderPolicy.isEventDrivenPreview(preview))
        var detail = preview
        detail.isLive = true
        XCTAssertFalse(RealtimeChartRenderPolicy.isEventDrivenPreview(detail))
        detail = preview; detail.allowsInspection = true
        XCTAssertFalse(RealtimeChartRenderPolicy.isEventDrivenPreview(detail))
        detail = preview; detail.showsAxes = true
        XCTAssertFalse(RealtimeChartRenderPolicy.isEventDrivenPreview(detail))
        detail = preview; detail.showsInspectionReadout = true
        XCTAssertFalse(RealtimeChartRenderPolicy.isEventDrivenPreview(detail))
    }

    func testEndedLiveWindowCannotRestartDriverForAdditionalAnimations() {
        let configuration = RealtimeChartConfiguration(window: .rolling(duration: 10),
            axis: .fixed(min: 0, max: 100), liveEnd: 12, showsEndpointEffects: true,
            continuousLiveUpdates: true)
        let model = RealtimeLineChartModel(configuration: configuration)
        let observations = [RealtimeChartSample(timestamp: 10, value: 40)]
        let series = [RealtimeChartSeries(id: "price", name: "Price", samples: observations)]
        model.update(series: series, configuration: configuration, contextID: "round",
                     time: 10, monotonicTime: 0)
        _ = model.frame(at: 0)
        let ended = model.frame(at: 2)

        XCTAssertEqual(ended.driverMode, .stopped)
        XCTAssertEqual(RealtimeChartRenderPolicy.driverMode(for: ended.driverMode,
            needsAdditionalFrames: true), .stopped)
        XCTAssertTrue(RealtimeChartRenderPolicy.shouldPaint(force: true, visible: true, hasLayout: true))

        let selected = model.beginInspection(fraction: 0.8, at: 2)
        XCTAssertEqual(selected?.values.first?.sample, observations.first)
        var corrected = series
        corrected[0].samples[0].value = 45
        model.update(series: corrected, configuration: configuration, contextID: "round",
                     time: 12, monotonicTime: 2)
        model.endInspection(at: 2)
        let updated = model.frame(at: 2)
        XCTAssertEqual(updated.series[0].rawLatest?.value, 45)
        XCTAssertEqual(updated.driverMode, .stopped)
    }

    func testAdditionalAnimationsPreserveTransitionPriorityAndHealthyLiveScheduling() {
        XCTAssertEqual(RealtimeChartRenderPolicy.driverMode(for: .transition, needsAdditionalFrames: true), .transition)
        XCTAssertEqual(RealtimeChartRenderPolicy.driverMode(for: .resting, needsAdditionalFrames: true), .active)
        XCTAssertEqual(RealtimeChartRenderPolicy.driverMode(for: .resting, needsAdditionalFrames: false), .resting)
        XCTAssertEqual(RealtimeChartRenderPolicy.driverMode(for: .active, needsAdditionalFrames: false), .active)
    }
}
