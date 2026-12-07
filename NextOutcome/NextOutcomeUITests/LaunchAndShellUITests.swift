import XCTest

final class LaunchAndShellUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAppLaunchesToHomeWithCenteredPublicBrand() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-skipLaunchScreen"]
        app.launch()
        assertAppears(app.tabBars.firstMatch, timeout: UIWait.ui, "Expected the root tab bar")
        XCTAssertEqual(app.tabBars.buttons.count, 4, "Expected Home, Perps, Account, Search")
        XCTAssertTrue(app.homeTab.isSelected)
        assertCenteredBrand(in: app)
        assertHeaderAccount(in: app)
        assertAppears(app.homeCategoryRail, timeout: UIWait.ui, "Category rail must survive toolbar changes")
        app.selectHomeCategory("Breaking")
        assertCenteredBrand(in: app)
        assertHeaderAccount(in: app)
        app.perpsTab.tap()
        assertAppears(app.descendants(matching: .any).matching(identifier: "perps.header").firstMatch,
                      timeout: UIWait.ui, "Perps retains its dedicated trading header")
        attachScreenshot(of: app, named: "Public toolbar — centered brand")
    }

    @MainActor
    func testAccountSettingsAndSearchRemainReachable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-skipLaunchScreen"]
        app.launch()
        assertAppears(app.accountTab, timeout: UIWait.ui, "Account must remain a root destination")
        assertHeaderAccount(in: app)
        app.homeTab.tap()
        app.headerAccountButton.tap()
        XCTAssertTrue(app.accountTab.isSelected, "The header account entry should open the real Account tab")
        app.accountTab.tap()
        assertAppears(app.buttons["account.settings"], timeout: UIWait.ui, "Settings belong to Account")
        app.buttons["account.settings"].tap()
        assertAppears(app.navigationBars.buttons.firstMatch, timeout: UIWait.ui, "Settings keeps its native back route")
        app.navigationBars.buttons.firstMatch.tap()
        app.searchTab.tap()
        XCTAssertTrue(app.searchTab.isSelected)
        assertAppears(app.searchFields.firstMatch, timeout: UIWait.ui, "Search remains available on its own tab")
        app.homeTab.tap()
        XCTAssertFalse(app.searchFields.firstMatch.exists, "Home has no redundant search field")
    }

    @MainActor
    func testHomeBrandCollapsesOnlyForItsOwningVerticalScroll() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-skipLaunchScreen"]
        app.launch()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "A real scrollable Home feed should load")
        let scroll = app.scrollViews["root.scroll.home.all"]
        assertAppears(scroll, timeout: UIWait.ui, "Target the vertical owner, not the horizontal pager")
        assertCenteredBrand(in: app)
        scroll.swipeUp()
        assertBrandHidden(in: app)
        XCTAssertTrue(app.homeCategoryRail.exists, "The category rail is not the collapsing brand")
        XCTAssertTrue(app.navigationBars.firstMatch.exists, "The whole native navigation bar must remain")
        scroll.swipeDown()
        assertCenteredBrand(in: app)
    }

    @MainActor
    func testHomeBreakingRetainsScrollChromeWhenReturningFromPerps() throws {
        let app = XCUIApplication.launched(preselecting: "breaking", tagID: "198")
        let scroll = app.scrollViews["root.scroll.breaking"]
        assertAppears(scroll, timeout: UIWait.ui, "Home Breaking has an actual vertical owner")
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Breaking should have real scrollable rows")
        assertCenteredBrand(in: app)
        scroll.swipeUp()
        assertBrandHidden(in: app)
        app.perpsTab.tap()
        XCTAssertTrue(app.perpsTab.isSelected)
        app.homeTab.tap()
        assertBrandHidden(in: app)
        XCTAssertTrue(app.homeCategoryButton("breaking").isSelected)
    }

    @MainActor
    func testHomeHubVerticalRootsHaveScrollChromeAndUnderlap() throws {
        let roots = [("sports", "1", "root.scroll.sports.live"),
                     ("crypto", "21", "root.scroll.crypto"),
                     ("esports", "64", "root.scroll.esports"),
                     ("world-cup", "519", "root.scroll.worldCup")]
        for root in roots {
            let app = XCUIApplication.launched(preselecting: root.0, tagID: root.1)
            let scroll = app.scrollViews[root.2]
            assertAppears(scroll, timeout: UIWait.firstLoad, "\(root.0) must sample its actual vertical owner")
            assertRootUnderlap(scroll, in: app)
            assertCenteredBrand(in: app)
            attachScreenshot(of: app, named: "Root underlap — \(root.0)")
            app.terminate()
        }
    }

    @MainActor
    func testNativeFourRootViewportsUnderlapAndKeepLastAccountActionReachable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-skipLaunchScreen"]
        app.launch()
        XCTAssertEqual(app.tabBars.buttons.count, 4)
        assertRootUnderlap(app.scrollViews["root.scroll.home.all"], in: app)
        app.selectHomeCategory("Breaking")
        assertRootUnderlap(app.scrollViews["root.scroll.breaking"], in: app)
        app.perpsTab.tap()
        assertRootUnderlap(app.scrollViews["root.scroll.perps"], in: app)
        app.accountTab.tap()
        assertRootUnderlap(app.scrollViews["root.scroll.account"], in: app)
        // Globe moved from the Account toolbar menu into the pushed Settings list.
        app.buttons["account.settings"].tap()
        let globe = app.buttons["account.globe"]
        assertAppears(globe, timeout: UIWait.ui, "The Globe action remains reachable from Settings")
        XCTAssertTrue(app.scrollTo(globe, maxSwipes: 12), "Scroll clearance must keep the Globe action hittable")
        XCTAssertLessThanOrEqual(globe.frame.maxY, app.tabBars.firstMatch.frame.minY,
                                 "Last-action clearance must not strand the Globe action behind the tab bar")
        app.goBack()
        app.searchTab.tap()
        let search = app.searchFields.firstMatch
        assertAppears(search, timeout: UIWait.ui, "Native Search-role field remains")
        search.tap()
        search.typeText("Trump")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "Content underlap must not disable Search keyboard safe-area")
        let results = app.scrollViews["root.scroll.search"]
        guard results.waitForExistence(timeout: UIWait.firstLoad) else {
            throw XCTSkip("Live Search returned no results; its result-viewport underlap needs a real result feed")
        }
        // With keyboard raised the viewport deliberately stops above it, not under the tab bar.
        XCTAssertLessThanOrEqual(results.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        search.typeText("\n")
        // Submission behavior belongs to native Search. Check resting underlap only if it
        // dismisses the keyboard; a focused Search remains protected by the assertion above.
        if !app.keyboards.firstMatch.exists { assertRootUnderlap(results, in: app) }
    }

    @MainActor
    func testPerpsCollapseDoesNotRemoveNativeSearchOrNavigation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-skipLaunchScreen"]
        app.launch()
        app.perpsTab.tap()
        let scroll = app.scrollViews["root.scroll.perps"]
        assertAppears(scroll, timeout: UIWait.ui, "Perps owns its vertical viewport")
        assertAppears(app.staticTexts["Bitcoin"].firstMatch, timeout: UIWait.firstLoad,
                      "Wait for real Perps instruments before asserting scroll collapse")
        assertCenteredBrand(in: app)
        scroll.swipeUp()
        assertBrandHidden(in: app)
        XCTAssertTrue(app.navigationBars.firstMatch.exists, "Do not hide the whole Perps navigation bar")
        assertAppears(app.searchFields.firstMatch, timeout: UIWait.ui, "Perps search must survive brand collapse")
        scroll.swipeDown()
        assertCenteredBrand(in: app)
    }

    @MainActor
    private func assertRootUnderlap(_ scroll: XCUIElement, in app: XCUIApplication) {
        assertAppears(scroll, timeout: UIWait.ui, "Expected the owning vertical root viewport")
        XCTAssertGreaterThan(scroll.frame.maxY, app.tabBars.firstMatch.frame.minY + 1,
                             "Actual content viewport, not just the background, should continue under native tabs")
    }

    @MainActor
    private func assertBrandHidden(in app: XCUIApplication) {
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.rootBrand)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: UIWait.ui), .completed,
                       "Upward owning vertical scroll should collapse only the brand")
    }

    @MainActor
    func testRenderedIntroAndReadyDataDismissWithoutAccountGate() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-simulateLaunchReady"]
        app.launch()
        assertAppears(app.tabBars.firstMatch, timeout: UIWait.ui, "Rendered intro and first feed readiness should dismiss launch")
        XCTAssertFalse(app.otherElements["launch.loading"].exists)
        XCTAssertTrue(app.homeTab.isSelected)
    }

    @MainActor
    func testBackgroundDuringLaunchResumesRetryAndReleasesShellInteraction() throws {
        let app = XCUIApplication()
        // Keep launch pending independently of feed availability, with a local ready retry.
        app.launchArguments = ["-simulateLaunchFailure", "-simulateLaunchRetryReady"]
        app.launch()
        let loading = app.descendants(matching: .any).matching(identifier: "launch.loading").firstMatch
        assertAppears(loading, timeout: UIWait.ui, "The app must still be in its launch presentation before backgrounding")

        backgroundAndRestore(app)

        let retry = app.buttons["launch.retry"]
        assertAppears(retry, timeout: UIWait.ui, "The resumed intro must expose its pending failure recovery")
        XCTAssertTrue(retry.isHittable, "The resumed launch presentation must accept recovery taps")
        retry.tap()
        assertLaunchDismissed(in: app)
        assertAccountAndSearchRespond(in: app)
    }

    @MainActor
    func testReadyShellSurvivesRepeatedForegroundRestoration() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-simulateLaunchReady"]
        app.launch()
        assertLaunchDismissed(in: app)
        app.accountTab.tap()
        assertSelected(app.accountTab, "Account must be selected before leaving the app")

        for _ in 0..<2 {
            backgroundAndRestore(app)
            assertLaunchDismissed(in: app)
            assertSelected(app.accountTab, "Restoring the existing scene must preserve the selected Account tab")
        }
        assertAccountAndSearchRespond(in: app)
    }

    @MainActor
    func testFailedFirstLoadOffersContinueBrowsing() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-simulateLaunchFailure"]
        app.launch()
        assertAppears(app.buttons["launch.continue"], timeout: UIWait.ui, "Users may continue after the first load fails")
        assertAppears(app.buttons["launch.retry"], timeout: UIWait.ui, "Failed data still allows retry")
        app.buttons["launch.continue"].tap()
        assertAppears(app.tabBars.firstMatch, timeout: UIWait.ui, "Continue cannot be trapped by the intro")
    }

    @MainActor
    func testRetrySettlesDataWithoutReplayingFinishedIntro() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-simulateLaunchFailure", "-simulateLaunchRetryReady"]
        app.launch()
        assertAppears(app.buttons["launch.retry"], timeout: UIWait.ui, "A failed load offers a retry after the intro")
        app.buttons["launch.retry"].tap()
        assertAppears(app.tabBars.firstMatch, timeout: UIWait.ui, "Retry readiness dismisses the already-finished intro")
        XCTAssertFalse(app.buttons["launch.retry"].exists)
    }

    @MainActor
    func testSlowDataOffersContinueAfterIntro() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-simulateSlowLaunch"]
        app.launch()
        assertAppears(app.buttons["launch.continue"], timeout: UIWait.ui, "Slow readiness must not wait forever")
        app.buttons["launch.continue"].tap()
        assertAppears(app.tabBars.firstMatch, timeout: UIWait.ui, "Slow first request cannot trap navigation")
    }

    @MainActor
    func testShellLaunchPerformance() throws {
        measure(metrics: [XCTApplicationLaunchMetric()]) { XCUIApplication().launch() }
    }

    @MainActor
    private func backgroundAndRestore(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        let backgrounded = app.wait(for: .runningBackground, timeout: UIWait.ui) || app.state == .runningBackgroundSuspended
        XCTAssertTrue(backgrounded, "The app must enter the background before testing restoration")
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: UIWait.ui),
                      "The existing app process must return to the foreground")
    }

    @MainActor
    private func assertLaunchDismissed(in app: XCUIApplication) {
        let loading = app.descendants(matching: .any).matching(identifier: "launch.loading").firstMatch
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: loading)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: UIWait.ui), .completed,
                       "Launch must remove its presentation after both readiness and visible exit complete")
        assertAppears(app.tabBars.firstMatch, timeout: UIWait.ui, "The root tab bar must be accessible after launch exits")
    }

    @MainActor
    private func assertSelected(_ tab: XCUIElement, _ message: String) {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: UIWait.ui), .completed, message)
    }

    @MainActor
    private func assertAccountAndSearchRespond(in app: XCUIApplication) {
        app.homeTab.tap()
        assertSelected(app.homeTab, "Home must respond before checking destination changes")

        XCTAssertTrue(app.accountTab.isHittable, "A residual launch cover must not intercept Account")
        app.accountTab.tap()
        assertSelected(app.accountTab, "Tapping Account must change the selected destination")
        assertAppears(app.scrollViews["root.scroll.account"], timeout: UIWait.ui, "Account must render its local dashboard")
        assertAppears(app.buttons["account.settings"], timeout: UIWait.ui, "Account must expose its local settings action")

        XCTAssertTrue(app.searchTab.isHittable, "A residual launch cover must not intercept Search")
        app.searchTab.tap()
        assertSelected(app.searchTab, "Tapping Search must change the selected destination")
        let search = app.searchFields.firstMatch
        assertAppears(search, timeout: UIWait.ui, "Search must render its native input independently of remote results")
        XCTAssertTrue(search.isHittable, "The native Search field must receive taps after foreground restoration")
        search.tap()
        search.typeText("BTC")
        XCTAssertEqual(search.value as? String, "BTC", "Search must accept input after foreground restoration")
    }

    @MainActor
    private func assertCenteredBrand(in app: XCUIApplication) {
        let brand = app.descendants(matching: .any).matching(identifier: "shell.brand").firstMatch
        assertAppears(brand, timeout: UIWait.ui, "Expected the centered NextOutcome brand")
        XCTAssertEqual(brand.frame.midX, app.frame.midX, accuracy: 12, "Brand should be centered, not leading-aligned")
    }
    @MainActor
    private func assertHeaderAccount(in app: XCUIApplication) {
        assertAppears(app.headerAccountButton, timeout: UIWait.ui,
                      "The header account entry should stay available beside the brand")
    }
}
