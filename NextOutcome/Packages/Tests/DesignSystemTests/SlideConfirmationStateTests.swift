import XCTest
import DesignSystem

final class SlideConfirmationStateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    func testPartialReleaseReturnsAndOnlyFarEdgeCommitsOnce() {
        var state = SlideConfirmationState()
        state.drag(translation: 97, travel: 100, enabled: true, busy: false, at: now)
        XCTAssertFalse(state.end(travel: 100, enabled: true, busy: false, reduceMotion: false, at: now))
        XCTAssertEqual(state.presentationOffset(at: now), 97)
        state.finishReturn(started: now)
        state.drag(translation: 98, travel: 100, enabled: true, busy: false, at: now)
        XCTAssertTrue(state.end(travel: 100, enabled: true, busy: false, reduceMotion: false, at: now))
        XCTAssertFalse(state.confirmAccessibly(enabled: true, busy: false))
    }

    func testUserCanReverseBeforeReleaseWithoutCommitting() {
        var state = SlideConfirmationState()
        state.drag(translation: 100, travel: 100, enabled: true, busy: false, at: now)
        state.drag(translation: 20, travel: 100, enabled: true, busy: false, at: now)
        XCTAssertEqual(state.offset, 20)
        XCTAssertFalse(state.end(travel: 100, enabled: true, busy: false, reduceMotion: true, at: now))
        XCTAssertEqual(state.offset, 0)
        XCTAssertNil(state.returnStarted)
    }

    func testExpiredQuoteDisablesAnAlreadyCompletedDragBeforeRelease() {
        var state = SlideConfirmationState()
        state.drag(translation: 100, travel: 100, enabled: true, busy: false, at: now)
        XCTAssertFalse(state.end(travel: 100, enabled: false, busy: false, reduceMotion: true, at: now))
        XCTAssertFalse(state.committed)
        XCTAssertFalse(state.confirmAccessibly(enabled: false, busy: false))
    }

    func testSystemCancelledDragAtFarEdgeDoesNotSubmitOnLaterRelease() {
        var state = SlideConfirmationState()
        state.drag(translation: 100, travel: 100, enabled: true, busy: false, at: now)
        state.cancel(reduceMotion: false, at: now)
        XCTAssertFalse(state.end(travel: 100, enabled: true, busy: false, reduceMotion: false, at: now))
        XCTAssertFalse(state.committed)
        XCTAssertNil(state.dragOrigin)
    }

    func testBusyControlCannotStartOrConfirm() {
        var state = SlideConfirmationState()
        state.drag(translation: 100, travel: 100, enabled: true, busy: true, at: now)
        XCTAssertNil(state.dragOrigin)
        XCTAssertFalse(state.end(travel: 100, enabled: true, busy: true, reduceMotion: false, at: now))
        XCTAssertFalse(state.confirmAccessibly(enabled: true, busy: true))
    }

    func testReturningThumbCanBeGrabbedAtItsPresentationPosition() {
        var state = SlideConfirmationState()
        state.drag(translation: 60, travel: 100, enabled: true, busy: false, at: now)
        XCTAssertFalse(state.end(travel: 100, enabled: true, busy: false, reduceMotion: false, at: now))
        let later = now.addingTimeInterval(0.1)
        let presented = state.presentationOffset(at: later)
        XCTAssertGreaterThan(presented, 0)
        XCTAssertLessThan(presented, 60)
        state.drag(translation: 10, travel: 100, enabled: true, busy: false, at: later)
        XCTAssertEqual(state.offset, presented + 10, accuracy: 0.0001)
        XCTAssertNil(state.returnStarted)
    }

    func testVoiceOverUsesTheSameEnabledAndSingleCommitRules() {
        var state = SlideConfirmationState()
        XCTAssertFalse(state.confirmAccessibly(enabled: false, busy: false))
        XCTAssertTrue(state.confirmAccessibly(enabled: true, busy: false))
        XCTAssertFalse(state.confirmAccessibly(enabled: true, busy: false))
        state.reset(reduceMotion: true, at: now)
        XCTAssertTrue(state.confirmAccessibly(enabled: true, busy: false))
    }

    func testZeroWidthTravelCannotAccidentallySubmit() {
        var state = SlideConfirmationState()
        state.drag(translation: 100, travel: 0, enabled: true, busy: false, at: now)
        XCTAssertFalse(state.end(travel: 0, enabled: true, busy: false, reduceMotion: true, at: now))
    }
}
