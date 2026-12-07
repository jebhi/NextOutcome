//
//  HomeFeedUITests.swift
//  NextOutcome
//
//  Created by Sok Pich on 19/07/2026.
//
//  TC-020…TC-023: the Trending event feed — load, scroll, pull-to-refresh,
//  and the card → EventDetailView → back round trip including the
//  DetailToolbar accessibility buttons.
//

import XCTest

final class HomeFeedUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// TC-020: the Trending feed loads real event cards.
    @MainActor
    func testTrendingFeedLoads() throws {
        let app = XCUIApplication.launched()

        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad,
                      "Trending should load at least one event card")
        XCTAssertFalse(app.staticTexts["No results"].exists,
                       "Trending must not show the empty state on a healthy network")
        attachScreenshot(of: app, named: "Trending feed loaded")
    }

    @MainActor
    func testHomeTopModulesKeepTheirVerticalOrderAndSpacing() throws {
        let app = XCUIApplication.launched()
        let carousel = app.descendants(matching: .any)
            .matching(identifier: "home.hotMarketsCarousel").firstMatch
        let filterRow = app.descendants(matching: .any)
            .matching(identifier: "home.filterRow").firstMatch
        let eventCards = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.event."))

        assertAppears(carousel, timeout: UIWait.firstLoad, "Home should show its featured market carousel")
        assertAppears(filterRow, timeout: UIWait.ui, "Home filters should follow the featured carousel")
        let firstFeedEvent = eventCards.allElementsBoundByIndex.first {
            $0.frame.minY >= filterRow.frame.maxY
        }
        XCTAssertNotNil(firstFeedEvent, "The event feed should follow Home filters")
        guard let firstFeedEvent else { return }
        assertAppears(firstFeedEvent, timeout: UIWait.firstLoad, "The event feed should follow Home filters")

        XCTAssertGreaterThanOrEqual(filterRow.frame.minY - carousel.frame.maxY, 12,
                                    "Keep the standard gap after featured markets")
        XCTAssertGreaterThanOrEqual(firstFeedEvent.frame.minY - filterRow.frame.maxY, 8,
                                    "Keep the compact gap before the event feed")
    }

    /// TC-021: the feed scrolls and keeps presenting cards page after page.
    @MainActor
    func testFeedScrolls() throws {
        let app = XCUIApplication.launched()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Feed should load")

        for page in 1...4 {
            app.swipeUp()
            assertAppears(app.anyVolumeLabel, timeout: UIWait.ui,
                          "Cards should still be present after scroll page \(page)")
        }
        attachScreenshot(of: app, named: "Trending — scrolled 4 pages")

        // And back to the top.
        for _ in 1...4 { app.swipeDown() }
        assertAppears(app.homeCategoryRail, timeout: UIWait.ui,
                      "The category rail should remain available after scrolling")
    }

    /// TC-022: pull-to-refresh completes and the feed remains populated.
    @MainActor
    func testPullToRefresh() throws {
        let app = XCUIApplication.launched()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Feed should load")

        let owner = app.scrollViews["root.scroll.home.all"]
        assertAppears(owner, timeout: UIWait.ui, "Refresh targets the vertical Home feed")
        for _ in 0..<2 {
            app.pullToRefresh(in: owner)
            let indicator = app.descendants(matching: .any).matching(identifier: "root.refreshIndicator").firstMatch
            assertAppears(indicator, timeout: UIWait.ui, "The actual refresh should begin")
            let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: indicator)
            XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: UIWait.load), .completed)
            app.accountTab.tap()
            XCTAssertTrue(app.accountTab.isSelected, "Root navigation should respond after refresh")
            app.homeTab.tap()
            assertAppears(app.homeCategoryRail, timeout: UIWait.ui, "Home navigation survives refresh")
        }
        assertAppears(app.anyVolumeLabel, timeout: UIWait.load, "Feed should remain populated")
        XCTAssertFalse(app.staticTexts["No results"].exists,
                       "Refresh must not leave the feed empty")
        attachScreenshot(of: app, named: "Trending — after pull-to-refresh")
    }

    @MainActor
    func testDirectFinanceRouteLoadsAndPullToRefreshCompletes() throws {
        let app = XCUIApplication.launched(preselecting: "finance", tagID: "120")
        let feed = app.scrollViews["root.scroll.home.finance"]
        assertAppears(feed, timeout: UIWait.load, "Finance should display its own scroll view")
        let markets = feed.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ OR identifier BEGINSWITH %@",
                        "home.hotMarketsCarousel", "home.event.")
        ).firstMatch
        assertAppears(markets, timeout: UIWait.firstLoad, "Finance should load markets on first entry")

        app.pullToRefresh(in: feed)
        let indicator = app.descendants(matching: .any).matching(identifier: "root.refreshIndicator").firstMatch
        assertAppears(indicator, timeout: UIWait.ui, "Pulling the Finance feed should start a refresh")
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: indicator)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: UIWait.load), .completed)
        assertAppears(markets, timeout: UIWait.ui, "Finance markets should remain available after refresh")
    }

    @MainActor
    func testHomeRemainsResponsiveAfterRepeatedVerticalDirectionChanges() throws {
        let app = XCUIApplication.launched()
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Home feed should load")
        let owner = app.scrollViews["root.scroll.home.all"]
        assertAppears(owner, timeout: UIWait.ui, "Target the vertical feed")
        // The build 58 report trapped 42.6 s after launch. Keep laying out real
        // cards beyond that point and reattach the cached page during the run.
        let deadline = ContinuousClock.now + .seconds(45)
        repeat {
            owner.swipeUp()
            owner.swipeDown()
            assertAppears(app.homeCategoryRail, timeout: UIWait.ui, "Categories remain reachable")
            app.accountTab.tap()
            XCTAssertTrue(app.accountTab.isSelected, "Account responds after scrolling")
            app.homeTab.tap()
            XCTAssertTrue(app.homeTab.isSelected)
            assertAppears(owner, timeout: UIWait.ui, "The retained Home feed becomes visible again")
        } while ContinuousClock.now < deadline
        assertAppears(app.anyVolumeLabel, timeout: UIWait.ui, "Return to the retained feed")
    }

    /// TC-023: tapping a card pushes EventDetailView (sticky header, market
    /// sections, DetailToolbar), and Back returns to the feed.
    @MainActor
    func testOpenEventDetailAndBack() throws {
        let app = XCUIApplication.launched()
        let firstCard = app.anyVolumeLabel
        assertAppears(firstCard, timeout: UIWait.firstLoad, "Feed should load")

        firstCard.tap()

        // A push happened…
        assertAppears(app.backButton, timeout: UIWait.load,
                      "Tapping a card should push a detail screen")
        // …and the DetailToolbar's accessibility-labelled actions are there.
        for action in ["Bookmark", "Share link"] {
            XCTAssertTrue(app.buttons[action].waitForExistence(timeout: UIWait.ui),
                          "Expected the '\(action)' toolbar action on the detail screen")
        }
        attachScreenshot(of: app, named: "EventDetail — pushed from Trending")

        app.goBack()
        assertAppears(app.homeCategoryRail, timeout: UIWait.ui,
                      "Back should land on the Home feed with the category rail available")
    }
}
