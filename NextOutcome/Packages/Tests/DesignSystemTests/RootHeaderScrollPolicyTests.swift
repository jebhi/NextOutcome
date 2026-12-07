import XCTest
@testable import DesignSystem

final class RootHeaderScrollPolicyTests: XCTestCase {
    func testHeaderSpaceStaysFixedWhileItsPresentationMovesBothDirections() {
        XCTAssertEqual(RootHeaderLayout.brandHeight, 44)
        XCTAssertEqual(RootHeaderLayout.collapseTravel, 60)
        for (progress, shift) in [(0.0, 0.0), (0.5, -30), (1, -60), (0.5, -30), (0, 0)] {
            XCTAssertEqual(RootHeaderLayout.translation(progress: progress), shift)
            XCTAssertEqual(RootHeaderLayout.collapsedBrandHeight(progress: progress), 44 * progress)
            XCTAssertEqual(RootHeaderLayout.additionalRailTranslation(progress: progress), -16 * progress)
            XCTAssertEqual(RootHeaderLayout.brandHeight, 44)
        }
        XCTAssertEqual(RootHeaderLayout.translation(progress: .nan), 0)
        XCTAssertEqual(RootHeaderLayout.collapsedBrandHeight(progress: .nan), 0)
        XCTAssertEqual(RootHeaderLayout.additionalRailTranslation(progress: .nan), 0)
        XCTAssertEqual(RootHeaderLayout.translation(progress: -0.5), 0)
        XCTAssertEqual(RootHeaderLayout.collapsedBrandHeight(progress: 1.5), 44)
        XCTAssertEqual(RootHeaderLayout.additionalRailTranslation(progress: 1.5), -16)
    }
    private func sample(_ offset: Double, top: Double = 64, height: Double = 1600,
                        viewport: Double = 700) -> RootScrollSample {
        RootScrollSample(offsetY: offset - top, adjustedTopInset: top, bottomInset: 104,
                         contentHeight: height, viewportHeight: viewport)
    }
    private func record(_ offset: Double, _ policy: inout RootHeaderScrollPolicy,
                        scope: String = "home:all", owner: String = "feed", active: Bool = true) {
        policy.record(sample(offset), scopeID: scope, ownerID: owner, isActive: active, interaction: .dragging)
    }
    private func policy() -> RootHeaderScrollPolicy {
        var result = RootHeaderScrollPolicy()
        result.setActiveScope("home:all")
        return result
    }

    func testActualInsetNormalizationAndBottomRange() {
        XCTAssertEqual(sample(0).normalizedOffset, 0)
        XCTAssertEqual(sample(0).maximumOffset, 1068)
        XCTAssertTrue(sample(0).isFinite)
    }
    func testCollapseAndRestoreFollowEveryScrollSample() {
        var state = policy()
        for (offset, expected) in [(0.0, 0.0), (16, 0.25), (32, 0.5), (48, 0.75), (64, 1), (48, 0.75), (8, 0.125)] {
            record(offset, &state)
            XCTAssertEqual(state.collapseProgress, expected, accuracy: 0.0001)
        }
    }
    func testMappedTravelIsContinuousAndKeepsHeaderClearanceFixed() {
        var state = policy()
        XCTAssertEqual(state.configuration.collapseDistance, RootHeaderLayout.collapseDistance)
        for offset in stride(from: 0.0, through: RootHeaderLayout.collapseDistance, by: 8.0) {
            record(offset, &state)
            let progress = state.collapseProgress
            let brandReduction = RootHeaderLayout.collapsedBrandHeight(progress: progress)
            let railOffset = RootHeaderLayout.additionalRailTranslation(progress: progress)

            XCTAssertEqual(progress, offset / RootHeaderLayout.collapseDistance, accuracy: 0.0001)
            XCTAssertEqual(-brandReduction + railOffset, -60 * progress, accuracy: 0.0001)
            XCTAssertEqual(RootHeaderLayout.brandHeight - brandReduction + brandReduction,
                           RootHeaderLayout.brandHeight, accuracy: 0.0001)
            XCTAssertEqual(RootHeaderLayout.brandHeight, 44)
        }
    }
    func testFixedViewportRepeatingGeometryDoesNotTriggerMoreHeaderChanges() {
        var state = policy()
        for offset in [0.0, 16, 32, 64, 32, 16, 0] {
            record(offset, &state)
            let expected = state.collapseProgress
            for _ in 0..<100 {
                state.record(sample(offset), scopeID: "home:all", ownerID: "feed",
                             isActive: true, interaction: .idle)
                XCTAssertEqual(state.collapseProgress, expected)
            }
        }
    }
    func testPullAndBothScrollBoundsClampProgress() {
        var state = policy()
        record(-72, &state)
        XCTAssertEqual(state.collapseProgress, 0)
        record(1200, &state)
        XCTAssertEqual(state.collapseProgress, 1)
        record(0, &state)
        XCTAssertEqual(state.collapseProgress, 0)
    }
    func testInactiveAndWrongScopeSamplesCannotMoveBrand() {
        var state = policy()
        record(32, &state)
        record(0, &state, active: false)
        record(64, &state, scope: "home:politics")
        XCTAssertEqual(state.collapseProgress, 0.5)
    }
    func testRefreshLockFreezesHeaderUntilTheActiveScrollReportsAgain() {
        var state = policy()
        var cache = RootScrollSampleCache()
        let midpoint = sample(32)
        XCTAssertTrue(cache.record(midpoint, isActive: true))
        state.record(midpoint, scopeID: "home:all", ownerID: "feed",
                     isActive: true, interaction: .idle)
        XCTAssertEqual(state.collapseProgress, 0.5)

        // RootRefreshable makes the owning scroll inactive for the full refresh session.
        let whileRefreshing = sample(64)
        XCTAssertFalse(cache.record(whileRefreshing, isActive: false))
        state.record(whileRefreshing, scopeID: "home:all", ownerID: "feed",
                     isActive: false, interaction: .dragging)
        XCTAssertEqual(cache.sample, midpoint)
        XCTAssertEqual(state.collapseProgress, 0.5)

        // Once the lock clears, the current native geometry resumes control.
        let afterRefresh = sample(8)
        XCTAssertTrue(cache.record(afterRefresh, isActive: true))
        state.record(afterRefresh, scopeID: "home:all", ownerID: "feed",
                     isActive: true, interaction: .idle)
        XCTAssertEqual(state.collapseProgress, 0.125, accuracy: 0.0001)
    }
    func testCoveredGeometryCannotReplaceTheSampleReplayedOnResume() throws {
        for offset in [0.0, 32, 64] {
            var state = policy()
            var cache = RootScrollSampleCache()
            let original = sample(offset)
            XCTAssertTrue(cache.record(original, isActive: true))
            state.record(original, scopeID: "home:all", ownerID: "feed", isActive: true, interaction: .idle)
            let progress = state.collapseProgress

            XCTAssertFalse(cache.record(sample(64 - offset, top: 0, viewport: 640), isActive: false))
            XCTAssertEqual(cache.sample, original)
            XCTAssertEqual(state.activeScopeID, "home:all")
            XCTAssertEqual(state.collapseProgress, progress)

            let resumed = try XCTUnwrap(cache.sample)
            state.record(resumed, scopeID: "home:all", ownerID: "feed", isActive: true, interaction: .idle)
            XCTAssertEqual(state.collapseProgress, progress)
            XCTAssertEqual(RootHeaderLayout.translation(progress: state.collapseProgress), -60 * progress)
        }
    }
    func testInactiveInitialGeometryDoesNotSeedTheResumeCache() {
        var cache = RootScrollSampleCache()
        XCTAssertFalse(cache.record(sample(64), isActive: false))
        XCTAssertNil(cache.sample)

        XCTAssertTrue(cache.record(sample(0), isActive: true))
        XCTAssertEqual(cache.sample, sample(0))
        XCTAssertFalse(cache.record(sample(.nan), isActive: true))
        XCTAssertEqual(cache.sample, sample(0))
    }
    func testActiveResizeAndProgrammaticTopStillUpdateAfterResume() throws {
        var state = policy()
        var cache = RootScrollSampleCache()
        cache.record(sample(64), isActive: true)
        state.record(try XCTUnwrap(cache.sample), scopeID: "home:all", ownerID: "feed",
                     isActive: true, interaction: .dragging)
        XCTAssertEqual(state.collapseProgress, 1)
        cache.record(sample(0, top: 0), isActive: false)

        XCTAssertTrue(cache.record(sample(32, top: 48), isActive: true))
        state.record(try XCTUnwrap(cache.sample), scopeID: "home:all", ownerID: "feed",
                     isActive: true, interaction: .idle)
        XCTAssertEqual(state.collapseProgress, 0.5)

        XCTAssertTrue(cache.record(sample(0, top: 48), isActive: true))
        state.record(try XCTUnwrap(cache.sample), scopeID: "home:all", ownerID: "feed",
                     isActive: true, interaction: .animating)
        XCTAssertEqual(state.collapseProgress, 0)
    }
    func testScopeRoundTripPreservesContinuousProgress() {
        var state = policy()
        record(32, &state)
        state.setActiveScope("perps")
        XCTAssertEqual(state.collapseProgress, 0)
        XCTAssertEqual(state.collapseProgress(for: "home:all"), 0.5)
        record(16, &state, scope: "perps")
        XCTAssertEqual(state.collapseProgress(for: "home:all"), 0.5)
        state.setActiveScope("home:all")
        XCTAssertEqual(state.collapseProgress, 0.5)
        state.setActiveScope(nil)
        XCTAssertEqual(state.collapseProgress, 0)
        state.setActiveScope("perps")
        XCTAssertEqual(state.collapseProgress, 0.25)
    }
    func testBranchOwnersRetainTheirOwnOffsetProgress() {
        var state = policy()
        record(32, &state)
        record(0, &state, owner: "futures")
        XCTAssertEqual(state.collapseProgress, 0)
        record(32, &state)
        XCTAssertEqual(state.collapseProgress, 0.5)
    }
    func testSafeAreaChangesWithSameNormalizedOffsetDoNotChangeProgress() {
        var state = policy()
        for top in [64.0, 48, 16, 0] {
            state.record(sample(32, top: top), scopeID: "home:all", ownerID: "feed",
                         isActive: true, interaction: .idle)
            XCTAssertEqual(state.collapseProgress, 0.5)
        }
    }
    func testProgrammaticReturnToTopRestoresTheBrand() {
        var state = policy()
        record(64, &state)
        state.record(sample(0), scopeID: "home:all", ownerID: "feed", isActive: true, interaction: .animating)
        XCTAssertEqual(state.collapseProgress, 0)
    }
    func testShortContentAndInvalidSamples() {
        var state = policy()
        record(32, &state)
        state.record(sample(.nan), scopeID: "home:all", ownerID: "feed", isActive: true, interaction: .dragging)
        XCTAssertEqual(state.collapseProgress, 0.5)
        state.record(sample(32, top: 0, height: 300), scopeID: "home:all", ownerID: "feed",
                     isActive: true, interaction: .dragging)
        XCTAssertEqual(state.collapseProgress, 0)
    }
}
