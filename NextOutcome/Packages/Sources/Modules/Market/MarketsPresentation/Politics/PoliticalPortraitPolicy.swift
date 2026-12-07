import Foundation
import MarketsDomain

/// Only supplied candidate identities and thumbnails are used; party/issue art is not a person.
enum PoliticalPortraitPolicy {
    private static let politicalTags: Set<String> = ["politics", "elections", "us-elections", "presidential-election", "presidential-elections", "2026-midterms", "midterms"]
    private static let nonPeople: Set<String> = ["yes", "no", "other", "others", "none", "tie", "draw", "democrat", "democrats", "democratic", "democratic party", "republican", "republicans", "republican party", "independent", "independents", "d", "r"]

    static func isPolitical(_ event: Event) -> Bool {
        event.tags.contains { politicalTags.contains($0.slug.lowercased()) }
    }

    static func candidateName(_ market: Market) -> String? {
        let supplied = market.groupItemTitle ?? market.primaryOutcome?.title
        guard let name = supplied?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              !nonPeople.contains(name.lowercased()) else { return nil }
        return name
    }

    static func portrait(_ market: Market) -> URL? {
        guard candidateName(market) != nil else { return nil }
        return valid(market.iconURL) ?? valid(market.imageURL)
    }

    static func headerPortrait(_ event: Event) -> URL? {
        guard isPolitical(event), event.markets.count == 1, let market = event.markets.first else { return nil }
        return portrait(market)
    }

    private static func valid(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme), url.host != nil else { return nil }
        return url
    }
}
