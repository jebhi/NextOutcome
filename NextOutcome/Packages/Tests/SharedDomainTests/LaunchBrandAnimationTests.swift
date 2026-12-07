import XCTest
@testable import SharedDomain

final class LaunchBrandAnimationTests: XCTestCase {
    func testNativeExpandedAndCollapsedGeometry() {
        var motion = LaunchBrandAnimation()
        motion.sample(at: 100, isActive: true)
        let first = motion.frame()
        XCTAssertEqual(first.iconOffset, -77)
        XCTAssertEqual(first.wordmarkOffset, -50)
        XCTAssertEqual(first.wordmarkAlpha, 1)
        motion.sample(at: 100.5, isActive: true)
        let last = motion.frame()
        XCTAssertEqual(last.iconOffset, 0)
        XCTAssertEqual(last.wordmarkOffset, -113)
        XCTAssertEqual(last.wordmarkAlpha, 0)
        XCTAssertTrue(last.introComplete)
        XCTAssertEqual(LaunchBrandAnimation.iconSize, 38)
        XCTAssertEqual(LaunchBrandAnimation.wordmarkWidth, 146)
    }
    func testPausedTimeDoesNotAdvanceIntro() {
        var motion = LaunchBrandAnimation()
        motion.sample(at: 100, isActive: true)
        motion.sample(at: 100.1, isActive: false)
        let paused = motion.frame()
        motion.sample(at: 1000, isActive: true)
        XCTAssertEqual(motion.frame(), paused)
        motion.sample(at: 1000.1, isActive: true)
        XCTAssertGreaterThan(motion.frame().iconOffset, paused.iconOffset)
    }
    func testExitUsesOpaqueCoverBeforeRevealingHome() {
        var motion = LaunchBrandAnimation()
        motion.sample(at: 100, isActive: true)
        motion.sample(at: 101, isActive: true)
        motion.beginExit()
        motion.sample(at: 101.14, isActive: true)
        let wash = motion.frame()
        XCTAssertEqual(wash.blueAlpha, 0, accuracy: 0.00001)
        XCTAssertEqual(wash.coverAlpha, 1, accuracy: 0.00001)
        XCTAssertGreaterThan(wash.iconScale, 1)
        motion.sample(at: 101.3, isActive: true)
        XCTAssertTrue(motion.frame().exitComplete)
        XCTAssertEqual(motion.frame().coverAlpha, 0)
    }
    func testRepeatedExitDoesNotRestartAndReducedMotionSettles() {
        var motion = LaunchBrandAnimation()
        motion.sample(at: 100, isActive: true)
        XCTAssertTrue(motion.frame(reduceMotion: true).introComplete)
        motion.beginExit()
        motion.sample(at: 100.15, isActive: true)
        let before = motion.frame()
        motion.beginExit()
        XCTAssertEqual(motion.frame(), before)
        XCTAssertTrue(motion.frame(reduceMotion: true).exitComplete)
    }
    func testContentReadinessRemainsIndependentOfVisibleExit() {
        var readiness = LaunchReadiness()
        readiness.receive(.ready)
        XCTAssertTrue(readiness.isPresented)
        readiness.finishIntro()
        XCTAssertFalse(readiness.isPresented)
        var motion = LaunchBrandAnimation()
        motion.beginExit()
        XCTAssertFalse(motion.frame().exitComplete)
    }
}
