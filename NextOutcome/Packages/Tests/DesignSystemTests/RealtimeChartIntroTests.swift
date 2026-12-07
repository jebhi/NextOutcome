import XCTest
@testable import DesignSystem
#if canImport(UIKit)
import UIKit
#endif

final class RealtimeChartIntroTests: XCTestCase {
    private let configuration = RealtimeChartConfiguration.probabilityDetail(window: .fixed(start: 0, end: 10), isLive: false)

    func testPreparedStrokeNeedsTwoConnectedPointsAndPositiveBounds() throws {
        let model = RealtimeLineChartModel(configuration: configuration)
        model.layout(width: 320, height: 220)
        var state = RealtimeChartIntroState()
        func prepare(_ samples: [RealtimeChartSample]) throws -> Bool {
            model.update(series: [.init(id: "a", name: "A", samples: samples)], configuration: configuration,
                         contextID: "event", time: 10, monotonicTime: 0)
            return try XCTUnwrap(model.frame(at: 0).series.first).hasDrawableStroke
        }
        let first = RealtimeChartSample(timestamp: 1, value: 0.3)
        let second = RealtimeChartSample(timestamp: 9, value: 0.3)
        XCTAssertFalse(try prepare([]))
        XCTAssertFalse(try prepare([first]))
        XCTAssertFalse(try prepare([first, .init(timestamp: 9, value: 0.7, startsNewSegment: true)]))
        XCTAssertFalse(state.beginIfEligible(enabled: true, hasBounds: true, hasPreparedPath: false, reduceMotion: false))
        XCTAssertTrue(try prepare([first, second]))
        XCTAssertFalse(state.beginIfEligible(enabled: true, hasBounds: false, hasPreparedPath: true, reduceMotion: false))
        XCTAssertFalse(state.beginIfEligible(enabled: false, hasBounds: true, hasPreparedPath: true, reduceMotion: false))
        XCTAssertTrue(state.beginIfEligible(enabled: true, hasBounds: true, hasPreparedPath: true, reduceMotion: false))
        model.layout(width: 420, height: 240)
        let relaid = try XCTUnwrap(model.frame(at: 0).series.first)
        XCTAssertFalse(state.beginIfEligible(enabled: true, hasBounds: true, hasPreparedPath: relaid.hasDrawableStroke, reduceMotion: false))
    }

    func testExplicitReplayRevisionOnlyRearmsOnce() {
        var state = RealtimeChartIntroState()
        XCTAssertTrue(state.beginIfEligible(enabled: true, hasBounds: true, hasPreparedPath: true, reduceMotion: false))
        state.updateReplayRevision(nil)
        XCTAssertTrue(state.hasPlayedIntro)
        state.updateReplayRevision(2)
        XCTAssertFalse(state.hasPlayedIntro)
        XCTAssertTrue(state.beginIfEligible(enabled: true, hasBounds: true, hasPreparedPath: true, reduceMotion: false))
        state.updateReplayRevision(2)
        XCTAssertTrue(state.hasPlayedIntro)
    }

    func testReducedMotionShowsFinalStrokeAndConsumesIntro() {
        var state = RealtimeChartIntroState()
        XCTAssertFalse(state.beginIfEligible(enabled: true, hasBounds: true, hasPreparedPath: true, reduceMotion: true))
        XCTAssertTrue(state.hasPlayedIntro)
        XCTAssertFalse(state.beginIfEligible(enabled: true, hasBounds: true, hasPreparedPath: true, reduceMotion: false))
        XCTAssertEqual(RealtimeChartIntroState.duration, 0.5)
        XCTAssertEqual(RealtimeChartIntroState.animationKey, "introStroke")
    }

#if canImport(UIKit)
    @MainActor func testIntroUsesBothPathPiecesThroughRelayoutAndRestoresThemOnExit() throws {
        let parent = CALayer()
        let cache = ChartLayerCache(in: parent, endpointParent: parent)
        func segment(_ start: CGFloat, _ end: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: start, y: 10))
            path.addLine(to: CGPoint(x: end, y: 20))
            return path
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        cache.body.path = segment(0, 50)
        cache.body.setAffineTransform(CGAffineTransform(translationX: 5, y: 0))
        cache.head.path = segment(55, 80)
        cache.startIntro()
        let reveal = try XCTUnwrap(cache.traceContainer.sublayers?.last as? CAShapeLayer)
        XCTAssertTrue(cache.body.isHidden && cache.head.isHidden)
        XCTAssertEqual(reveal.path?.boundingBoxOfPath.minX, 5)
        XCTAssertEqual(reveal.path?.boundingBoxOfPath.maxX, 80)
        cache.head.path = segment(55, 110)
        cache.updateIntroPath()
        XCTAssertTrue(cache.traceContainer.sublayers?.last === reveal)
        XCTAssertEqual(reveal.path?.boundingBoxOfPath.maxX, 110)
        XCTAssertNotNil(reveal.animation(forKey: "introStroke"))
        cache.finishLineAnimations()
        XCTAssertNil(reveal.animation(forKey: "introStroke"))
        XCTAssertNil(reveal.superlayer)
        XCTAssertFalse(cache.body.isHidden || cache.head.isHidden)
    }

    @MainActor func testInstalledAnimationAndFinalLayerValue() throws {
        let line = CAShapeLayer()
        let path = UIBezierPath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: 100, y: 20))
        line.path = path.cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        ChartIntroStroke.add(to: line)
        let animation = try XCTUnwrap(line.animation(forKey: "introStroke") as? CABasicAnimation)
        XCTAssertEqual(animation.keyPath, "strokeEnd")
        XCTAssertEqual((animation.fromValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual((animation.toValue as? NSNumber)?.doubleValue, 1)
        XCTAssertEqual(animation.duration, 0.5)
        let actual = try XCTUnwrap(animation.timingFunction)
        let expected = CAMediaTimingFunction(name: .easeOut)
        for index in 1...2 {
            var actualPoint = [Float](repeating: 0, count: 2)
            var expectedPoint = actualPoint
            actual.getControlPoint(at: index, values: &actualPoint)
            expected.getControlPoint(at: index, values: &expectedPoint)
            XCTAssertEqual(actualPoint, expectedPoint)
        }
        XCTAssertTrue(animation.isRemovedOnCompletion)
        XCTAssertEqual(line.strokeEnd, 1)
    }
#endif
}
