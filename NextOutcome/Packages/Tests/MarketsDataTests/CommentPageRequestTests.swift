import XCTest
import MarketsDomain
@testable import MarketsData

final class CommentPageRequestTests: XCTestCase {
    func testSeriesIDIsNotReplacedWithTheParentEvent() throws {
        let request = CommentPageRequest(scope: .series(id: "99"), sort: .mostLiked, holdersOnly: true, offset: 20, limit: 20)
        XCTAssertEqual(request.query["parent_entity_type"], "Series")
        XCTAssertEqual(request.query["parent_entity_id"], "99")
        XCTAssertEqual(request.query["offset"], "20")
        XCTAssertEqual(request.query["order"], "reactionCount")
        XCTAssertEqual(request.query["holders_only"], "true")
        XCTAssertEqual(request.countPath, "/series/99/comments/count")
        let rows = try comments(count: 20)
        XCTAssertEqual(request.nextCursor(comments: rows), "40")
        XCTAssertNil(request.nextCursor(comments: Array(rows.dropLast())))
    }
    func testInvalidPageSizesAreBoundedWithoutChangingScope() {
        let request = CommentPageRequest(scope: .event(id: "1"), sort: .newest, holdersOnly: false, offset: -1, limit: 500)
        XCTAssertEqual(request.offset, 0)
        XCTAssertEqual(request.limit, 100)
        XCTAssertEqual(request.query["parent_entity_type"], "Event")
        XCTAssertEqual(request.countPath, "/events/1/comments/count")
        XCTAssertNil(request.query["holders_only"])
    }
    func testRepliesDoNotAdvanceTheTopLevelOffset() throws {
        // Live Series 11433 with limit 2 returned two roots and five replies.
        let data = #"[{"id":"3286144"},{"id":"3173950"},{"id":"3179858","parentCommentID":"3173950"},{"id":"3179859","parentCommentID":"3173950"},{"id":"3192971","parentCommentID":"3173950"},{"id":"3198038","parentCommentID":"3173950"},{"id":"3284685","parentCommentID":"3173950"}]"#.data(using: .utf8)!
        let rows = try JSONDecoder().decode([CommentDTO].self, from: data)
        let request = CommentPageRequest(scope: .series(id: "11433"), sort: .newest, holdersOnly: false, offset: 0, limit: 2)
        XCTAssertEqual(rows.count, 7)
        XCTAssertEqual(request.nextCursor(comments: rows), "2")
        XCTAssertNil(request.nextCursor(comments: Array(rows.dropFirst())), "One root plus replies is a terminal page with limit 2")
    }
    func testCursorOverflowDoesNotWrapToAnEarlierPage() throws {
        let request = CommentPageRequest(scope: .event(id: "1"), sort: .newest, holdersOnly: false, offset: Int.max, limit: 1)
        XCTAssertNil(request.nextCursor(comments: try comments(count: 1)))
    }
    func testNumericCommentIDsStayStableAndMissingIDsDoNotInventMessages() throws {
        let data = #"[{"id":42,"body":"Test"},{"id":"42","body":"Test"},{"body":"Missing identity"}]"#.data(using: .utf8)!
        let rows = try JSONDecoder().decode([CommentDTO].self, from: data)
        XCTAssertEqual(rows[0].id, rows[1].id)
        XCTAssertEqual(MarketMapper.comments(from: rows).count, 2)
    }

    private func comments(count: Int) throws -> [CommentDTO] {
        let rows = (0..<count).map { ["id": String($0)] }
        return try JSONDecoder().decode([CommentDTO].self, from: JSONSerialization.data(withJSONObject: rows))
    }
}
