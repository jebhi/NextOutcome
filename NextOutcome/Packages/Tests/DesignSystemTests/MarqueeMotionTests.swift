import XCTest
@testable import DesignSystem

final class MarqueeMotionTests: XCTestCase {
    func testFittingTextAndInvalidWidthsStayStatic() {
        XCTAssertNil(MarqueeMotion(contentWidth: 80, viewportWidth: 100))
        XCTAssertNil(MarqueeMotion(contentWidth: 100, viewportWidth: 100))
        XCTAssertNil(MarqueeMotion(contentWidth: 100, viewportWidth: 0))
        XCTAssertNil(MarqueeMotion(contentWidth: 100, viewportWidth: -1))
        XCTAssertNil(MarqueeMotion(contentWidth: .infinity, viewportWidth: 100))
        XCTAssertNil(MarqueeMotion(contentWidth: 100, viewportWidth: .nan))
    }

    func testBothEndsHaveReadingPauseAndReturnToTheStart() throws {
        let motion = try XCTUnwrap(MarqueeMotion(contentWidth: 220, viewportWidth: 100))
        XCTAssertEqual(motion.distance, 120)
        XCTAssertEqual(motion.duration, 11)
        XCTAssertEqual(motion.offsets, [0, 0, -120, -120, 0])
        let times = motion.keyTimes.map { $0 * motion.duration }
        XCTAssertEqual(times[1] - times[0], 1.5, accuracy: 0.00001)
        XCTAssertEqual(times[2] - times[1], 4, accuracy: 0.00001)
        XCTAssertEqual(times[3] - times[2], 1.5, accuracy: 0.00001)
        XCTAssertEqual(times[4] - times[3], 4, accuracy: 0.00001)
        XCTAssertEqual(motion.keyTimes.count, motion.offsets.count)
    }

    func testResizeRecomputesDistanceWithoutChangingSpeed() throws {
        let narrow = try XCTUnwrap(MarqueeMotion(contentWidth: 220, viewportWidth: 100))
        let wide = try XCTUnwrap(MarqueeMotion(contentWidth: 220, viewportWidth: 190))
        for motion in [narrow, wide] {
            let travel = (motion.keyTimes[2] - motion.keyTimes[1]) * motion.duration
            XCTAssertEqual(motion.distance / travel, 30, accuracy: 0.00001)
        }
        XCTAssertLessThan(wide.duration, narrow.duration)
    }
}
