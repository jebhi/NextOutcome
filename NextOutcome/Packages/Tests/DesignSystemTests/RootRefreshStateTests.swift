import XCTest
@testable import DesignSystem

final class RootRefreshStateTests: XCTestCase {
    func testResetOnlyNotifiesAnActiveRequestOnce() {
        var state = RootRefreshState()
        XCTAssertFalse(state.reset())
        state.pull(40)
        XCTAssertFalse(state.reset())
        XCTAssertTrue(state.start())
        state.complete()
        XCTAssertTrue(state.reset())
        XCTAssertFalse(state.reset())
        XCTAssertTrue(state.start())
        XCTAssertTrue(state.reset())
        XCTAssertFalse(state.reset())
    }
    func testReleaseBelowThresholdDoesNotRefresh() {
        var state = RootRefreshState()
        state.pull(71)
        XCTAssertEqual(state.phase, .pulling)
        XCTAssertFalse(state.release())
        XCTAssertEqual(state.phase, .idle)
    }
    func testCrossingThresholdCanBeReversedBeforeRelease() {
        var state = RootRefreshState()
        state.pull(90)
        XCTAssertEqual(state.phase, .armed)
        state.pull(35)
        XCTAssertFalse(state.release())
    }
    func testReleaseStartsOneRequestAndCompletionControlsExit() {
        var state = RootRefreshState()
        state.pull(72)
        XCTAssertTrue(state.release())
        state.pull(0)
        XCTAssertEqual(state.phase, .refreshing)
        XCTAssertFalse(state.release())
        XCTAssertFalse(state.start())
        XCTAssertEqual(state.phase, .refreshing)
        state.complete()
        XCTAssertEqual(state.phase, .finishing)
        XCTAssertFalse(state.start())
        state.reset()
        XCTAssertTrue(state.start())
    }
    func testCanceledTouchClearsPullAndArmedGlyph() {
        var state = RootRefreshState()
        for distance in [20.0, 72.0] {
            state.pull(distance)
            state.reset()
            XCTAssertEqual(state.phase, .idle)
            XCTAssertEqual(state.pullDistance, 0)
        }
    }
    func testSuspendingViewportPreservesTheActiveRequestUntilCompletion() {
        var state = RootRefreshState()
        XCTAssertTrue(state.start())
        state.suspend()
        XCTAssertEqual(state.phase, .refreshing)
        XCTAssertFalse(state.start())
        state.complete()
        state.suspend()
        XCTAssertEqual(state.phase, .finishing)
        XCTAssertTrue(state.reset())
        XCTAssertFalse(state.reset())
    }
    func testSuspendingViewportOnlyClearsAnUncommittedPull() {
        var state = RootRefreshState()
        for distance in [20.0, 72.0] {
            state.pull(distance)
            state.suspend()
            XCTAssertEqual(state.phase, .idle)
            XCTAssertEqual(state.pullDistance, 0)
            XCTAssertFalse(state.reset())
        }
    }
    func testInvalidPullIsIgnored() {
        var state = RootRefreshState()
        state.pull(20)
        state.pull(.nan)
        XCTAssertEqual(state.pullDistance, 20)
        state.pull(-10)
        XCTAssertEqual(state.phase, .idle)
    }
    func testPullFollowsRevealAndReversesThroughTheFlip() {
        func frame(_ pixels: Double) -> Int {
            RootRefreshMotion(pullDistance: pixels / RootRefreshMotion.pixelsPerPoint,
                              elapsed: nil, finishingElapsed: nil, reduceMotion: false).frame
        }
        XCTAssertEqual([48, 76, 194, 212, 224, 212, 194, 48].map { frame(Double($0)) },
                       [48, 52, 68, 72, 74, 72, 68, 48])
        XCTAssertEqual(frame(.nan), 48)
    }

    func testOverpullWiggleRepeatsOnlyAfterReachingFullSize() {
        func sample(_ time: Double, _ pull: Double = 180) -> Int {
            RootRefreshMotion(pullDistance: pull, elapsed: nil, finishingElapsed: nil,
                              reduceMotion: false, overpullElapsed: time).frame
        }
        XCTAssertEqual(sample(0), 144)
        XCTAssertEqual(sample(0.5), 174)
        XCTAssertEqual(sample(83.0 / 60), 144)
        XCTAssertEqual(sample(0.5, 72), sample(0, 72))
    }

    func testArrowAndLogoOverlapBeforeTheLongLoadingHold() {
        func sample(_ time: Double) -> RootRefreshMotion {
            RootRefreshMotion(pullDistance: 180, elapsed: time, finishingElapsed: nil, reduceMotion: false)
        }
        XCTAssertEqual(sample(0).frame, 227)
        XCTAssertEqual(sample(7.0 / 60).frame, 234)
        XCTAssertEqual(sample(11.0 / 60).frame, 238)
        XCTAssertEqual(sample(RootRefreshMotion.formationDuration).frame, 276)
        XCTAssertFalse(sample(0.9).pulsesLogo)
        XCTAssertEqual(sample(4).frame, 276)
        XCTAssertTrue(sample(4).pulsesLogo)
    }

    func testExitAndReduceMotion() {
        func motion(_ elapsed: Double?, _ exit: Double?, reduced: Bool = false) -> RootRefreshMotion {
            RootRefreshMotion(pullDistance: 180, elapsed: elapsed, finishingElapsed: exit, reduceMotion: reduced)
        }
        XCTAssertEqual(motion(1, 0).frame, 284)
        XCTAssertEqual(motion(1, 0.1).frame, 290)
        XCTAssertEqual(motion(1, 0.3).frame, 296)
        XCTAssertFalse(motion(4, 0.1).pulsesLogo)
        XCTAssertEqual(motion(0, nil, reduced: true).frame, 227)
        XCTAssertFalse(motion(5, nil, reduced: true).pulsesLogo)
        XCTAssertEqual(motion(0, 0, reduced: true).frame, 296)
    }

    func testReleaseAnimationUsesTheRecordedTimesThroughTheFinalStroke() {
        let frames = RootRefreshMotion.releaseFrames
        let times = RootRefreshMotion.releaseKeyTimes
        XCTAssertEqual(times.count, frames.count + 1)
        XCTAssertEqual(times.last, 1)
        for frame in frames {
            let seconds = times[frame - frames.lowerBound] * RootRefreshMotion.minimumDisplayDuration
            XCTAssertEqual(seconds, Double(frame - 227) / 60, accuracy: 0.000001)
            for reduced in [false, true] {
                let motion = RootRefreshMotion(pullDistance: 0, elapsed: seconds, finishingElapsed: nil, reduceMotion: reduced)
                XCTAssertEqual(motion.frame, frame)
                XCTAssertFalse(motion.pulsesLogo)
            }
        }
        XCTAssertGreaterThan(RootRefreshMotion.minimumDisplayDuration, RootRefreshMotion.formationDuration)
    }

    func testReducedMotionIsolatesFirstInkWhileTheArrowAndTrailsAreVisible() {
        let first = RootRefreshMotion.tile(for: 234, reduceMotion: true)
        let blank = RootRefreshMotion.tile(for: 227, reduceMotion: true)
        XCTAssertEqual(RootRefreshMotion.tile(for: 233, reduceMotion: true), blank)
        XCTAssertEqual(first, blank + 1)
        XCTAssertGreaterThan(blank, RootRefreshMotion.lastFrame - RootRefreshMotion.firstFrame)
        for frame in 234...244 {
            XCTAssertEqual(RootRefreshMotion.tile(for: frame, reduceMotion: true), first + frame - 234)
            XCTAssertNotEqual(RootRefreshMotion.tile(for: frame, reduceMotion: false), first + frame - 234)
        }
        for frame in 245...276 {
            XCTAssertEqual(RootRefreshMotion.tile(for: frame, reduceMotion: true), frame - 48)
        }
    }
    func testSuspendingAnActiveRefreshPreservesItsSessionUntilCompletion() {
        var state = RootRefreshState()
        XCTAssertTrue(state.start())
        state.suspend()
        XCTAssertEqual(state.phase, .refreshing)
        XCTAssertFalse(state.start())
        state.complete()
        state.suspend()
        XCTAssertEqual(state.phase, .finishing)
        XCTAssertTrue(state.reset())
    }
    func testSuspendingAnUncommittedPullResetsItsProgress() {
        var state = RootRefreshState()
        state.pull(80)
        XCTAssertEqual(state.phase, .armed)
        state.suspend()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.pullDistance, 0)
        XCTAssertFalse(state.reset())
    }
}
