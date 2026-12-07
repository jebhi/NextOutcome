import XCTest

/// Regressions for cold-launch navigation-bar layout and shared Home-page destinations.
/// Uses live feeds, like the rest of the UI suite; run on an iOS simulator or device.
final class HomePagingStartupUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testColdLaunchSurvivesAsyncCategoryLoading() throws {
        let app = testApp()
        for launch in 1...3 {
            app.terminate()
            app.launch()
            assertHomeRoot(app, selected: "all")
            assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad,
                          "Cold launch should load the Home feed")

            // The regression occurred after Home appeared, as network-loaded tabs landed.
            // Sample stability after the feed is present instead of accepting one frame.
            for _ in 0..<8 {
                Thread.sleep(forTimeInterval: 1)
                XCTAssertEqual(app.state, .runningForeground,
                               "Home must remain alive after the category fetch")
                assertHomeRoot(app, selected: "all")
            }
            attachScreenshot(of: app, named: "Home cold launch \(launch)")
        }
    }

    @MainActor
    func testCategorySwipesKeepOneFixedNavigationBar() throws {
        let app = testApp()
        app.launch()
        assertHomeRoot(app, selected: "all")
        let barFrame = app.navigationBars.firstMatch.frame
        let railFrame = identified(app, "home.categoryRail").frame

        for slug in ["politics", "sports"] {
            swipePage(app, left: true)
            assertHomeRoot(app, selected: slug)
            assertFixedChrome(app, barFrame: barFrame, railFrame: railFrame)
        }
        for slug in ["politics", "all"] {
            swipePage(app, left: false)
            assertHomeRoot(app, selected: slug)
            assertFixedChrome(app, barFrame: barFrame, railFrame: railFrame)
        }
        attachScreenshot(of: app, named: "Home returned after category swipes")
    }

    @MainActor
    func testRootRoutesRemainAvailableAcrossCachedPages() throws {
        let app = testApp()
        app.launch()
        assertHomeRoot(app, selected: "all")
        openAndReturn(app, prefix: "home.event.", selected: "all", tap: .title,
                      marker: "Comments and activity")
        openAndReturn(app, prefix: "home.market.", selected: "all", tap: .title, marker: "Embed")
        openAndReturn(app, prefix: "home.market.", selected: "all", tap: .probability, marker: "Embed")

        // Cached pages do not own routes; the stable stack root must serve every category.
        swipePage(app, left: true)
        assertHomeRoot(app, selected: "politics")
        openAndReturn(app, prefix: "home.event.", selected: "politics", tap: .title,
                      marker: "Comments and activity")
        openAndReturn(app, prefix: "home.market.", selected: "politics", tap: .title, marker: "Embed")
        openAndReturn(app, prefix: "home.market.", selected: "politics", tap: .probability, marker: "Embed")
        openAndReturn(app, prefix: "home.midterms", selected: "politics", marker: "Chamber")

        let crypto = app.buttons["home.category.crypto"]
        assertAppears(crypto, timeout: UIWait.ui, "Crypto should be available in the rail")
        if !crypto.isHittable { identified(app, "home.categoryRail").swipeLeft() }
        XCTAssertTrue(crypto.waitForHittable(timeout: UIWait.ui))
        crypto.tap()
        assertHomeRoot(app, selected: "crypto")
        openAndReturn(app, prefix: "home.liveWindow.", selected: "crypto", marker: "Chart mode")
        attachScreenshot(of: app, named: "Crypto returned after live-window detail")

        // Return to an already-created feed after visiting several cached categories.
        let all = app.buttons["home.category.all"]
        for _ in 0..<4 where !all.isHittable { identified(app, "home.categoryRail").swipeRight() }
        XCTAssertTrue(all.waitForHittable(timeout: UIWait.ui))
        all.tap()
        assertHomeRoot(app, selected: "all")
        openAndReturn(app, prefix: "home.event.", selected: "all", tap: .title,
                      marker: "Comments and activity")
        openAndReturn(app, prefix: "home.market.", selected: "all", tap: .title, marker: "Embed")
    }

    @MainActor
    private func testApp() -> XCUIApplication {
        let app = XCUIApplication()
        // Pin only the test process's language so labels do not depend on saved settings.
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-app.language", "english"]
        return app
    }

    @MainActor
    private func assertHomeRoot(_ app: XCUIApplication, selected slug: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        assertAppears(identified(app, "home.categoryPager"), timeout: UIWait.ui,
                      "Home should expose its page container", file: file, line: line)
        let selected = app.buttons["home.category.\(slug)"].firstMatch
        assertAppears(selected, timeout: UIWait.ui, "Category should exist", file: file, line: line)
        let selection = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"),
                                                 object: selected)
        XCTAssertEqual(XCTWaiter.wait(for: [selection], timeout: UIWait.ui), .completed,
                       "The visible page and selected rail category must agree", file: file, line: line)
        XCTAssertEqual(app.state, .runningForeground, file: file, line: line)
        XCTAssertEqual(app.navigationBars.count, 1,
                       "Home pages must share a single navigation bar", file: file, line: line)
        XCTAssertFalse(backButton(app).exists, "Category paging must stay at the Home root",
                       file: file, line: line)
    }

    @MainActor
    private func assertFixedChrome(_ app: XCUIApplication, barFrame: CGRect, railFrame: CGRect) {
        XCTAssertEqual(app.navigationBars.firstMatch.frame.minY, barFrame.minY, accuracy: 1)
        XCTAssertEqual(app.navigationBars.firstMatch.frame.height, barFrame.height, accuracy: 1)
        XCTAssertEqual(identified(app, "home.categoryRail").frame.minY,
                       railFrame.minY, accuracy: 1, "The rail should remain above the moving pages")
    }

    @MainActor
    private func swipePage(_ app: XCUIApplication, left: Bool) {
        let page = identified(app, "home.categoryPager")
        let start = page.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.85 : 0.15, dy: 0.65))
        let end = page.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.15 : 0.85, dy: 0.65))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    private func openAndReturn(_ app: XCUIApplication, prefix: String, selected slug: String,
                               tap: RouteTap = .link, marker: String) {
        let link = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
        assertAppears(link, timeout: UIWait.firstLoad, "The selected page should load a \(prefix) route")
        XCTAssertTrue(app.scrollTo(link), "The route must become tappable")
        switch tap {
        case .link:
            link.tap()
        case .title:
            // Tap the visible text itself, rather than the surrounding link's center.
            let title = link.staticTexts.firstMatch
            assertAppears(title, timeout: UIWait.ui, "The route should expose its visible title")
            XCTAssertTrue(title.isHittable, "The title should accept a tap")
            title.tap()
        case .probability:
            // A readout is decorative, so its coordinates must activate the enclosing row.
            let value = link.descendants(matching: .any).matching(identifier: "market.probabilityQuote").firstMatch
            assertAppears(value, timeout: UIWait.ui, "The result row should show its framed percentage")
            value.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        }
        let back = backButton(app)
        assertAppears(back, timeout: UIWait.ui, "The selected page's route should push a detail")
        assertAppears(app.buttons[marker].firstMatch, timeout: UIWait.load,
                      "The registered route should render the expected detail content")
        XCTAssertEqual(app.navigationBars.count, 1, "Detail should use the same Home stack")
        back.tap()
        assertHomeRoot(app, selected: slug)
    }

    private enum RouteTap { case link, title, probability }

    @MainActor
    private func backButton(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars.buttons.matching(
            NSPredicate(format: "identifier == 'Back' OR label == 'Back' OR label == 'Polymarket'")
        ).firstMatch
    }

    @MainActor
    private func identified(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
