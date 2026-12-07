import Foundation

/// Gamma discussions are shared by series when an event belongs to one.
public enum CommentScope: Hashable, Sendable {
    case event(id: String)
    case series(id: String)

    public var id: String {
        switch self { case .event(let id), .series(let id): return id }
    }
    public var entityType: String {
        switch self { case .event: return "Event"; case .series: return "Series" }
    }
    public var isValid: Bool { !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

public extension Event {
    var discussionScope: CommentScope {
        if let seriesID, !seriesID.isEmpty { return .series(id: seriesID) }
        return .event(id: id)
    }
}

public enum CommentRequestError: Error { case invalidScope }
