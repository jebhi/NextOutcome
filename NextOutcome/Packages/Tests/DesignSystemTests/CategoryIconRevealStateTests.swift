import XCTest
@testable import DesignSystem

final class CategoryIconRevealStateTests: XCTestCase {
    func testDefaultIconsAreHiddenIncludingInitialSelectedCategory() {
        let state = CategoryIconRevealState(committedID: "politics")
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertNil(state.iconID)
        XCTAssertEqual(state.generation, 0)
    }

    func testTapCommitAndSettledSwipeUseTheSameStableIdentityChange() {
        var state = CategoryIconRevealState(committedID: "all")
        XCTAssertTrue(state.commit("politics"))
        XCTAssertEqual(state.iconID, "politics")
        XCTAssertEqual(state.phase, .revealed)
        XCTAssertTrue(state.commit("sports"))
        XCTAssertEqual(state.iconID, "sports")
        XCTAssertEqual(state.committedID, "sports")
    }

    func testCatalogueRefreshOrRepeatSelectionDoesNotReplay() {
        var state = CategoryIconRevealState(committedID: "all")
        XCTAssertFalse(state.commit("all"))
        XCTAssertTrue(state.commit("politics"))
        let token = state.generation
        XCTAssertFalse(state.commit("politics"))
        XCTAssertEqual(state.generation, token)
        XCTAssertTrue(state.beginHide(generation: token))
        XCTAssertTrue(state.finishHide(generation: token))
        XCTAssertFalse(state.commit("politics"))
        XCTAssertEqual(state.phase, .hidden)
    }

    func testOldHideCannotCancelNewlySelectedIcon() {
        var state = CategoryIconRevealState(committedID: "all")
        state.commit("politics")
        let old = state.generation
        state.commit("sports")
        XCTAssertFalse(state.beginHide(generation: old))
        XCTAssertFalse(state.finishHide(generation: old))
        XCTAssertEqual(state.iconID, "sports")
        XCTAssertEqual(state.phase, .revealed)
    }

    func testRetargetDuringHideRejectsOldCompletion() {
        var state = CategoryIconRevealState(committedID: "all")
        state.commit("politics")
        let old = state.generation
        XCTAssertTrue(state.beginHide(generation: old))
        state.commit("all")
        XCTAssertFalse(state.finishHide(generation: old))
        XCTAssertEqual(state.iconID, "all")
        XCTAssertEqual(state.phase, .revealed)
    }

    func testDisappearanceCancelsLifetimeWithoutReplayingOnReturn() {
        var state = CategoryIconRevealState(committedID: "all")
        state.commit("politics")
        let old = state.generation
        state.cancel()
        XCTAssertFalse(state.beginHide(generation: old))
        XCTAssertFalse(state.finishHide(generation: old))
        XCTAssertFalse(state.commit("politics"))
        XCTAssertEqual(state.phase, .hidden)
        XCTAssertNil(state.iconID)
    }

    func testLifetimeTransitionsAreGenerationBoundAndIdempotent() {
        var state = CategoryIconRevealState(committedID: "all")
        state.commit("esports")
        let token = state.generation
        XCTAssertFalse(state.finishHide(generation: token))
        XCTAssertTrue(state.beginHide(generation: token))
        XCTAssertFalse(state.beginHide(generation: token))
        XCTAssertTrue(state.finishHide(generation: token))
        XCTAssertFalse(state.finishHide(generation: token))
        XCTAssertNil(state.iconID)
    }

    func testNativeScaleEndpointsAndProjectTimingRemainExplicit() {
        XCTAssertEqual(CategoryIconRevealState.iconSize, 20)
        XCTAssertEqual(CategoryIconRevealState.iconScale(activeProgress: 0), 0.5)
        XCTAssertEqual(CategoryIconRevealState.iconScale(activeProgress: 0.5), 0.75)
        XCTAssertEqual(CategoryIconRevealState.iconScale(activeProgress: 1), 1)
        XCTAssertEqual(CategoryIconRevealState.iconScale(activeProgress: -1), 0.5)
        XCTAssertEqual(CategoryIconRevealState.iconScale(activeProgress: 2), 1)
        XCTAssertEqual(CategoryIconRevealState.holdDuration, 0.6)
        XCTAssertEqual(CategoryIconRevealState.hideDuration, 0.18)
        XCTAssertEqual(CategoryIconRevealState.labelDuration, 0.3)
    }
}
