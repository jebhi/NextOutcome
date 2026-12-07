import Foundation
import MarketsDomain

/// Public event/series pagination stays scoped even when callers supply invalid sizes.
struct CommentPageRequest {
    let scope: CommentScope
    let sort: CommentSort
    let holdersOnly: Bool
    let offset: Int
    let limit: Int

    init(scope: CommentScope, sort: CommentSort, holdersOnly: Bool, offset: Int, limit: Int) {
        self.scope = scope
        self.sort = sort
        self.holdersOnly = holdersOnly
        self.offset = max(0, offset)
        self.limit = min(100, max(1, limit))
    }

    var query: [String: String] {
        var values = ["parent_entity_type": scope.entityType, "parent_entity_id": scope.id,
                      "limit": String(limit), "offset": String(offset),
                      "order": sort == .mostLiked ? "reactionCount" : "createdAt", "ascending": "false"]
        if holdersOnly { values["holders_only"] = "true" }
        return values
    }

    var countPath: String {
        let collection: String
        switch scope {
        case .event: collection = "events"
        case .series: collection = "series"
        }
        let allowedCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let encodedID = scope.id.addingPercentEncoding(withAllowedCharacters: allowedCharacters) ?? ""
        return "/\(collection)/\(encodedID)/comments/count"
    }

    func nextCursor(comments: [CommentDTO]) -> String? {
        let rootCount = comments.lazy.filter { $0.parentCommentID == nil }.count
        return nextCursor(rootCount: rootCount)
    }

    func nextCursor(rootCount: Int) -> String? {
        guard rootCount >= limit else { return nil }
        let next = offset.addingReportingOverflow(rootCount)
        return next.overflow ? nil : String(next.partialValue)
    }
}
