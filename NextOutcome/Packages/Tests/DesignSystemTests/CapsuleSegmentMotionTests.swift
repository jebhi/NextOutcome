import XCTest
@testable import DesignSystem

final class CapsuleSegmentMotionTests: XCTestCase {
    func testTravelUsesFarThenNearCoefficientAndStopsAtTheCommitThreshold() {
        var motion = CapsuleSegmentMotion()
        motion.restart()
        XCTAssertFalse(motion.advance())
        XCTAssertEqual(motion.progress, 0.2, accuracy: 0.000001)
        var previous = motion.progress
        for _ in 0..<30 {
            let landed = motion.advance()
            let coefficient = 1 - previous < 0.12 ? 0.5 : 0.2
            let next = previous + (1 - previous) * coefficient
            if landed {
                XCTAssertGreaterThan(next, 0.99)
                XCTAssertEqual(motion.progress, 1)
                return
            }
            XCTAssertEqual(motion.progress, next, accuracy: 0.000001)
            previous = motion.progress
        }
        XCTFail("Travel did not settle")
    }

    func testInterruptedTravelStartsFromTheNewPresentationOrigin() {
        var motion = CapsuleSegmentMotion()
        motion.restart()
        _ = motion.advance()
        _ = motion.advance()
        let presentedX = 100 * motion.progress
        motion.restart()
        _ = motion.advance()
        let returningX = presentedX + (0 - presentedX) * motion.progress
        XCTAssertEqual(returningX, 28.8, accuracy: 0.000001)
    }
}
