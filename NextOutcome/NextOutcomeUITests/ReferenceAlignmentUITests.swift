import XCTest

@MainActor
final class ReferenceAlignmentUITests: XCTestCase {
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-app.language", "english", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.launch()
        return app
    }
    private func waitUntilGone(_ element: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: UIWait.ui), .completed)
    }

    func testSlowLaunchProvidesAnExitAndDoesNotReplayAfterTabSwitches() {
        let app = launch(["-simulateSlowLaunch"])
        let loading = app.otherElements["launch.loading"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: UIWait.ui))
        XCTAssertTrue(app.staticTexts["Polymarket"].exists)
        let exit = app.buttons["launch.continue"]
        XCTAssertTrue(exit.waitForExistence(timeout: 8))
        exit.tap()
        waitUntilGone(loading)
        app.perpsTab.tap()
        app.homeTab.tap()
        XCTAssertFalse(loading.exists)
    }

    func testFailedLaunchHasRetryAndContinueActions() {
        let app = launch(["-simulateLaunchFailure"])
        XCTAssertTrue(app.buttons["launch.retry"].waitForExistence(timeout: UIWait.ui))
        XCTAssertTrue(app.buttons["launch.continue"].exists)
        app.buttons["launch.continue"].tap()
        waitUntilGone(app.otherElements["launch.loading"].firstMatch)
        XCTAssertTrue(app.tabBars.firstMatch.exists)
    }

    func testPerpetualSearchCanBeOpenedAndCleared() {
        let app = launch(["-skipLaunchScreen"])
        app.perpsTab.tap()
        let searchButton = app.buttons["Search contracts"].firstMatch
        XCTAssertTrue(searchButton.waitForExistence(timeout: UIWait.ui))
        searchButton.tap()
        let search = app.textFields["perps.search"]
        XCTAssertTrue(search.waitForExistence(timeout: UIWait.ui))
        search.tap()
        search.typeText("BTC")
        XCTAssertTrue(app.buttons["perps.search.clear"].waitForExistence(timeout: UIWait.ui))
        app.buttons["perps.search.clear"].tap()
        let cleared = search.value as? String
        XCTAssertTrue(cleared == "" || cleared == "Search contracts")
    }

    func testHotCardsReachBothCenteredEdgesAndFlickOnlyOnePage() throws {
        let app = launch(["-skipLaunchScreen", "-disableHotCarouselAutoplay"])
        let rail = app.otherElements["home.hotMarketsCarousel"].firstMatch
        guard rail.waitForExistence(timeout: UIWait.firstLoad) else {
            throw XCTSkip("The public feed did not provide a hot-market rail")
        }
        let cards = rail.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.hotBet."))
        let digits = (rail.value as? String ?? "").split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let count = digits.last, count > 1 else { throw XCTSkip("At least two active hot markets are required") }
        func assertCentered() {
            let center = rail.frame.midX
            let visible = cards.allElementsBoundByIndex.filter { $0.isHittable }
            XCTAssertTrue(visible.contains { abs($0.frame.midX - center) <= 8 }, "One card should be centered in the rail")
        }
        assertCentered()
        rail.swipeLeft(velocity: .fast)
        let secondPage = NSPredicate(format: "value BEGINSWITH %@", "Market 2 ")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: secondPage, object: rail)], timeout: UIWait.ui), .completed)
        assertCentered()
        if count > 2 {
            for _ in 2..<count { rail.swipeLeft(velocity: .slow) }
        }
        assertCentered()
        for _ in 1..<count { rail.swipeRight(velocity: .slow) }
        assertCentered()
    }
}
