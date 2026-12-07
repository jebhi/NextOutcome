import XCTest
import Foundation
@testable import OrderbookDomain

final class CryptoSpotRecoveryStateTests: XCTestCase {
    func testRecoveryDependsOnAdvancingTimestampAndStopsWithConsumer() async {
        let state = CryptoSpotRecoveryState()
        let start = ContinuousClock.now
        let date = Date(timeIntervalSince1970: 100)
        let missing = await state.needsRecovery(at: start, staleAfter: .seconds(10))
        XCTAssertTrue(missing)
        await state.record(date, at: start)
        let fresh = await state.needsRecovery(at: start.advanced(by: .seconds(9)), staleAfter: .seconds(10))
        XCTAssertFalse(fresh)
        await state.record(date, at: start.advanced(by: .seconds(9)))
        let stalled = await state.needsRecovery(at: start.advanced(by: .seconds(10)), staleAfter: .seconds(10))
        XCTAssertTrue(stalled)
        await state.record(date.addingTimeInterval(1), at: start.advanced(by: .seconds(11)))
        let resumed = await state.needsRecovery(at: start.advanced(by: .seconds(12)), staleAfter: .seconds(10))
        XCTAssertFalse(resumed)
        await state.finish()
        let ended = await state.needsRecovery(at: start.advanced(by: .seconds(99)), staleAfter: .seconds(10))
        XCTAssertFalse(ended)
    }
}
