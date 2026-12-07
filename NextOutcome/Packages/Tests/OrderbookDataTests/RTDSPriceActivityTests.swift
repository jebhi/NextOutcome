import Foundation
import XCTest
@testable import OrderbookData

final class RTDSPriceActivityTests: XCTestCase {
    func testLiveSilenceRecoversBeforeTheInitialConnectionDeadline() async {
        let start = ContinuousClock.now
        let activity = RTDSPriceActivity(now: start)
        let slowConnection = await activity.isExpired(now: start.advanced(by: .seconds(20)), liveTimeout: .seconds(10))
        XCTAssertFalse(slowConnection, "First price still has a thirty-second connection budget")
        await activity.recordPrice(sourceTime: Date(timeIntervalSince1970: 100), now: start.advanced(by: .seconds(20)))
        let flowing = await activity.isExpired(now: start.advanced(by: .seconds(29)), liveTimeout: .seconds(10))
        let stalled = await activity.isExpired(now: start.advanced(by: .seconds(30)), liveTimeout: .seconds(10))
        XCTAssertFalse(flowing)
        XCTAssertTrue(stalled)
    }

    func testReplayedSourceTimestampDoesNotHideAStalledFeed() async {
        let start = ContinuousClock.now
        let source = Date(timeIntervalSince1970: 100)
        let activity = RTDSPriceActivity(now: start)
        await activity.recordPrice(sourceTime: source, now: start)
        await activity.recordPrice(sourceTime: source, now: start.advanced(by: .seconds(29)))
        let expired = await activity.isExpired(now: start.advanced(by: .seconds(30)))
        XCTAssertTrue(expired)
        await activity.recordPrice(sourceTime: source.addingTimeInterval(1), now: start.advanced(by: .seconds(31)))
        let resumed = await activity.isExpired(now: start.advanced(by: .seconds(32)))
        XCTAssertFalse(resumed)
    }
    func test_silentSubscriptionExpiresAtThirtySeconds() async {
        let start = ContinuousClock.now
        let activity = RTDSPriceActivity(now: start)
        let beforeDeadline = await activity.isExpired(now: start.advanced(by: .seconds(29)))
        let atDeadline = await activity.isExpired(now: start.advanced(by: .seconds(30)))
        let received = await activity.hasReceivedPrice
        XCTAssertFalse(beforeDeadline)
        XCTAssertTrue(atDeadline)
        XCTAssertFalse(received)
    }

    func test_matchingPriceResetsSilenceDeadline() async {
        let start = ContinuousClock.now
        let activity = RTDSPriceActivity(now: start)
        await activity.recordPrice(now: start.advanced(by: .seconds(20)))
        let beforeDeadline = await activity.isExpired(now: start.advanced(by: .seconds(49)))
        let atDeadline = await activity.isExpired(now: start.advanced(by: .seconds(50)))
        let received = await activity.hasReceivedPrice
        XCTAssertFalse(beforeDeadline)
        XCTAssertTrue(atDeadline)
        XCTAssertTrue(received)
    }
}
