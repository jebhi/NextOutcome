import SwiftUI

/// One tab in the home screen's top-level category rail.
public struct HubTab: Identifiable, @unchecked Sendable {
    /// Stable identity used for selection/highlighting and equality — always the Gamma tag
    /// slug, so a fetched tab and a hardcoded route identifier compare equal.
    public let id: String
    /// The human-readable label shown on the chip for this category.
    public let title: String
    /// Leading SF Symbol; `nil` when the chip is text-only.
    public let glyph: String?
    /// Text/glyph color when this chip is the active one.
    public let activeColor: Color
    /// The Gamma tag id sent to the API when this tab is selected, or `nil` for "no filter".
    ///
    /// The default Trending tab has no category tag. Its `.all` identity is a local route,
    /// distinct from the Gamma tag named `all` (id `100215`).
    public let tagID: String?

    /// Creates a hub tab.
    public init(id: String, title: String, glyph: String?, activeColor: Color, tagID: String?) {
        self.id = id
        self.title = title
        self.glyph = glyph
        self.activeColor = activeColor
        self.tagID = tagID
    }

    /// Stable route for the Trending tab, selected on launch.
    public static let all = HubTab(id: "all", title: "Trending", glyph: nil, activeColor: DSColor.accent, tagID: nil)

    public static let worldCup = HubTab(id: "world-cup", title: "World Cup", glyph: "soccerball", activeColor: DSColor.categoryGold, tagID: "519")
    public static let esports = topic("esports", "Esports", "64")
    public static let breaking = topic("breaking", "Breaking", "198")
    public static let politics = topic("politics", "Politics", "2")
    public static let sports = topic("sports", "Sports", "1")
    public static let live = topic("live", "Live")
    public static let newest = topic("new", "New")

    public static func topic(_ id: String, _ title: String, _ tagID: String? = nil) -> HubTab {
        HubTab(id: id, title: title, glyph: nil, activeColor: DSColor.textPrimary, tagID: tagID)
    }

    /// The combined Predict rails. Dedicated routes above have their own data sources.
    public static let fallbackNav: [HubTab] = [
        .all, .breaking, .live,
        .politics, .sports, topic("crypto", "Crypto", "21"), topic("compute", "Compute", "104967"),
        .esports, topic("commodities", "Commodities", "101031"), topic("iran", "Iran", "78"),
        topic("finance", "Finance", "120"), topic("geopolitics", "Geopolitics", "100265"),
        topic("tech", "Tech", "1401"), topic("elections", "Elections", "144"),
        topic("pop-culture", "Culture", "596"), topic("economy", "Economy", "100328"),
        topic("weather", "Weather", "84"), topic("art", "Art", "1422")
    ]

    public var isVisibleInPredictionNavigation: Bool {
        switch id {
        case "perps", "combos", "new", "newest", "latest", "spain", "spain-election", "spain-elections": false
        default: tagID != "106304"
        }
    }

    /// Keep Gamma's live ranking and labels for supplied topics. Insert missing official
    /// categories next to their neighbours so an incomplete response still has every route.
    public static func predictionNavigation(ranked: [HubTab]) -> [HubTab] {
        let aliases = ["trending": "all", "for-you": "all", "home": "all", "culture": "pop-culture",
                       "econ": "economy", "economics": "economy"]
        var seen: Set<String> = ["all"]
        var row: [HubTab] = [.all]
        for tab in ranked where tab.isVisibleInPredictionNavigation {
            let id = aliases[tab.id] ?? tab.id
            guard seen.insert(id).inserted else { continue }
            if let known = fallbackNav.first(where: { $0.id == id }),
               tab.id != id || known.tagID == nil || known == .breaking {
                row.append(known)
            } else {
                row.append(tab)
            }
        }
        for (index, tab) in fallbackNav.enumerated() where seen.insert(tab.id).inserted {
            let following = fallbackNav.dropFirst(index + 1).first { next in row.contains(next) }
            let insertion = following.flatMap { row.firstIndex(of: $0) } ?? row.endIndex
            row.insert(tab, at: insertion)
        }
        return row
    }
}

extension HubTab: Equatable {
    /// Two tabs are equal iff their `id` matches — title/glyph/color/tagID never differ
    /// for the same id in practice, and comparing by id keeps `Set`/`==` cheap and matches
    /// the "is this the selected tab" intent used throughout the rail.
    public static func == (lhs: HubTab, rhs: HubTab) -> Bool { lhs.id == rhs.id }
}

extension HubTab: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
