import Foundation

/// Loads a bounded set of related open events for an event detail page.
public struct FetchEventRecommendationsUseCase: Sendable {
    private let repository: MarketRepository

    public init(repository: MarketRepository) {
        self.repository = repository
    }

    public func execute(event: Event, limit: Int = 6) async throws -> [Event] {
        let count = min(max(limit, 0), 6)
        guard count > 0 else { return [] }
        let seriesID = event.seriesID.flatMap { $0.isEmpty ? nil : $0 }
        let tagID = Self.relatedTag(for: event)?.id
        if let seriesID {
            let events = try await repository.fetchEventRecommendations(seriesID: seriesID, tagID: nil, limit: count * 2 + 1)
            try Task.checkCancellation()
            let selected = Self.selected(events, excluding: event, limit: count)
            if !selected.isEmpty { return selected }
        }
        guard let tagID else { return [] }
        let events = try await repository.fetchEventRecommendations(seriesID: nil, tagID: tagID, limit: count * 2 + 1)
        try Task.checkCancellation()
        return Self.selected(events, excluding: event, limit: count)
    }

    static func relatedTag(for event: Event) -> Tag? {
        let tags = event.tags.filter { !$0.id.isEmpty }
        if let prefix = event.slug.split(separator: "-").first,
           let league = tags.first(where: { $0.slug.lowercased() == prefix.lowercased() }) {
            return league
        }
        let broadTags: Set<String> = ["sports", "games", "esports", "politics", "crypto", "world"]
        return tags.first { !broadTags.contains($0.slug.lowercased()) } ?? tags.first
    }

    static func selected(_ events: [Event], excluding source: Event, limit: Int) -> [Event] {
        var seen = Set<String>()
        return Array(events.filter { event in
            event.id != source.id && event.slug != source.slug && !event.slug.isEmpty
                && event.closed != true && !event.isResolved
                && event.markets.contains { $0.isActive && !$0.isResolved }
                && seen.insert(event.id).inserted
        }.prefix(limit))
    }
}
