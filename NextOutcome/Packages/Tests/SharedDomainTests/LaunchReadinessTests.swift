import XCTest
import Foundation
import SharedDomain

final class LaunchReadinessTests: XCTestCase {
    func testFourIntroTagsAndSingleColdStartChoice() {
        XCTAssertEqual(LaunchIntro.allCases, [.helmet, .footballThrow, .basketball, .brandOnly])
        XCTAssertEqual(LaunchIntro.allCases.map(\.rawValue), [0, 1, 2, 3])
        let selected = LaunchIntro.coldStart
        XCTAssertTrue(LaunchIntro.allCases.contains(selected))
        for _ in 0..<20 { XCTAssertEqual(LaunchIntro.coldStart, selected) }
    }

    func testReadyContentWaitsForBothLayersInEitherOrder() {
        for intro in LaunchIntro.allCases {
            for brandFirst in [false, true] {
                var state = LaunchReadiness(intro: intro)
                state.receive(.ready)
                if brandFirst {
                    state.finishBrandIntro()
                    XCTAssertEqual(state.isPresented, intro != .brandOnly)
                    state.finishSportIntro()
                } else {
                    state.finishSportIntro()
                    XCTAssertTrue(state.isPresented)
                    state.finishBrandIntro()
                }
                XCTAssertFalse(state.isPresented)
            }
        }
    }

    func testMissingSportFrameRecoversAndRetryKeepsTheChosenIntroFinished() {
        for intro in LaunchIntro.allCases {
            var state = LaunchReadiness(intro: intro)
            state.receive(.failed)
            state.finishBrandIntro()
            state.elapsed(LaunchReadiness.introDeadline)
            XCTAssertEqual(state.phase, .failed)
            state.retry()
            XCTAssertEqual(state.intro, intro)
            XCTAssertTrue(state.sportFinished)
            XCTAssertEqual(state.phase, .loading)
            state.receive(.ready)
            XCTAssertFalse(state.isPresented)
        }
    }

    func testDataFinishingFirstWaitsOnlyForTheIntro() {
        var state = LaunchReadiness()
        state.receive(.ready)
        XCTAssertTrue(state.isPresented)
        state.finishIntro()
        XCTAssertFalse(state.isPresented)
    }
    func testIntroFinishingFirstAcceptsEmptyResults() {
        var state = LaunchReadiness()
        state.finishIntro()
        XCTAssertEqual(state.phase, .loading)
        state.receive(.empty)
        XCTAssertFalse(state.isPresented)
    }
    func testFailureAllowsRetryWithoutReplayingIntro() {
        var state = LaunchReadiness()
        state.finishIntro(); state.receive(.failed)
        XCTAssertEqual(state.phase, .failed)
        state.retry()
        XCTAssertTrue(state.introFinished)
        XCTAssertNil(state.outcome)
        XCTAssertEqual(state.retryCount, 1)
        XCTAssertEqual(state.phase, .loading)
        state.receive(.ready)
        let dismissed = state
        state.receive(.failed); state.retry(); state.finishIntro(); state.elapsed(20)
        XCTAssertEqual(state, dismissed)
    }
    func testFailureReceivedDuringIntroWaitsForCompletion() {
        var state = LaunchReadiness()
        state.receive(.failed)
        XCTAssertEqual(state.phase, .intro)
        state.finishIntro()
        XCTAssertEqual(state.phase, .failed)
    }
    func testSlowOrUnreachableServicesCannotTrapTheUser() {
        var state = LaunchReadiness()
        state.finishIntro(); state.elapsed(5)
        XCTAssertEqual(state.phase, .slow)
        state.finishIntro() // A duplicate renderer callback cannot reset slow/loading state.
        XCTAssertEqual(state.phase, .slow)
        state.elapsed(15)
        XCTAssertTrue(state.timedOut)
        XCTAssertFalse(state.isPresented)
    }
    func testReadyFeedCanOpenWhenTheIntroCallbackIsLost() {
        var state = LaunchReadiness()
        state.receive(.ready)
        state.elapsed(LaunchReadiness.introDeadline - 0.1)
        XCTAssertTrue(state.isPresented)
        state.elapsed(LaunchReadiness.introDeadline)
        XCTAssertFalse(state.isPresented)
        XCTAssertFalse(state.timedOut)
    }

    func testMissingIntroCallbackAndMissingFeedStillPermitBrowsing() {
        var state = LaunchReadiness()
        state.elapsed(5)
        XCTAssertEqual(state.phase, .slow)
        state.elapsed(15)
        XCTAssertFalse(state.isPresented)
        XCTAssertTrue(state.timedOut)
    }
    func testContinueAndStaticFallbackAreTerminal() {
        var state = LaunchReadiness()
        state.finishIntro() // Static accessibility/resource fallback has the same gate.
        state.receive(.failed)
        state.continueBrowsing()
        let dismissed = state
        state.retry(); state.receive(.ready); state.finishIntro()
        XCTAssertEqual(state, dismissed)
        XCTAssertFalse(LaunchReadiness(skip: true).isPresented)
    }
    func testInvalidPatienceCannotDismissTheLaunch() {
        var state = LaunchReadiness()
        state.finishIntro()
        state.elapsed(.nan); state.elapsed(.infinity); state.elapsed(-1)
        XCTAssertEqual(state.phase, .loading)
    }
    func testActivePatiencePausesAcrossBackgroundAndRetryResetsOnlyPatience() {
        var clock = LaunchActiveClock()
        clock.sample(at: 10, isActive: true)
        clock.sample(at: 12, isActive: false)
        clock.sample(at: 200, isActive: false)
        clock.sample(at: 300, isActive: true)
        clock.sample(at: 303, isActive: true)
        XCTAssertEqual(clock.seconds, 5)
        clock.reset(at: 303, isActive: true)
        clock.sample(at: 304, isActive: true)
        XCTAssertEqual(clock.seconds, 1)
    }
    func testPlaybackRequiresFinalRenderedFrameAndCompletesExactlyOnce() {
        var playback = LaunchIntroPlayback(fps: 60, frameCount: 3)
        playback.setActive(true)
        XCTAssertEqual(playback.submitFrame(at: 0), 0)
        XCTAssertFalse(playback.didRender())
        XCTAssertEqual(playback.submitFrame(at: 1.0 / 60), 1)
        XCTAssertFalse(playback.didRender())
        XCTAssertEqual(playback.submitFrame(at: 2.0 / 60), 2)
        XCTAssertFalse(playback.isComplete)
        XCTAssertTrue(playback.didRender())
        XCTAssertFalse(playback.didRender())
        XCTAssertNil(playback.submitFrame(at: 1))
    }
    func testPlaybackPreservesProgressAndResubmitsDroppedFrameOnResume() {
        var playback = LaunchIntroPlayback(fps: 60, frameCount: 48)
        playback.setActive(true)
        _ = playback.submitFrame(at: 1); _ = playback.didRender()
        _ = playback.submitFrame(at: 1 + 1.0 / 60)
        let paused = playback.position
        playback.setActive(false)
        XCTAssertFalse(playback.didRender())
        XCTAssertNil(playback.submitFrame(at: 100))
        playback.setActive(true)
        XCTAssertEqual(playback.submitFrame(at: 101), paused)
        XCTAssertFalse(playback.didRender())
        let next = playback.submitFrame(at: 101 + 1.0 / 60)
        XCTAssertEqual(next ?? -1, paused + 1, accuracy: 0.000001)
    }
    func testPlaybackClampsLongActiveFramesAndWaitsForRenderer() {
        var playback = LaunchIntroPlayback(fps: 60, frameCount: 48)
        playback.setActive(true)
        _ = playback.submitFrame(at: 0)
        XCTAssertNil(playback.submitFrame(at: 10))
        XCTAssertEqual(playback.position, 0)
        _ = playback.didRender()
        XCTAssertEqual(playback.submitFrame(at: 20), 2) // Native delta cap is 1/30 s.
    }
    func testMotionChannelsGlyphInterpolationAndContactHeight() throws {
        let motion = try decodeFixture()
        XCTAssertEqual(motion.fps, 60)
        XCTAssertEqual(motion.camera.fovHorizontalDeg, 18.36514)
        XCTAssertEqual(motion.floorZ, -2.399)
        let sample = motion.sample(at: 0.5)
        XCTAssertEqual(sample.verticalZ, -0.76, accuracy: 0.000001)
        XCTAssertEqual(sample.scaleXY, 1.03, accuracy: 0.000001)
        XCTAssertEqual(sample.scaleZ, 0.94, accuracy: 0.000001)
        XCTAssertEqual(sample.revealScale, 0.5005, accuracy: 0.000001)
        XCTAssertEqual(sample.spinRadians, 3.9655345, accuracy: 0.000001)
        XCTAssertEqual(sample.glyphAlpha, 0.775, accuracy: 0.000001)
        XCTAssertEqual(motion.shadowHeight(for: motion.sample(at: 0)), 1)
        XCTAssertEqual(motion.shadowHeight(for: motion.sample(at: 1)), 0)
        XCTAssertEqual(motion.sample(at: -.infinity), motion.sample(at: 0))
    }
    func testMalformedMotionUsesRecoverableDecodeErrorNotArrayTrap() {
        XCTAssertThrowsError(try decodeFixture(replacing: "[0,1,1,0.001,0]", with: "[0,1]"))
        XCTAssertThrowsError(try decodeFixture(replacing: "\"fps\":60", with: "\"fps\":0"))
        XCTAssertThrowsError(try decodeFixture(replacing: "\"floorZ\":-2.399", with: "\"floorZ\":-1"))
    }

    /// Two actual NBA samples form a small decoder/interpolation fixture, not a
    /// replacement animation. Production reads the entire unchanged motion JSON.
    private func decodeFixture(replacing old: String = "", with new: String = "") throws -> LaunchMotion {
        var json = #"{"fps":60,"floorZ":-2.399,"camera":{"m":[0,1,0,0,-0.173648,0,0.984808,0,0.984808,0,0.173648,0,18.302906,0,3.227296,1],"fovHorizontalDeg":18.36514},"glyphAlpha":{"1":1,"2":0.55},"rig":{"tiltDeg":[0,-10,0],"spinBaseEulerDeg":[90.000003,0]},"intro":[{"ch":[0,1,1,0.001,0]},{"ch":[-1.52,1.06,0.88,1,7.931069]}],"replay":[]}"#
        if !old.isEmpty { json = json.replacingOccurrences(of: old, with: new) }
        return try JSONDecoder().decode(LaunchMotion.self, from: Data(json.utf8))
    }
}
