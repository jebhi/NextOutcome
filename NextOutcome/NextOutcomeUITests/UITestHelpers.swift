//
//  UITestHelpers.swift
//  NextOutcome
//
//  Created by Sok Pich on 19/07/2026.
//
//  Shared launch, wait, scroll, and screenshot utilities for the UI suite.
//  Root chrome and owning vertical scrolls expose stable accessibility identifiers.
//

import XCTest

/// Live-status precondition for stream tests.
///
/// The hero only embeds a broadcast that is actually on air, so a test asserting a player
/// appears is really asserting something about the outside world. Checking that separately
/// lets the test skip on "the channel is dark" instead of failing, while a genuine
/// regression still fails.
///
/// Deliberately re-implements the marker check rather than importing `WebLiveStreamProber`:
/// a UI test target can't link the app's packages, and a precondition that shared the
/// production parser would go green whenever that parser broke.
enum BroadcastPrecondition {
    /// Whether a Twitch channel is broadcasting: `live`, `offAir`, or `unknown` when the
    /// check itself failed — an unreachable network must not read as "off air".
    enum Status { case live, offAir, unknown }

    static func twitchStatus(channel: String, timeout: TimeInterval = 15) async -> Status {
        guard let url = URL(string: "https://www.twitch.tv/\(channel)") else { return .unknown }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        // Twitch serves the marker-bearing server-rendered page to browser agents only.
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return .unknown }
        return html.contains("isLiveBroadcast") ? .live : .offAir
    }
}

/// Timeouts tuned for the live-network reality of this app (no mocks).
enum UIWait {
    /// First content load on a freshly launched app (Gamma/data API round trips).
    static let firstLoad: TimeInterval = 45
    /// Subsequent loads once the app is warm.
    static let load: TimeInterval = 20
    /// Pure UI transitions (pushes, toggles) that need no network.
    static let ui: TimeInterval = 10
}

extension XCUIApplication {

    /// Launches the app plainly, landing on Home ▸ Trending.
    static func launched() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        return app
    }

    /// Launches deep-linked into a category hub via the DEBUG-only
    /// `-preselectCategory <slug> <tagID>` argument handled in RootView.
    static func launched(preselecting slug: String, tagID: String,
                         extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-preselectCategory", slug, tagID]
        app.launchArguments += extraArguments
        app.launch()
        return app
    }

    /// Native tab order: Home, Perps, Account, Search-role.
    var homeTab: XCUIElement { tabBars.buttons.element(boundBy: 0) }
    /// Compatibility name: portfolio information now lives under Account.
    var portfolioTab: XCUIElement { accountTab }

    var perpsTab: XCUIElement { tabBars.buttons.element(boundBy: 1) }
    var accountTab: XCUIElement { tabBars.buttons.element(boundBy: 2) }
    var searchTab: XCUIElement { tabBars.buttons.element(boundBy: 3) }

    var homeCategoryRail: XCUIElement {
        descendants(matching: .any).matching(identifier: "home.categoryRail").firstMatch
    }
    var homeCategoryPager: XCUIElement {
        descendants(matching: .any).matching(identifier: "home.categoryPager").firstMatch
    }
    var rootBrand: XCUIElement {
        descendants(matching: .any).matching(identifier: "shell.brand").firstMatch
    }
    var headerAccountButton: XCUIElement {
        descendants(matching: .any).matching(identifier: "shell.account").firstMatch
    }
    func homeCategoryButton(_ id: String) -> XCUIElement { buttons["home.category.\(id)"] }

    /// Select a persistent rail button, not the obsolete toolbar category menu.
    /// Limit gestures to the rail so finding an offscreen category cannot page the feed.
    func selectHomeCategory(_ title: String) {
        let rail = homeCategoryRail
        XCTAssertTrue(rail.waitForExistence(timeout: UIWait.ui), "Home category rail should exist")
        let ids = ["Home": "all", "All": "all", "Politics": "politics", "Sports": "sports", "Crypto": "crypto",
                   "Esports": "esports", "World Cup": "world-cup", "Breaking": "breaking",
                   "Culture": "pop-culture", "Tech": "tech"]
        let byID = homeCategoryButton(ids[title] ?? title.lowercased().replacingOccurrences(of: " ", with: "-"))
        let byLabel = rail.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        for direction in [true, false] {
            for _ in 0..<12 {
                let option = byID.exists ? byID : byLabel
                if option.exists && option.isHittable { option.tap(); return }
                if direction { rail.swipeLeft() } else { rail.swipeRight() }
            }
        }
        XCTFail("Category '\(title)' should be reachable on its horizontal rail")
    }

    /// Any static text whose label contains "Vol" — the volume caption every
    /// market/event card renders. The cheapest content-agnostic proof that a
    /// feed of real cards is on screen.
    var anyVolumeLabel: XCUIElement {
        staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Vol")).firstMatch
    }

    /// The nav-bar back button, if a push happened.
    var backButton: XCUIElement {
        navigationBars.buttons.matching(identifier: "Back").firstMatch
    }

    /// Pops the top of the navigation stack, falling back to the
    /// interactive-pop edge swipe when the bar button is hidden.
    func goBack() {
        if backButton.exists {
            backButton.tap()
        } else {
            swipeRight()
        }
    }

    /// Performs the pull-to-refresh gesture on the frontmost scroll view.
    func pullToRefresh(in owner: XCUIElement? = nil) {
        let scroll = owner ?? (scrollViews.firstMatch.exists ? scrollViews.firstMatch : self)
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        start.press(forDuration: 0.15, thenDragTo: end)
    }

    /// Scrolls down until `element` is hittable or `maxSwipes` is exhausted.
    @discardableResult
    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 8) -> Bool {
        var swipes = 0
        while !element.isHittable && swipes < maxSwipes {
            swipeUp()
            swipes += 1
        }
        return element.isHittable
    }
}

extension XCUIElement {

    /// Waits for this element to become tappable, not merely present.
    ///
    /// `waitForExistence` returns as soon as the element is in the tree, which for a
    /// toolbar button can be a frame or two before it is laid out and hit-testable —
    /// long enough for a tap to land on whatever is underneath it.
    /// - Parameter timeout: How long to wait.
    /// - Returns: Whether it became hittable in time.
    func waitForHittable(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if exists && isHittable { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return exists && isHittable
    }
}

extension XCTestCase {

    /// Attaches a named, always-kept screenshot of the app to the test report.
    func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Waits for `element` and fails the test with `message` if it never appears.
    func assertAppears(_ element: XCUIElement,
                       timeout: TimeInterval,
                       _ message: String,
                       file: StaticString = #filePath,
                       line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), message,
                      file: file, line: line)
    }
}
