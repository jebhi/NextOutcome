import XCTest

/// Main categories remain a persistent rail over a settled horizontal pager.
final class CategoryRailUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(overflowingRail: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-skipLaunchScreen"]
        if overflowingRail {
            app.launchArguments += ["-preselectCategory", "geopolitics", "100265"]
        }
        app.launch()
        return app
    }

    @MainActor
    func testCategoriesSwapInPlaceAndKeepRailButtons() throws {
        let app = launch()
        assertAppears(app.homeCategoryRail, timeout: UIWait.ui, "The persistent category rail should exist")
        assertAppears(app.homeCategoryPager, timeout: UIWait.ui, "Home owns a horizontal pager")
        XCTAssertFalse(app.buttons["home.categoryMenu"].exists, "There is no category popup menu")
        for category in [("Politics", "politics"), ("Sports", "sports"), ("Home", "all")] {
            app.selectHomeCategory(category.0)
            let selected = app.homeCategoryButton(category.1)
            XCTAssertTrue(selected.isSelected, "The committed category should be selected")
            XCTAssertFalse(app.backButton.exists, "Category selection must not push a screen")
            XCTAssertTrue(app.homeCategoryRail.exists, "Selecting a category does not collapse its rail")
            attachScreenshot(of: app, named: "Category rail — \(category.0)")
        }
    }

    @MainActor
    func testSettledSwipeCommitsSelectionWithoutNavigationPush() throws {
        let app = launch()
        assertAppears(app.homeCategoryPager, timeout: UIWait.ui, "Pager should exist")
        let start = app.homeCategoryPager.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6))
        let end = app.homeCategoryPager.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6))
        start.press(forDuration: 0.1, thenDragTo: end)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !app.homeCategoryButton("all").isSelected
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: UIWait.ui), .completed,
                       "A settled horizontal swipe must commit its page to the rail")
        XCTAssertFalse(app.backButton.exists)
        app.selectHomeCategory("Home")
        XCTAssertTrue(app.homeCategoryButton("all").isSelected)
    }

    @MainActor
    func testSelectedIconStaysVisibleThroughSwitchAndRootRoundTrip() throws {
        let app = launch()
        assertAppears(app.homeCategoryRail, timeout: UIWait.ui, "Rail should exist")
        XCTAssertTrue(app.homeCategoryButton("all").isSelected)
        XCTAssertEqual(app.homeCategoryRail.value as? String, "text all selected")

        app.selectHomeCategory("Politics")
        XCTAssertTrue(app.homeCategoryButton("politics").isSelected)
        XCTAssertFalse(app.homeCategoryButton("all").isSelected)
        XCTAssertEqual(app.homeCategoryRail.value as? String, "icon politics visible")

        let iconDisappears = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", "icon politics visible"),
            object: app.homeCategoryRail
        )
        iconDisappears.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [iconDisappears], timeout: 1.2), .completed,
                       "The selected icon must persist beyond the previous temporary reveal interval")

        app.accountTab.tap()
        app.homeTab.tap()
        assertAppears(app.homeCategoryRail, timeout: UIWait.ui, "Cached rail should return")
        XCTAssertTrue(app.homeCategoryButton("politics").isSelected)
        XCTAssertEqual(app.homeCategoryRail.value as? String, "icon politics visible",
                       "Returning Home preserves the selected category and its visible icon")
    }

    @MainActor
    func testHorizontalRailScrollDoesNotCollapseBrand() throws {
        let app = launch(overflowingRail: true)
        assertAppears(app.rootBrand, timeout: UIWait.ui, "Root starts with its brand visible")
        tryDragRailAndSelectVisibleCategory(in: app)
        assertAppears(app.rootBrand, timeout: UIWait.ui, "Horizontal rail movement is not a vertical header signal")
    }

    @MainActor
    func testRailRespondsAtItsVisiblePositionAfterHeaderCollapses() throws {
        let app = launch(overflowingRail: true)
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "A loaded feed can collapse the header")
        let rail = app.homeCategoryRail
        let expandedY = rail.frame.midY
        app.scrollViews["root.scroll.home.geopolitics"].swipeUp()
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            rail.frame.midY < expandedY - 20
        }, object: rail)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: UIWait.ui), .completed)
        tryDragRailAndSelectVisibleCategory(in: app)
    }

    @MainActor
    func testCancelledSlowPageDragKeepsTheCurrentCategorySelected() throws {
        let app = launch()
        let pager = app.homeCategoryPager
        assertAppears(pager, timeout: UIWait.ui, "Pager should exist")
        let start = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.6))
        let end = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.6))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !app.homeCategoryButton("all").isSelected
        }, object: app)
        changed.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 1), .completed,
                       "Releasing a short slow page drag returns to the committed category")
        XCTAssertEqual(app.homeCategoryRail.value as? String, "text all selected")
    }

    @MainActor
    private func tryDragRailAndSelectVisibleCategory(in app: XCUIApplication) {
        let rail = app.homeCategoryRail
        let anchor = app.homeCategoryButton("sports")
        let home = app.homeCategoryButton("all")
        for _ in 0..<12 {
            if home.isHittable && home.frame.minX >= rail.frame.minX + 15 { break }
            rail.swipeRight()
        }
        XCTAssertTrue(anchor.waitForHittable(timeout: UIWait.ui))
        let initialSelection = rail.value as? String
        let originalX = anchor.frame.midX
        let start = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: -70, dy: 0))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertLessThan(anchor.frame.midX, originalX - 25, "Dragging from a label moves the strip")
        XCTAssertEqual(rail.value as? String, initialSelection, "Browsing the strip keeps the current page selected")
        let snappedBack = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            anchor.frame.midX >= originalX - 15
        }, object: rail)
        snappedBack.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [snappedBack], timeout: 0.8), .completed)
        XCTAssertTrue(anchor.isHittable)
        let reversedX = anchor.frame.midX
        let reverseStart = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        reverseStart.press(forDuration: 0.1, thenDragTo: reverseStart.withOffset(CGVector(dx: 50, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertGreaterThan(anchor.frame.midX, reversedX + 25, "Reversing the drag moves the strip back")
        XCTAssertEqual(rail.value as? String, initialSelection)
        anchor.tap()
        XCTAssertTrue(anchor.isSelected, "A tap on the manually scrolled strip still switches pages")
    }
}
