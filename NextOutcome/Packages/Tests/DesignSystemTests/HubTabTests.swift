import XCTest
import SwiftUI
@testable import DesignSystem

final class HubTabTests: XCTestCase {
    func test_all_sendsNoTagFilter() {
        // Gamma has a real "all" tag (id 100215), but filtering by it returns only the couple
        // of events literally tagged "all" — not the whole feed. The default tab must send
        // no tag at all, so this assertion is the guard against a very quiet regression.
        XCTAssertEqual(HubTab.all.id, "all")
        XCTAssertEqual(HubTab.all.title, "All")
        XCTAssertNil(HubTab.all.tagID)
    }

    func test_fallbackNav_leadsWithAllAndIsSlugKeyed() {
        XCTAssertEqual(HubTab.fallbackNav.first, HubTab.all)
        // Every entry is keyed by its Gamma slug so a fetched tab replaces it cleanly.
        XCTAssertEqual(
            HubTab.fallbackNav.map(\.id),
            ["all", "breaking", "live", "politics", "sports", "crypto",
             "compute", "esports", "commodities", "iran", "finance", "geopolitics", "tech", "elections",
             "pop-culture", "economy", "weather", "art"]
        )
    }

    func test_homeNavigationKeepsFivePinnedDestinationsAndRefreshesTagIDs() {
        let ranked = [
            HubTab.topic("politics", "Politics", "22"),
            HubTab.topic("crypto", "Crypto", "23"),
            HubTab.topic("sports", "Sports", "24"),
            HubTab.topic("commodities", "Commodities", "25"),
            HubTab.topic("new-topic", "New topic", "26")
        ]

        let tabs = HubTab.homeNavigation(ranked: ranked)

        XCTAssertEqual(tabs.map(\.id), ["all", "sports", "crypto", "commodities", "politics"])
        XCTAssertEqual(tabs.map(\.title), ["Home", "Sports", "Crypto", "Commodities", "Politics"])
        XCTAssertEqual(tabs.map(\.tagID), [nil, "24", "23", "25", "22"])
        XCTAssertEqual(tabs.count, 5)
    }

    func test_predictionNavigation_omitsHiddenTopicsFromFetchedAndFallbackTabs() {
        let hidden: [HubTab] = [.topic("combos", "Combos"), .newest, .topic("spain-election", "Spain"),
                                .topic("spain-elections", "Spain"), .topic("renamed", "España", "106304")]
        let tabs = HubTab.predictionNavigation(ranked: hidden + [.sports])

        XCTAssertTrue(tabs.allSatisfy { !hidden.contains($0) })
        XCTAssertTrue(tabs.contains(.sports))
    }

    func test_esports_isTheEsportsTagNotGames() {
        // The rail injects this entry (Gamma's nav row omits it), so unlike the other route
        // identifiers its tagID is actually queried. `100639` is the broader `games` tag and
        // would silently widen the hub to every game market.
        XCTAssertEqual(HubTab.esports.id, "esports")
        XCTAssertEqual(HubTab.esports.tagID, "64")
    }

    func test_fallbackNav_isTextOnly() {
        // Fetched tags carry no glyph, so the fallback must not either — otherwise the rail
        // visibly changes shape the moment the live row arrives.
        XCTAssertTrue(HubTab.fallbackNav.allSatisfy { $0.glyph == nil })
    }

    func test_routeIdentifiers_matchTheirGammaSlugs() {
        // These exist only so RootView can match the selected tab against a bespoke hub.
        XCTAssertEqual(HubTab.politics.id, "politics")
        XCTAssertEqual(HubTab.sports.id, "sports")
        XCTAssertEqual(HubTab.worldCup.id, "world-cup")
        XCTAssertEqual(HubTab.breaking.id, "breaking")
    }

    func test_equality_isByIDOnly() {
        let a = HubTab(id: "x", title: "A", glyph: nil, activeColor: .red, tagID: "1")
        let b = HubTab(id: "x", title: "B", glyph: "star", activeColor: .blue, tagID: "2")
        XCTAssertEqual(a, b)
    }

    func test_fetchedTab_matchesRouteIdentifier() {
        // The load-bearing consequence of id-only equality: a tab built from the fetched
        // nav row routes to the bespoke hub without any id bookkeeping.
        let fetched = HubTab(id: "sports", title: "Sports", glyph: nil,
                             activeColor: .primary, tagID: "1")
        XCTAssertEqual(fetched, HubTab.sports)
    }
}
