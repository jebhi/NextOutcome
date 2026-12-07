import XCTest
import MarketsDomain

final class CommentScopeTests: XCTestCase {
    func testEventWithSeriesUsesTheSharedSeriesDiscussion() {
        let event = Event(id: "1", title: "Test", slug: "test", markets: [], volume: 0, imageURL: nil, seriesID: "99")
        XCTAssertEqual(event.discussionScope, .series(id: "99"))
        XCTAssertEqual(event.discussionScope.entityType, "Series")
    }
    func testMissingSeriesUsesOnlyTheActualEventID() {
        let event = Event(id: "1", title: "Test", slug: "test", markets: [], volume: 0, imageURL: nil)
        XCTAssertEqual(event.discussionScope, .event(id: "1"))
        XCTAssertFalse(CommentScope.event(id: " ").isValid)
    }
}
