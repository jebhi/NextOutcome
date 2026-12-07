import XCTest

/// The Account tab opens the Portfolio page. Its header row pushes settings, which also
/// hold the leaderboard, globe and simulation reset.
final class AccountUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSettingsStayOpenAcrossTabSwitch() throws {
        let app = XCUIApplication.launched()
        app.accountTab.tap()
        app.buttons["account.settings"].tap()
        let appearance = app.buttons["settings.appearance"]
        assertAppears(appearance, timeout: UIWait.ui, "Settings should offer the appearance picker")
        assertAppears(app.buttons["settings.language"], timeout: UIWait.ui,
                      "Language preferences should remain available")

        app.homeTab.tap()
        app.accountTab.tap()
        assertAppears(appearance, timeout: UIWait.ui, "Account should retain its settings page")
        app.goBack()
        assertAppears(app.buttons["account.settings"], timeout: UIWait.ui,
                      "Back should return to Portfolio")
    }

    @MainActor
    func testAccountLeaderboardOpens() throws {
        let app = XCUIApplication.launched()
        app.accountTab.tap()
        app.buttons["account.settings"].tap()
        app.buttons["account.leaderboard"].tap()
        assertAppears(app.backButton, timeout: UIWait.ui, "Settings should push the leaderboard")
        let opened = app.buttons["Profit"].waitForExistence(timeout: UIWait.firstLoad)
            || app.buttons["Volume"].exists
        XCTAssertTrue(opened, "Leaderboard should show its ranking controls")
        attachScreenshot(of: app, named: "Account — leaderboard")
    }

    @MainActor
    func testAccountGlobeOpensAndCloses() throws {
        let app = XCUIApplication.launched()
        app.accountTab.tap()
        app.buttons["account.settings"].tap()
        app.buttons["account.globe"].tap()
        let close = app.buttons["Close globe"]
        assertAppears(close, timeout: UIWait.ui, "Settings should open the globe")
        attachScreenshot(of: app, named: "Account — globe")
        close.tap()
        assertAppears(app.buttons["account.globe"], timeout: UIWait.ui,
                      "Closing the globe should return to Settings")
        XCTAssertTrue(app.accountTab.isSelected)
    }

    @MainActor
    func testResetAsksForConfirmation() throws {
        let app = XCUIApplication.launched()
        app.accountTab.tap()
        app.buttons["account.settings"].tap()
        let reset = app.buttons["account.reset"]
        assertAppears(reset, timeout: UIWait.ui, "Settings should keep the simulation reset")
        XCTAssertTrue(app.scrollTo(reset), "Reset should be reachable above the tab bar")
        reset.tap()
        assertAppears(app.buttons["Reset to $10,000"], timeout: UIWait.ui,
                      "Reset should ask before deleting simulated positions")
        attachScreenshot(of: app, named: "Account — reset confirmation")
    }

    @MainActor
    func testPortfolioHeaderOpensOwnerProfile() throws {
        let app = XCUIApplication.launched()
        app.accountTab.tap()
        let profile = app.buttons["account.profile"]
        assertAppears(profile, timeout: UIWait.ui, "The Portfolio header should show the owner avatar")
        profile.tap()
        assertAppears(app.backButton, timeout: UIWait.ui, "The avatar should push the owner profile")
        app.goBack()
        assertAppears(app.buttons["account.settings"], timeout: UIWait.ui, "Back should return to Portfolio")
    }
}
