import XCTest
import DesignSystem
@testable import MarketsPresentation

final class ProbabilityHistorySelectionStateTests: XCTestCase {
    func testInitialLoadAndSameRangeRefreshKeepTheAnimationRevisions() {
        var state = ProbabilityHistorySelectionState()
        XCTAssertTrue(state.commit(range: .all, requestRevision: 0, hasRealData: true, resetsIntro: true))
        state.invalidateCurrentRequest()
        XCTAssertTrue(state.commit(range: .all, requestRevision: 1, hasRealData: true, resetsIntro: true))
        XCTAssertEqual(state.dataRevision, 0)
        XCTAssertEqual(state.introReplayRevision, 0)
    }

    func testSelectedRangeMovesBeforeDisplayedRangeAndEachNewDatasetAnimatesOnce() {
        var state = ProbabilityHistorySelectionState()
        XCTAssertTrue(state.commit(range: .all, requestRevision: 0, hasRealData: true, resetsIntro: false))
        for (index, range) in [ChartTimeRange.oneHour, .sixHour, .oneDay].enumerated() {
            let previous = state.displayedRange
            state.select(range)
            XCTAssertEqual(state.selectedRange, range)
            XCTAssertEqual(state.displayedRange, previous)
            XCTAssertEqual(state.dataRevision, UInt64(index))
            let request = state.requestRevision
            XCTAssertTrue(state.commit(range: range, requestRevision: request, hasRealData: true, resetsIntro: false))
            XCTAssertTrue(state.commit(range: range, requestRevision: request, hasRealData: true, resetsIntro: false))
            XCTAssertEqual(state.displayedRange, range)
            XCTAssertEqual(state.dataRevision, UInt64(index + 1))
            XCTAssertEqual(state.introReplayRevision, 0)
        }
    }

    func testLateResponseCannotOverwriteReselectionEvenForSameRange() {
        var state = ProbabilityHistorySelectionState()
        state.select(.oneHour)
        let oldHour = state.requestRevision
        state.select(.sixHour)
        let oldSix = state.requestRevision
        state.select(.oneHour)
        XCTAssertFalse(state.commit(range: .oneHour, requestRevision: oldHour, hasRealData: true, resetsIntro: true))
        XCTAssertFalse(state.commit(range: .sixHour, requestRevision: oldSix, hasRealData: true, resetsIntro: true))
        XCTAssertEqual(state.displayedRange, .all)
        XCTAssertEqual(state.dataRevision, 0)
        XCTAssertTrue(state.commit(range: .oneHour, requestRevision: state.requestRevision, hasRealData: true, resetsIntro: true))
        XCTAssertEqual(state.displayedRange, .oneHour)
        XCTAssertEqual(state.introReplayRevision, 0)
    }

    func testEmptyOrFailedResponseOnlyAllowsAnimationWhenRetryDeliversNewSeries() {
        var state = ProbabilityHistorySelectionState()
        XCTAssertTrue(state.commit(range: .all, requestRevision: 0, hasRealData: true, resetsIntro: true))
        state.select(.sixHour)
        let request = state.requestRevision
        XCTAssertTrue(state.commit(range: .sixHour, requestRevision: request, hasRealData: false, resetsIntro: true))
        XCTAssertEqual(state.dataRevision, 0)
        XCTAssertEqual(state.introReplayRevision, 0)
        state.invalidateCurrentRequest()
        XCTAssertFalse(state.commit(range: .sixHour, requestRevision: request, hasRealData: true, resetsIntro: true))
        XCTAssertTrue(state.commit(range: .sixHour, requestRevision: state.requestRevision, hasRealData: true, resetsIntro: true))
        XCTAssertEqual(state.dataRevision, 1)
        XCTAssertEqual(state.introReplayRevision, 1)
    }
}
