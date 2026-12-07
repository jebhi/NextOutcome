import Foundation
import MarketsDomain
import LiveStatsDomain

enum EventSportsIdentity {
    static func isMatch(_ event: Event) -> Bool {
        let sports = event.gameID?.isEmpty == false || kind(for: event) != .unknown
            || event.tags.contains { $0.id == "64" || $0.slug == "sports" || $0.slug == "esports" }
        return sports && SportsMatchParticipants.identifiedTeams(for: event).count == 2
    }
    static func kind(for event: Event) -> SportKind {
        let leagues = (event.initialResult?.teams ?? []).compactMap(\.league)
        let prefix = event.slug.split(separator: "-").first.map(String.init)
        for identity in leagues + [prefix].compactMap({ $0 }) + event.tags.map(\.slug) {
            let kind = SportKind(league: identity)
            if kind != .unknown { return kind }
        }
        return .unknown
    }
}

/// A resolution/statistics website is not automatically a broadcast. Only identifiable watch
/// destinations get an entry; opening one never writes network data or collects credentials.
enum SportsBroadcast {
    static func url(from source: String?) -> URL? {
        guard let source, let url = URL(string: source), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), url.user == nil, url.password == nil else { return nil }
        func domain(_ name: String) -> Bool { host == name || host.hasSuffix("." + name) }
        let components = url.pathComponents.filter { $0 != "/" }
        if domain("twitch.tv") || domain("kick.com") || domain("douyu.com") {
            return components.isEmpty ? nil : url
        }
        if domain("youtu.be") { return components.isEmpty ? nil : url }
        if domain("youtube.com") {
            let video = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            return video?.isEmpty == false || components.contains("live") || components.contains("streams") ? url : nil
        }
        if host == "live.bilibili.com", !components.isEmpty { return url }
        if domain("lolesports.com"), components.contains("live") { return url }
        if domain("espn.com"), components.first == "watch" { return url }
        return nil
    }
}
