import XCTest
import Foundation
@testable import OrderbookPresentation

final class BTCLiveCountdownTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)
    private var end: Date { start.addingTimeInterval(300) }

    func testPositiveFractionalSecondRoundsUpInOrdinaryPill() {
        let value = BTCLiveCountdown(start: start, end: end, now: end.addingTimeInterval(-0.2))
        XCTAssertEqual(value.remainingSeconds, 1)
        XCTAssertEqual(value.text, "00:01")
        XCTAssertEqual(value.phase, .critical)
        XCTAssertFalse(value.isEnded)
        XCTAssertEqual(value.predictedProgress, 0)
    }

    func testPhasesUseHalfAndQuarterOfTheActualWindow() {
        let cases: [(TimeInterval, BTCLiveCountdownPhase)] = [
            (149.9, .normal), (150, .warning), (224.9, .warning), (225, .critical)
        ]
        for (elapsed, phase) in cases {
            let value = BTCLiveCountdown(start: start, end: end, now: start.addingTimeInterval(elapsed))
            XCTAssertEqual(value.phase, phase)
        }
        let hourly = BTCLiveCountdown(start: start, end: start.addingTimeInterval(3_600),
                                      now: start.addingTimeInterval(2_700))
        XCTAssertEqual(hourly.phase, .critical)
    }

    func testRingTargetsTheNextSecondAndClampsBeforeTheWindow() {
        let value = BTCLiveCountdown(start: start, end: end, now: start.addingTimeInterval(90))
        XCTAssertEqual(value.progress, 210 / 300.0, accuracy: 0.000_001)
        XCTAssertEqual(value.predictedProgress, 209 / 300.0, accuracy: 0.000_001)
        let pending = BTCLiveCountdown(start: start, end: end, now: start.addingTimeInterval(-5))
        XCTAssertEqual(pending.progress, 1)
        XCTAssertEqual(pending.predictedProgress, 1)
    }

    func testEndAndInvalidDurationRemoveProgress() {
        let ended = BTCLiveCountdown(start: start, end: end, now: end)
        XCTAssertTrue(ended.isEnded)
        XCTAssertEqual(ended.remainingSeconds, 0)
        XCTAssertEqual(ended.text, "Ended")
        XCTAssertEqual(ended.progress, 0)
        XCTAssertEqual(ended.predictedProgress, 0)
        XCTAssertNil(ended.phase)
        let invalid = BTCLiveCountdown(start: end, end: end, now: start)
        XCTAssertEqual(invalid.progress, 0)
        XCTAssertEqual(invalid.predictedProgress, 0)
        XCTAssertEqual(invalid.phase, .critical)
    }
}
