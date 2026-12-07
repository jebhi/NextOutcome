import Foundation

/// How long a state stays trustworthy and how often it may be resent, per market kind.
///
/// Without a push service the app can only update an activity while it is running. The
/// stale date tells the system when to flag the content (`context.isStale`) so a frozen
/// quote is never shown as current. Values are project choices, not platform constants.
public enum ActivityFreshness {
    public static func staleInterval(for kind: MarketActivityAttributes.Kind, phase: MarketActivityState.Phase) -> TimeInterval? {
        switch (kind, phase) {
        case (_, .resolved), (_, .unavailable): nil
        case (.upDown, .live), (.upDown, .awaitingResult): 20
        case (.upDown, .upcoming): 60
        case (.sports, .live), (.sports, .awaitingResult): 120
        case (.sports, .upcoming): 900
        case (.event, _): 900
        }
    }

    /// Minimum spacing between two updates of the same activity.
    public static func minimumUpdateInterval(for kind: MarketActivityAttributes.Kind) -> TimeInterval {
        switch kind {
        case .upDown: 1
        case .sports: 2
        case .event: 5
        }
    }

    public static func staleDate(for kind: MarketActivityAttributes.Kind, state: MarketActivityState) -> Date? {
        staleInterval(for: kind, phase: state.phase).map { state.updatedAt.addingTimeInterval($0) }
    }
}

/// Deep link opened when the user taps an activity:
/// `nextoutcome://event/<slug>?kind=<kind>[&windowEnd=<unix seconds>]`.
public enum ActivityLink {
    public static let scheme = "nextoutcome"

    public struct Target: Equatable, Sendable {
        public let slug: String
        public let kind: MarketActivityAttributes.Kind
        /// End of the round shown when the link was made; Up/Down series roll forward.
        public let windowEnd: Date?
    }

    public static func url(for attributes: MarketActivityAttributes, state: MarketActivityState? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "event"
        components.path = "/" + attributes.eventSlug
        var items = [URLQueryItem(name: "kind", value: attributes.kind.rawValue)]
        if let end = state?.upDown?.windowEnd {
            items.append(URLQueryItem(name: "windowEnd", value: String(Int(end.timeIntervalSince1970))))
        }
        components.queryItems = items
        return components.url
    }

    public static func target(from url: URL) -> Target? {
        guard url.scheme == scheme, url.host == "event",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let slug = String(components.path.drop(while: { $0 == "/" }))
        guard !slug.isEmpty else { return nil }
        let items = components.queryItems ?? []
        let kind = items.first(where: { $0.name == "kind" })?.value.flatMap(MarketActivityAttributes.Kind.init(rawValue:)) ?? .event
        let windowEnd = items.first(where: { $0.name == "windowEnd" })?.value.flatMap(TimeInterval.init)
            .map(Date.init(timeIntervalSince1970:))
        return Target(slug: slug, kind: kind, windowEnd: windowEnd)
    }
}
