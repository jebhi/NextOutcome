import XCTest
import MarketsDomain

final class HotMarketSelectionTests: XCTestCase {
    private func event(_ id: String, dayVolume: Decimal, totalVolume: Decimal = 0,
                       active: Bool = true, resolved: Bool = false, closed: Bool? = nil) -> Event {
        let market = Market(id: id, question: id, slug: id, outcomes: [], volume: totalVolume,
                            liquidity: 0, endDate: nil, isResolved: resolved, isActive: active, imageURL: nil)
        return Event(id: id, title: id, slug: id, markets: [market], volume: totalVolume,
                     imageURL: nil, volume24hr: dayVolume, closed: closed)
    }

    func testRanksReportedDayVolumeInsteadOfLifetimeVolume() {
        let lifetimeLeader = event("lifetime", dayVolume: 1, totalVolume: 100000)
        let dayLeader = event("day", dayVolume: 20, totalVolume: 20)
        XCTAssertEqual(HotMarketSelection.events([lifetimeLeader, dayLeader]).map(\.id), ["day", "lifetime"])
    }

    func testDeduplicatesAndKeepsTiesStableWhenCapped() {
        let a = event("a", dayVolume: 10), b = event("b", dayVolume: 10), c = event("c", dayVolume: 1)
        XCTAssertEqual(HotMarketSelection.events([b, a, a, b, c], limit: 2).map(\.id), ["a", "b"])
    }

    func testOmitsClosedInactiveResolvedAndMissingVolume() {
        let candidates = [event("closed", dayVolume: 100, closed: true),
                          event("resolved", dayVolume: 100, resolved: true),
                          event("inactive", dayVolume: 100, active: false),
                          event("missing", dayVolume: 0), event("invalid", dayVolume: .nan),
                          event("active", dayVolume: 3)]
        XCTAssertEqual(HotMarketSelection.events(candidates).map(\.id), ["active"])
    }

    func testNonpositiveLimitReturnsNoEvents() {
        XCTAssertTrue(HotMarketSelection.events([event("a", dayVolume: 1)], limit: 0).isEmpty)
        XCTAssertTrue(HotMarketSelection.events([event("a", dayVolume: 1)], limit: -1).isEmpty)
    }
}
