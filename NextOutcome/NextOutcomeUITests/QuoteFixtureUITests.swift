import XCTest

/// Runs through the app's -quotePreviewFixture WindowGroup branch. No public feed,
/// fake live updates or simulator-only root injection is needed to author these tests.
@MainActor
final class QuoteFixtureUITests: XCTestCase {
    private func launchFixture() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-quotePreviewFixture", "-skipLaunchScreen", "-simulateGeoblock", "allowed",
                               "-app.language", "english", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["quote.fixture.next"].waitForExistence(timeout: 10))
        return app
    }
    private func binaryQuote(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "preview.buy.fixture-market").firstMatch
    }
    private func assertQuote(_ quote: XCUIElement, contains text: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", text), object: quote)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed)
        XCTAssertGreaterThan(quote.frame.width, 0)
        XCTAssertGreaterThan(quote.frame.height, 0)
    }

    func testFirstDrawAndDeterministicCarryBorrowEndpointsAreReadable() {
        let app = launchFixture()
        let quote = binaryQuote(app)
        XCTAssertTrue(quote.waitForExistence(timeout: 3))
        assertQuote(quote, contains: "11.11× total payout, 9% probability")
        for expected in ["10.00× total payout, 10% probability", "99% probability", "100% probability", "0% probability", "3.03× total payout, 33% probability"] {
            app.buttons["quote.fixture.next"].tap()
            assertQuote(quote, contains: expected)
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Deterministic quote carry borrow endpoints"; attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPreviewPercentOpensTradeSheetWithoutPushingMarketDetail() {
        let app = launchFixture()
        let quote = binaryQuote(app)
        XCTAssertTrue(quote.waitForExistence(timeout: 3))
        let titleBefore = app.navigationBars.firstMatch.identifier
        quote.tap()
        XCTAssertTrue(app.buttons["+$5"].waitForExistence(timeout: 5), "percentage must open the real paper trade sheet directly")
        XCTAssertEqual(titleBefore, "Quote fixtures")
        XCTAssertFalse(app.buttons["Rules"].exists, "preview buy must not navigate to market detail first")
    }

    func testTopDragReturnsBeforeASecondDragDismissesTheNativeTradeSheet() {
        let app = launchFixture()
        binaryQuote(app).tap()
        let amount = app.descendants(matching: .any).matching(identifier: "trade.amount").firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        let navigation = app.descendants(matching: .any).matching(identifier: "trade.navigation").firstMatch
        XCTAssertTrue(navigation.waitForExistence(timeout: 3))
        let originalAmountY = amount.frame.minY
        let origin = navigation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let partial = origin.withOffset(CGVector(dx: 0, dy: 60))
        origin.press(forDuration: 0.05, thenDragTo: partial, withVelocity: .slow, thenHoldForDuration: 0.3)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            amount.exists && abs(amount.frame.minY - originalAmountY) < 3
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 3), .completed)
        XCTAssertTrue(app.buttons["+$5"].isHittable)
        let secondOrigin = navigation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        secondOrigin.press(forDuration: 0.05, thenDragTo: destination)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: amount)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 3), .completed)
        XCTAssertTrue(app.buttons["quote.fixture.next"].isHittable)
    }

    func testFastTopSwipeDismissesAndAllowsTheNextPurchase() {
        let app = launchFixture()
        for _ in 0..<2 {
            binaryQuote(app).tap()
            let amount = app.descendants(matching: .any).matching(identifier: "trade.amount").firstMatch
            XCTAssertTrue(amount.waitForExistence(timeout: 5))
            let navigation = app.descendants(matching: .any).matching(identifier: "trade.navigation").firstMatch
            XCTAssertTrue(navigation.waitForExistence(timeout: 3))
            let origin = navigation.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let release = origin.withOffset(CGVector(dx: 0, dy: 220))
            origin.press(forDuration: 0, thenDragTo: release, withVelocity: .fast, thenHoldForDuration: 0)
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: amount)
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 3), .completed)
            XCTAssertTrue(binaryQuote(app).isHittable)
        }
    }

    func testWholeProbabilityTinyAndNearOneValuesMatchAccessibleText() {
        let app = launchFixture()
        for _ in 0..<7 { app.buttons["quote.fixture.next"].tap() }
        assertQuote(binaryQuote(app), contains: "1% probability")
        for expected in ["1% probability", "99% probability", "12% probability", "99% probability"] {
            app.buttons["quote.fixture.next"].tap()
            assertQuote(binaryQuote(app), contains: expected)
        }
    }

    func testBreakingCandidatePairUsesRawPriceVisibleTitleAndOneButtonPerSide() {
        let app = launchFixture()
        for _ in 0..<8 { app.buttons["quote.fixture.next"].tap() }
        let yes = app.buttons["preview.buy.candidate.yes.fixture-market"]
        let no = app.buttons["preview.buy.candidate.no.fixture-market"]
        for _ in 0..<8 {
            if yes.exists && yes.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(yes.exists); XCTAssertTrue(no.exists)
        XCTAssertEqual(yes.label, "Buy Yes"); XCTAssertEqual(no.label, "Buy No")
        assertQuote(yes, contains: "1% probability")
        assertQuote(no, contains: "99% probability")
        XCTAssertEqual(yes.descendants(matching: .button).count, 0)
        XCTAssertEqual(no.descendants(matching: .button).count, 0)
        yes.tap()
        XCTAssertTrue(app.buttons["+$5"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Rules"].exists)
        let payout = app.descendants(matching: .any).matching(identifier: "trade.payout").firstMatch
        XCTAssertTrue(payout.waitForExistence(timeout: 3))
        assertQuote(payout, contains: "—")
    }

    func testTradeInputPreservesTypedFractionAndFitsAtLargeTextWithoutFakePayout() {
        let app = launchFixture()
        app.switches["quote.fixture.largeText"].tap()
        binaryQuote(app).tap()
        XCTAssertTrue(app.buttons["1"].waitForExistence(timeout: 5))
        for _ in 0..<4 { if app.buttons["1"].isHittable { break }; app.swipeUp() }
        let amount = app.descendants(matching: .any).matching(identifier: "trade.amount").firstMatch
        app.buttons["1"].tap(); app.buttons["."].tap(); app.buttons["5"].tap()
        assertQuote(amount, contains: "$1.5")
        app.buttons["0"].tap()
        assertQuote(amount, contains: "$1.50")
        app.buttons["Delete"].tap()
        assertQuote(amount, contains: "$1.5")
        let payout = app.descendants(matching: .any).matching(identifier: "trade.payout").firstMatch
        assertQuote(payout, contains: "—")
        XCTAssertLessThanOrEqual(amount.frame.width, app.frame.width)
        let slider = app.descendants(matching: .any).matching(identifier: "trade.slideToConfirm").firstMatch
        for _ in 0..<4 { if slider.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(slider.label.contains("$1.5"))
        XCTAssertFalse(slider.isEnabled, "fixture has no account or executable quote")
    }

    func testStableNullablePayoutRetargetsAcrossUnavailableAndReduceMotion() {
        let app = launchFixture()
        for _ in 0..<5 { app.buttons["quote.fixture.next"].tap() }
        let payout = app.descendants(matching: .any).matching(identifier: "quote.fixture.payout").firstMatch
        assertQuote(payout, contains: "—")
        app.buttons["quote.fixture.next"].tap()
        assertQuote(payout, contains: "$2,063")
        app.switches["quote.fixture.reduceMotion"].tap()
        app.buttons["quote.fixture.reset"].tap()
        assertQuote(payout, contains: "$54.12")
    }

    func testReduceMotionCanBeEnabledDuringFrequentQuoteRetargeting() {
        let app = launchFixture()
        for _ in 0..<3 { app.buttons["quote.fixture.next"].tap() }
        let reduce = app.switches["quote.fixture.reduceMotion"]
        XCTAssertTrue(reduce.waitForExistence(timeout: 3))
        reduce.tap()
        app.buttons["quote.fixture.next"].tap()
        assertQuote(binaryQuote(app), contains: "0% probability")
        app.buttons["quote.fixture.reset"].tap()
        assertQuote(binaryQuote(app), contains: "9% probability")
    }
}
