//
//  TabNavigationUITest.swift
//  NextOutcome
//
//  Created by Sok Pich on 19/07/2026.
//
//  TC-010, TC-011: every tab renders its root screen, and each tab keeps its
//  own NavigationStack state when switching away and back (RootView builds
//  all view models once at launch, so nothing should reload).
//

import XCTest

final class TabNavigationUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testHomeSearchTransitionHitches() {
        let app = XCUIApplication.launched()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Home should load before measuring tab switches")
        let search = app.searchTab
        let home = app.homeTab
        search.tap()
        assertAppears(app.searchFields.firstMatch, timeout: UIWait.ui, "Search should open on the first tap")
        home.tap()
        measure(metrics: [XCTHitchMetric(application: app)]) {
            search.tap()
            home.tap()
        }
        XCTAssertTrue(home.isSelected)
    }

    @MainActor
    func testHomeAccountTransitionHitches() {
        let app = XCUIApplication.launched()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Home should load before measuring tab switches")
        let account = app.accountTab
        let home = app.homeTab
        account.tap()
        assertAppears(app.buttons["account.settings"], timeout: UIWait.ui, "Account should open on the first tap")
        home.tap()
        measure(metrics: [XCTHitchMetric(application: app)]) {
            account.tap()
            home.tap()
        }
        XCTAssertTrue(home.isSelected)
    }

    @MainActor
    func testSearchHomeRoundTripsRetainQueryCategoryAndScrollPosition() throws {
        let app = XCUIApplication.launched()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Home should load")
        let selectedCategory = app.homeCategoryRail.buttons.allElementsBoundByIndex.first { $0.isSelected }?.identifier
        let anchor = try scrolledHomeAnchor(in: app)
        app.searchTab.tap()
        let field = app.searchFields.firstMatch
        assertAppears(field, timeout: UIWait.ui, "Search field should appear")
        field.tap()
        field.typeText("Bitcoin")
        for _ in 0..<3 {
            app.homeTab.tap()
            assertAppears(app.anyVolumeLabel, timeout: UIWait.ui, "Home should retain its feed")
            if let selectedCategory {
                XCTAssertTrue(app.buttons[selectedCategory].isSelected)
            }
            assertHomeAnchor(anchor, in: app)
            app.searchTab.tap()
            assertAppears(field, timeout: UIWait.ui, "Search should remain reachable")
            XCTAssertEqual(field.value as? String, "Bitcoin")
        }
        app.homeTab.tap()
        attachScreenshot(of: app, named: "Home after repeated Search tab switches")
    }

    /// TC-010: cycle through all four tabs and verify each root's anchor UI.
    @MainActor
    func testAllTabsRender() throws {
        let app = XCUIApplication.launched()
        assertAppears(app.tabBars.firstMatch, timeout: UIWait.ui, "Expected the tab bar")

        // 1. Home — pinned rail + a loaded card.
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad,
                      "Home/Trending should load market cards")
        attachScreenshot(of: app, named: "Tab 1 — Home")

        // Home's Breaking category lists the biggest 24h movers; rows expose a
        //    "Up/Down N percent over 24 hours" accessibility label.
        app.selectHomeCategory("Breaking")
        let moverRow = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "percent over 24 hours"))
            .firstMatch
        assertAppears(moverRow, timeout: UIWait.firstLoad,
                      "The Breaking category should list movers with 24h-change labels")
        attachScreenshot(of: app, named: "Home category — Breaking")

        // 2. Perpetual futures retain their own native search and root scroll.
        app.perpsTab.tap()
        assertAppears(app.scrollViews["root.scroll.perps"], timeout: UIWait.ui,
                      "Perps should render its root viewport")
        XCTAssertTrue(app.perpsTab.isSelected)
        let header = app.descendants(matching: .any).matching(identifier: "perps.header").firstMatch
        let hero = app.descendants(matching: .any).matching(identifier: "perps.discoveryHero").firstMatch
        assertAppears(header, timeout: UIWait.ui, "Perps should show its fixed header")
        assertAppears(hero, timeout: UIWait.ui, "Perps should show its first content section")
        XCTAssertLessThanOrEqual(hero.frame.minY - header.frame.maxY, 2,
                                 "The root scroll must begin directly below the fixed header")
        attachScreenshot(of: app, named: "Tab 2 — Perps")

        // 3. Personal destinations remain under Account.
        app.accountTab.tap()
        assertAppears(app.buttons["account.settings"], timeout: UIWait.ui,
                      "Account should offer personal settings")
        attachScreenshot(of: app, named: "Tab 3 — Account")

        // 4. Search keeps its native search role and keyboard-capable field.
        app.searchTab.tap()
        assertAppears(app.searchFields.firstMatch, timeout: UIWait.ui,
                      "Search should render its own searchable root")
        XCTAssertTrue(app.searchTab.isSelected)
        attachScreenshot(of: app, named: "Tab 4 — Search")

        // And back Home without a reload flash. The rail's first chip is the unfiltered
        // feed, labelled "Home" by the pinned category rail — not "Trending".
        app.homeTab.tap()
        assertAppears(app.homeCategoryRail, timeout: UIWait.ui,
                      "Returning to Home should restore the category rail immediately")
    }

    /// TC-011: Home retains the same visible event at the same scroll position.
    @MainActor
    func testHomeStateRetainedAcrossTabSwitch() throws {
        let app = XCUIApplication.launched()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Feed should load")

        let anchor = try scrolledHomeAnchor(in: app)
        attachScreenshot(of: app, named: "Home — scrolled before tab switch")

        app.accountTab.tap()
        assertAppears(app.buttons["account.settings"], timeout: UIWait.ui,
                      "Account should render")
        app.homeTab.tap()

        assertAppears(app.anyVolumeLabel, timeout: UIWait.ui,
                      "Home content should be retained, not refetched, after a tab switch")
        assertHomeAnchor(anchor, in: app)
        attachScreenshot(of: app, named: "Home — after tab round-trip")
    }

    @MainActor
    private func scrolledHomeAnchor(in app: XCUIApplication) throws -> (identifier: String, minY: CGFloat) {
        let scroll = app.scrollViews["root.scroll.home.all"]
        assertAppears(scroll, timeout: UIWait.ui, "Home should expose its owning vertical scroll")
        scroll.swipeUp()
        scroll.swipeUp()
        let anchor = try XCTUnwrap(app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.event."))
            .allElementsBoundByIndex.first { element in
                element.isHittable && element.frame.minY > scroll.frame.minY + 48
                    && element.frame.maxY < app.tabBars.firstMatch.frame.minY
            }, "The scrolled Home feed should contain a visible event title")
        return (anchor.identifier, anchor.frame.minY)
    }

    @MainActor
    private func assertHomeAnchor(_ anchor: (identifier: String, minY: CGFloat), in app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let event = app.descendants(matching: .any).matching(identifier: anchor.identifier).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: UIWait.ui), "The same Home event should remain mounted",
                      file: file, line: line)
        XCTAssertTrue(event.isHittable, "The previously visible event should still be visible", file: file, line: line)
        XCTAssertEqual(event.frame.minY, anchor.minY, accuracy: 2,
                       "Tab round-trips should preserve the owning feed's vertical position", file: file, line: line)
    }
}
