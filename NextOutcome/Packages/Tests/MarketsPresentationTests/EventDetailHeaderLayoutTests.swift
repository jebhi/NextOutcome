import XCTest
@testable import MarketsPresentation

final class EventDetailHeaderLayoutTests: XCTestCase {
    func testFullTitleIsVisibleBeforeCompactHeaderStarts() {
        for bottom in [250.0, 52, 41, 40] {
            XCTAssertEqual(EventDetailHeaderLayout.progress(headerBottom: bottom), 0)
            XCTAssertEqual(EventDetailHeaderLayout.revealedHeight(headerBottom: bottom), 0)
        }
    }

    func testCompactHeaderRevealsContinuouslyWhileTitleExits() {
        XCTAssertEqual(EventDetailHeaderLayout.progress(headerBottom: 20), 0.5)
        XCTAssertEqual(EventDetailHeaderLayout.revealedHeight(headerBottom: 20), 26)
        XCTAssertEqual(EventDetailHeaderLayout.contentTranslation(headerBottom: 20), -4)
        let frames = (0...120).map { EventDetailHeaderLayout.progress(headerBottom: 40 - Double($0) / 3) }
        for (previous, next) in zip(frames, frames.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next, previous)
            XCTAssertLessThan(next - previous, 0.02)
        }
    }

    func testResultsScrollKeepsCompactHeaderFullyDocked() {
        for bottom in [0.0, -1, -40, -52, -300, -3000] {
            XCTAssertEqual(EventDetailHeaderLayout.progress(headerBottom: bottom), 1)
            XCTAssertEqual(EventDetailHeaderLayout.revealedHeight(headerBottom: bottom), 52)
            XCTAssertEqual(EventDetailHeaderLayout.contentTranslation(headerBottom: bottom), 0)
        }
    }

    func testReverseScrollExactlyRestoresPresentation() {
        let positions = [80.0, 40, 36, 30, 20, 10, 0, -600]
        func presentation(at bottom: Double) -> [Double] {
            [EventDetailHeaderLayout.progress(headerBottom: bottom),
             EventDetailHeaderLayout.revealedHeight(headerBottom: bottom),
             EventDetailHeaderLayout.contentTranslation(headerBottom: bottom)]
        }
        let forward = positions.map { presentation(at: $0) }
        let reverse = positions.reversed().map { presentation(at: $0) }
        XCTAssertEqual(forward, Array(reverse.reversed()))
        XCTAssertEqual(EventDetailHeaderLayout.progress(headerBottom: .nan), 0)
        XCTAssertEqual(EventDetailHeaderLayout.progress(headerBottom: .infinity), 0)
    }

    func testTallTitlesCompleteHandoffAtTheirMeasuredExit() {
        // The title's measured bottom changes with wrapping and text size.
        for initialBottom in [80.0, 144, 240, 480] {
            let startOffset = initialBottom - EventDetailHeaderLayout.transitionDistance
            let middleOffset = initialBottom - EventDetailHeaderLayout.transitionDistance / 2
            XCTAssertEqual(EventDetailHeaderLayout.progress(headerBottom: initialBottom - startOffset), 0)
            XCTAssertEqual(EventDetailHeaderLayout.progress(headerBottom: initialBottom - middleOffset), 0.5)
            XCTAssertEqual(EventDetailHeaderLayout.revealedHeight(headerBottom: initialBottom - initialBottom), 52)
        }
    }
}
