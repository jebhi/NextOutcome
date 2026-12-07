import XCTest
import MarketsDomain

final class EventFeedMergeTests: XCTestCase {
    private func event(_ id: String, volume: Decimal, end: TimeInterval = 0) -> Event {
        Event(id: id, title: id, slug: id, markets: [], volume: volume, imageURL: nil,
              volume24hr: volume, endDate: Date(timeIntervalSince1970: end))
    }
    func testOverlappingTopicPagesShowEachMarketOnce() {
        let a = event("a", volume: 2), b = event("b", volume: 10), c = event("c", volume: 3)
        XCTAssertEqual(EventFeedMerge.events([a, b, b, c, a], sort: .volume24h).map(\.id), ["b", "c", "a"])
    }
    func testSelectedSortIsAppliedAcrossTopicPages() {
        XCTAssertEqual(EventFeedMerge.events([event("a", volume: 10, end: 30), event("b", volume: 1, end: 20)], sort: .endingSoon).map(\.id), ["b", "a"])
    }
    func testEqualValuesHaveStableOrder() {
        XCTAssertEqual(EventFeedMerge.events([event("b", volume: 2), event("a", volume: 2)], sort: .volume24h).map(\.id), ["a", "b"])
    }
}
