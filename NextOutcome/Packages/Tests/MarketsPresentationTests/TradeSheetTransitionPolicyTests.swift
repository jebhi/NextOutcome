import XCTest
@testable import MarketsPresentation
#if os(iOS)
import UIKit
#endif

final class TradeSheetTransitionPolicyTests: XCTestCase {
    func testPanRequiresStrictlyDownwardDominantVelocity() {
        XCTAssertTrue(TradeSheetTransitionPolicy.canBegin(velocityX: 0, velocityY: 1, scrollOffsets: []))
        XCTAssertTrue(TradeSheetTransitionPolicy.canBegin(velocityX: -9, velocityY: 10, scrollOffsets: []))
        XCTAssertFalse(TradeSheetTransitionPolicy.canBegin(velocityX: 10, velocityY: 10, scrollOffsets: []))
        XCTAssertFalse(TradeSheetTransitionPolicy.canBegin(velocityX: -10, velocityY: 10, scrollOffsets: []))
        XCTAssertFalse(TradeSheetTransitionPolicy.canBegin(velocityX: 0, velocityY: 0, scrollOffsets: []))
        XCTAssertFalse(TradeSheetTransitionPolicy.canBegin(velocityX: 0, velocityY: -1, scrollOffsets: []))
    }

    func testEverySelectedScrollMustBeAtItsAdjustedTop() {
        XCTAssertTrue(TradeSheetTransitionPolicy.canBegin(velocityX: 0, velocityY: 20, scrollOffsets: [-18, 0, 1]))
        XCTAssertFalse(TradeSheetTransitionPolicy.canBegin(velocityX: 0, velocityY: 20, scrollOffsets: [0, 1.001]))
        XCTAssertFalse(TradeSheetTransitionPolicy.canBegin(velocityX: .nan, velocityY: 20, scrollOffsets: []))
        XCTAssertFalse(TradeSheetTransitionPolicy.canBegin(velocityX: 0, velocityY: 20, scrollOffsets: [.infinity]))
    }

    func testInteractiveProgressClampsBothEndsAndRejectsInvalidHeight() {
        XCTAssertEqual(TradeSheetTransitionPolicy.progress(translation: -20, height: 100), 0)
        XCTAssertEqual(TradeSheetTransitionPolicy.progress(translation: 30, height: 100), 0.3)
        XCTAssertEqual(TradeSheetTransitionPolicy.progress(translation: 200, height: 100), 1)
        XCTAssertEqual(TradeSheetTransitionPolicy.progress(translation: 20, height: 0), 0)
        XCTAssertEqual(TradeSheetTransitionPolicy.progress(translation: .nan, height: 100), 0)
    }

    func testReleaseThresholdsAreStrictAndCancellationAlwaysWins() {
        XCTAssertFalse(TradeSheetTransitionPolicy.shouldFinish(translation: 300, height: 1_000, velocity: 800, cancelled: false))
        XCTAssertTrue(TradeSheetTransitionPolicy.shouldFinish(translation: 301, height: 1_000, velocity: 0, cancelled: false))
        XCTAssertTrue(TradeSheetTransitionPolicy.shouldFinish(translation: 0, height: 1_000, velocity: 801, cancelled: false))
        XCTAssertTrue(TradeSheetTransitionPolicy.shouldFinish(translation: 400, height: 1_000, velocity: -100, cancelled: false))
        XCTAssertTrue(TradeSheetTransitionPolicy.shouldFinish(translation: 0, height: 0, velocity: 801, cancelled: false))
        XCTAssertFalse(TradeSheetTransitionPolicy.shouldFinish(translation: 900, height: 1_000, velocity: 2_000, cancelled: true))
    }

    func testSpringVelocityUsesTheSignedDirectionOfTheRemainingTravel() {
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 400, height: 1_000, velocity: 1_200, finishing: true), 2)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 400, height: 1_000, velocity: -600, finishing: true), -1)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 990, height: 1_000, velocity: 800, finishing: true), 15)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 100, height: 1_000, velocity: -600, finishing: false), 6)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 100, height: 1_000, velocity: 600, finishing: false), -6)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 10, height: 1_000, velocity: 800, finishing: false), -15)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 400, height: 1_000, velocity: -12_000, finishing: true), -15)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 1_100, height: 1_000, velocity: 800, finishing: true), 0)
        XCTAssertEqual(TradeSheetTransitionPolicy.springVelocity(translation: 0, height: 1_000, velocity: 800, finishing: false), 0)
    }

    func testFinishTimingCarriesReleaseVelocityIntoTheCubic() {
        for translation in [0.0, 80, 340, 790] {
            let distance = 800 - translation
            for velocity in [1.0, 100, 801, 1_500, 6_000, 100_000_000] {
                let timing = TradeSheetTransitionPolicy.finishTiming(translation: translation, height: 800, velocity: velocity)
                XCTAssertGreaterThan(timing.duration, 0)
                XCTAssertLessThanOrEqual(timing.duration, TradeSheetTransitionPolicy.finishDuration)
                XCTAssertEqual(3 * timing.firstControlPointY * distance / timing.duration, velocity, accuracy: velocity * 1e-12)
            }
        }
    }

    func testFinishTimingRemainsMonotonicForEveryReleaseSpeed() {
        for velocity in [0.0, 100, 800, 1_500, 6_000, 100_000_000] {
            let timing = TradeSheetTransitionPolicy.finishTiming(translation: 340, height: 800, velocity: velocity)
            var previous = 0.0
            for step in 0...1_000 {
                let time = Double(step) / 1_000
                let inverse = 1 - time
                let position = 3 * inverse * inverse * time * timing.firstControlPointY
                    + 3 * inverse * time * time + time * time * time
                XCTAssertGreaterThanOrEqual(position, previous)
                XCTAssertLessThanOrEqual(position, 1)
                previous = position
            }
            XCTAssertEqual(previous, 1)
        }
    }

    func testFinishTimingStopsAtTheTargetAndRejectsInvalidGeometry() {
        for velocity in [0.0, -600, .nan, .infinity] {
            let timing = TradeSheetTransitionPolicy.finishTiming(translation: 340, height: 800, velocity: velocity)
            XCTAssertEqual(timing, .init(duration: TradeSheetTransitionPolicy.finishDuration, firstControlPointY: 0))
        }
        XCTAssertEqual(TradeSheetTransitionPolicy.finishTiming(translation: 800, height: 800, velocity: 1_500).duration, 0)
        XCTAssertEqual(TradeSheetTransitionPolicy.finishTiming(translation: 900, height: 800, velocity: 1_500).duration, 0)
        XCTAssertEqual(TradeSheetTransitionPolicy.finishTiming(translation: 0, height: 0, velocity: 1_500).duration, 0)
        XCTAssertEqual(TradeSheetTransitionPolicy.finishTiming(translation: .nan, height: 800, velocity: 1_500).duration, 0)
    }

    func testTransitionTiming() {
        XCTAssertEqual(TradeSheetTransitionPolicy.presentationDuration, 0.4)
        XCTAssertEqual(TradeSheetTransitionPolicy.dismissalDuration, 0.15)
        XCTAssertEqual(TradeSheetTransitionPolicy.finishDuration, 0.25)
        XCTAssertEqual(TradeSheetTransitionPolicy.cancelDuration, 0.35)
        XCTAssertEqual(TradeSheetTransitionPolicy.cancelDamping, 0.88)
    }

    func testBackdropUsesTheOriginalDoubleAndRestoresThroughoutTheDrag() {
        XCTAssertEqual(TradeSheetTransitionPolicy.backdropScaleDelta.bitPattern, 0x3fb1eb851eb851e8)
        XCTAssertEqual(TradeSheetTransitionPolicy.backdropMinimumScale.bitPattern, 0x3fedc28f5c28f5c3)
        let corners = TradeSheetTransitionPolicy.CornerRadii(topLeft: 40, topRight: 42, bottomLeft: 44, bottomRight: 46)
        let initial = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 0, presentingHeight: 800, corners: corners)
        XCTAssertEqual(initial.scale, 0.93)
        XCTAssertEqual(initial.translationY, 13.99999999999999)
        XCTAssertEqual(initial.corners, corners)
        let quarter = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 0.25, presentingHeight: 800, corners: corners)
        XCTAssertEqual(quarter.scale, 0.9475)
        XCTAssertEqual(quarter.translationY, 10.499999999999993)
        XCTAssertEqual(quarter.corners, .init(topLeft: 30, topRight: 31.5, bottomLeft: 33, bottomRight: 34.5))
        let half = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 0.5, presentingHeight: 800, corners: corners)
        XCTAssertEqual(half.scale, 0.9650000000000001)
        XCTAssertEqual(half.translationY, 6.999999999999995)
        XCTAssertEqual(half.corners, .init(topLeft: 20, topRight: 21, bottomLeft: 22, bottomRight: 23))
    }

    func testBackdropCompletionAndCancellationRestoreTheirDifferentEndpoints() {
        let corners = TradeSheetTransitionPolicy.CornerRadii(topLeft: 40, topRight: 42, bottomLeft: 44, bottomRight: 46)
        let complete = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 1, presentingHeight: 800, corners: corners)
        XCTAssertEqual(complete.scale, 1)
        XCTAssertEqual(complete.translationY, 0)
        XCTAssertEqual(complete.corners, .zero)
        XCTAssertTrue(complete.corners.isZero)
        let cancel = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 0, presentingHeight: 800, corners: corners)
        XCTAssertEqual(cancel.scale, 0.93)
        XCTAssertEqual(cancel.translationY, 13.99999999999999)
        XCTAssertEqual(cancel.corners, corners)
    }

    func testBackdropReadsPresentingHeightAndDoesNotClampHelperProgress() {
        let corners = TradeSheetTransitionPolicy.CornerRadii(topLeft: 40, topRight: 42, bottomLeft: 44, bottomRight: 46)
        let outside = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 1.5, presentingHeight: 800, corners: corners)
        XCTAssertEqual(outside.scale, 1.035)
        XCTAssertEqual(outside.translationY, -6.9999999999999964)
        XCTAssertEqual(outside.corners, .init(topLeft: -20, topRight: -21, bottomLeft: -22, bottomRight: -23))
        let resized = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 0, presentingHeight: 400, corners: corners)
        XCTAssertEqual(resized.translationY, 6.999999999999995)
        let zeroHeight = TradeSheetTransitionPolicy.backdropGeometry(dismissalProgress: 0, presentingHeight: 0, corners: corners)
        XCTAssertEqual(zeroHeight.translationY, 0)
        XCTAssertEqual(zeroHeight.scale, 0.93)
    }

    func testMixedZeroCornersRemainExplicitUntilAllFourAreZero() {
        let corners = TradeSheetTransitionPolicy.CornerRadii(topLeft: 0, topRight: 45, bottomLeft: 45, bottomRight: 0)
        XCTAssertFalse(corners.isZero)
        let halfway = corners.scaled(by: 0.5)
        XCTAssertEqual(halfway, .init(topLeft: 0, topRight: 22.5, bottomLeft: 22.5, bottomRight: 0))
        XCTAssertFalse(halfway.isZero)
        XCTAssertTrue(corners.scaled(by: 0).isZero)
    }

    func testCancelledDismissalKeepsTheSamePresentationSession() {
        var state = TradeSheetPresentationState<String>()
        state.request("first")
        XCTAssertEqual(state.beginPresentation(), "first")
        state.didPresent(true)
        state.willDismiss()
        XCTAssertFalse(state.didDismiss(false))
        XCTAssertEqual(state.phase, .shown)
        XCTAssertEqual(state.presentedID, "first")
        XCTAssertFalse(state.needsDismissal)
        XCTAssertNil(state.beginPresentation())
    }

    func testItemReplacementWaitsForThePreviousDismissalAndPreservesTheNewSelection() {
        var state = TradeSheetPresentationState<String>()
        state.request("first")
        _ = state.beginPresentation()
        state.didPresent(true)
        state.request("next")
        XCTAssertTrue(state.needsDismissal)
        XCTAssertNil(state.beginPresentation())
        state.willDismiss()
        XCTAssertFalse(state.didDismiss(true))
        XCTAssertEqual(state.requestedID, "next")
        XCTAssertEqual(state.beginPresentation(), "next")
    }

    func testRapidCloseAndReopenOfTheSameIDStartsANewSession() {
        var state = TradeSheetPresentationState<String>()
        state.request("same")
        _ = state.beginPresentation()
        state.didPresent(true)
        state.request(nil)
        state.request("same")
        XCTAssertTrue(state.needsDismissal)
        state.willDismiss()
        XCTAssertFalse(state.didDismiss(true))
        XCTAssertEqual(state.beginPresentation(), "same")
    }

    func testSameIDRefreshAndDuplicateCompletionDoNotCreateExtraSessions() {
        var state = TradeSheetPresentationState<String>()
        state.request("same")
        _ = state.beginPresentation()
        state.didPresent(true)
        state.request("same")
        XCTAssertFalse(state.needsDismissal)
        state.willDismiss()
        XCTAssertTrue(state.didDismiss(true))
        XCTAssertFalse(state.didDismiss(true))
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.requestedID)
        XCTAssertNil(state.beginPresentation())
    }

    func testOwnerRemovalDuringPresentationCanDismissAfterEntryFinishes() {
        var state = TradeSheetPresentationState<String>()
        state.request("first")
        _ = state.beginPresentation()
        state.request(nil)
        state.willDismiss()
        XCTAssertEqual(state.phase, .presenting)
        state.didPresent(true)
        XCTAssertTrue(state.needsDismissal)
        state.willDismiss()
        XCTAssertFalse(state.didDismiss(true))
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.requestedID)
    }

    func testFailedPresentationReleasesTheSessionForRetry() {
        var state = TradeSheetPresentationState<String>()
        state.request("first")
        _ = state.beginPresentation()
        state.didPresent(false)
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.presentedID)
        XCTAssertEqual(state.beginPresentation(), "first")
    }
}

#if os(iOS)
@MainActor
final class TradeSheetTransitionTests: XCTestCase {
    func testFastReleaseAppliesItsFinalPositionBeforeFinishing() {
        let host = TradeSheetHostingController()
        let context = TradeSheetTestTransitionContext(source: host)
        host.driver.startInteractiveTransition(context)

        host.driver.endInteraction(at: 340, cancelled: false, velocity: 1_500)

        XCTAssertEqual(context.updatedTranslations, [0, 340])
        XCTAssertEqual(context.translationAtFinish, 340)
        XCTAssertEqual(context.finishCount, 1)
    }

    func testFastReleaseBeforeContextPreservesItsFinalPositionAndVelocity() {
        let host = TradeSheetHostingController()
        let context = TradeSheetTestTransitionContext(source: host)

        host.driver.endInteraction(at: 340, cancelled: false, velocity: 1_500)
        XCTAssertEqual(context.finishCount, 0)
        host.driver.startInteractiveTransition(context)

        XCTAssertEqual(context.updatedTranslations, [340])
        XCTAssertEqual(context.translationAtFinish, 340)
        XCTAssertEqual(context.finishCount, 1)
    }

    func testFastReleaseUsesVelocityMatchedCubicTimingInTheDriver() {
        let host = TradeSheetHostingController()
        host.view.bounds = CGRect(x: 0, y: 0, width: 390, height: 800)
        let context = TradeSheetTestTransitionContext(source: host)
        host.driver.startInteractiveTransition(context)

        host.driver.endInteraction(at: 340, cancelled: false, velocity: 6_000)

        guard let animator = host.driver.settlement,
              let timing = animator.timingParameters as? UICubicTimingParameters else {
            return XCTFail("A finishing flick must use cubic timing.")
        }
        XCTAssertEqual(animator.duration, 0.23, accuracy: 1e-12)
        XCTAssertEqual(timing.controlPoint1, CGPoint(x: 1.0 / 3.0, y: 1))
        XCTAssertEqual(timing.controlPoint2, CGPoint(x: 2.0 / 3.0, y: 1))
        XCTAssertEqual(context.translationAtFinish, 340)
    }

    func testSlowReleaseRetainsThePolicySlopeInTheDriver() {
        let host = TradeSheetHostingController()
        host.view.bounds = CGRect(x: 0, y: 0, width: 390, height: 800)
        let context = TradeSheetTestTransitionContext(source: host)
        host.driver.startInteractiveTransition(context)

        host.driver.endInteraction(at: 340, cancelled: false, velocity: 100)

        guard let animator = host.driver.settlement,
              let timing = animator.timingParameters as? UICubicTimingParameters else {
            return XCTFail("A completed drag must use cubic timing.")
        }
        XCTAssertEqual(animator.duration, 0.25)
        XCTAssertEqual(timing.controlPoint1.y, 25.0 / 1_380, accuracy: 1e-12)
    }

    func testLightDragCancellationPreservesItsSignedReleaseVelocity() {
        for velocity in [-100.0, 100] {
            let host = TradeSheetHostingController()
            host.view.bounds = CGRect(x: 0, y: 0, width: 390, height: 800)
            let context = TradeSheetTestTransitionContext(source: host)
            host.driver.startInteractiveTransition(context)

            host.driver.endInteraction(at: 80, cancelled: false, velocity: velocity)

            guard let animator = host.driver.settlement,
                  let timing = animator.timingParameters as? UISpringTimingParameters else {
                return XCTFail("A light drag must return with spring timing.")
            }
            XCTAssertEqual(animator.duration, TradeSheetTransitionPolicy.cancelDuration)
            XCTAssertEqual(timing.initialVelocity.dy, -velocity / 80)
            XCTAssertEqual(context.translationAtCancel, 80)
            XCTAssertTrue(context.transitionWasCancelled)
            XCTAssertEqual(context.finishCount, 0)
        }
    }

    func testInteractionAndSettlementKeepTheCallersSafeAreaInsets() {
        let host = TradeSheetHostingController()
        host.view.bounds = CGRect(x: 0, y: 0, width: 390, height: 800)
        host.additionalSafeAreaInsets.top = 17
        let context = TradeSheetTestTransitionContext(source: host)
        host.driver.startInteractiveTransition(context)

        host.driver.endInteraction(at: 340, cancelled: false, velocity: 1_500)

        XCTAssertEqual(context.updatedAdditionalSafeAreaTops, [17, 17])
        XCTAssertEqual(host.additionalSafeAreaInsets.top, 17)
    }
}

@MainActor
private final class TradeSheetTestTransitionContext: NSObject, UIViewControllerContextTransitioning {
    let containerView = UIView()
    let isAnimated = true
    let isInteractive = true
    private(set) var transitionWasCancelled = false
    let presentationStyle = UIModalPresentationStyle.custom
    let targetTransform = CGAffineTransform.identity
    private let source: UIViewController
    private(set) var updatedTranslations: [CGFloat] = []
    private(set) var updatedAdditionalSafeAreaTops: [CGFloat] = []
    private(set) var translationAtFinish: CGFloat?
    private(set) var translationAtCancel: CGFloat?
    private(set) var finishCount = 0

    init(source: UIViewController) { self.source = source }

    func updateInteractiveTransition(_ percentComplete: CGFloat) {
        updatedTranslations.append(source.view.transform.ty)
        updatedAdditionalSafeAreaTops.append(source.additionalSafeAreaInsets.top)
    }
    func finishInteractiveTransition() {
        translationAtFinish = source.view.transform.ty
        finishCount += 1
    }
    func cancelInteractiveTransition() {
        translationAtCancel = source.view.transform.ty
        transitionWasCancelled = true
    }
    func pauseInteractiveTransition() {}
    func completeTransition(_ didComplete: Bool) {}
    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? {
        key == .from ? source : nil
    }
    func view(forKey key: UITransitionContextViewKey) -> UIView? {
        key == .from ? source.view : nil
    }
    func initialFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
    func finalFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
}
#endif
