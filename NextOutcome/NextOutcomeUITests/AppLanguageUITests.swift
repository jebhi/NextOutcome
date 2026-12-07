import XCTest

final class AppLanguageUITests: XCTestCase {
    @MainActor
    func testLanguageChangesSettingsAndTabsWithoutRestarting() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.accountTab.tap()
        app.buttons["account.settings"].tap()

        app.buttons["settings.language"].tap()
        app.buttons["English"].tap()
        assertAppears(app.staticTexts["App Language"], timeout: UIWait.ui, "English should update the visible settings screen")
        XCTAssertEqual(app.homeTab.label, "Home")

        app.buttons["settings.language"].tap()
        app.buttons["简体中文"].tap()
        assertAppears(app.staticTexts["应用语言"], timeout: UIWait.ui, "Chinese should update the visible settings screen")
        XCTAssertEqual(app.homeTab.label, "首页")
        XCTAssertEqual(app.searchTab.label, "搜索")

        app.buttons["settings.language"].tap()
        app.buttons["English"].tap()
        assertAppears(app.staticTexts["App Language"], timeout: UIWait.ui, "English should update the visible settings screen")
        XCTAssertEqual(app.homeTab.label, "Home")
        XCTAssertEqual(app.searchTab.label, "Search")

        app.terminate()
        app.launch()
        app.accountTab.tap()
        app.buttons["account.settings"].tap()
        assertAppears(app.staticTexts["App Language"], timeout: UIWait.ui, "English should update the visible settings screen")
    }
}
