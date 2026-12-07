//
//  EsportsUITests.swift
//  NextOutcome
//
//  Created by Sok Pich on 19/07/2026.
//
//  TC-090…TC-096: the Esports hub and match detail screen — deep-linked
//  via `-preselectCategory esports 64`. Covers the server-driven game-tile
//  row, the inline "Esports | Leaderboard" mode toggle, the
//  `-forceTwitchChannel` stream-hero override, and the match detail
//  screen's scoreboard, market sections and Livestream tab.
//

import XCTest

final class EsportsUITests: XCTestCase {

    /// Polymarket's `esports` tag id.
    ///
    /// Not `100639` — that is the broader `games` tag (10k+ events against esports' ~750),
    /// which these tests used until 2026-08-09. They passed because Games is a superset, so
    /// the mistake was invisible.
    private let esportsTagID = "64"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// TC-090: the hub loads with game tiles and match cards.
    @MainActor
    func testEsportsHubLoadsWithGameTiles() throws {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)

        // Mode toggle chrome.
        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad,
                      "Expected the Esports mode button")
        XCTAssertTrue(app.leaderboardModeButton.exists,
                      "Expected the Leaderboard mode button")

        // Either real match cards or the honest empty state — never a blank
        // screen or an error banner.
        let hasContent = app.anyVolumeLabel.waitForExistence(timeout: UIWait.firstLoad)
            || app.staticTexts["No matches right now. Check back soon."].exists
        XCTAssertTrue(hasContent,
                      "Esports should show match cards or its explicit empty state")
        XCTAssertFalse(
            app.staticTexts["Couldn't load Esports. Pull to refresh."].exists,
            "The hub must not be in its error state on a healthy network")
        attachScreenshot(of: app, named: "Esports hub — loaded")

        app.swipeUp()
        attachScreenshot(of: app, named: "Esports hub — scrolled")
    }

    /// The Sports rail opens Esports as a pushed hub, with a working return path.
    @MainActor
    func testSportsRailOpensEsportsHubAndReturnsToSports() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-skipLaunchScreen"]
        app.launch()
        app.selectHomeCategory("Sports")

        let esportsEntry = app.buttons["sports.category.esports"]
        assertAppears(esportsEntry, timeout: UIWait.firstLoad, "Sports should expose an Esports entry")
        esportsEntry.tap()

        assertAppears(app.esportsModeButton, timeout: UIWait.load, "Esports should open as a detail hub")
        XCTAssertTrue(app.leaderboardModeButton.exists)
        assertAppears(app.backButton, timeout: UIWait.ui, "The pushed hub should provide a return path")
        XCTAssertFalse(app.homeCategoryButton("esports").exists,
                        "Esports remains outside the fixed Home category rail")

        app.goBack()
        assertAppears(app.buttons["sports.category.esports"], timeout: UIWait.ui,
                      "Returning should restore the Sports hub")
        XCTAssertFalse(app.backButton.exists)
        XCTAssertTrue(app.homeCategoryRail.exists)
    }

    /// TC-093: compact game categories come from the server catalogue and can be selected.
    @MainActor
    func testGameCategoryRailUsesTheCatalogueAndSelectsFilters() throws {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)
        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad, "Hub should load")
        let hasContent = app.anyVolumeLabel.waitForExistence(timeout: UIWait.firstLoad)
            || app.staticTexts["No matches right now. Check back soon."].waitForExistence(timeout: UIWait.firstLoad)
        XCTAssertTrue(hasContent, "The Games list should finish loading")

        let all = app.buttons["esports.game.all"]
        assertAppears(all, timeout: UIWait.load, "The category rail should include Home")
        let categories = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "esports.game."))
        XCTAssertGreaterThan(categories.count, 1, "The category rail should include a catalogue game")

        let game = categories.element(boundBy: 1)
        game.tap()
        XCTAssertTrue(game.isSelected, "Selecting a game should update the active category")
        all.tap()
        XCTAssertTrue(all.isSelected, "Home should clear the game filter")

        let games = app.buttons["esports.market.games"]
        let futures = app.buttons["esports.market.futures"]
        XCTAssertTrue(games.exists)
        XCTAssertTrue(futures.exists)
        futures.tap()
        XCTAssertTrue(futures.isSelected, "Futures should switch the list in place")
        games.tap()
        XCTAssertTrue(games.isSelected, "Games should return to match markets")
        attachScreenshot(of: app, named: "Esports — game category rail")
    }

    /// Hot previews preserve the live match data while keeping map and series scores in detail.
    @MainActor
    func testHotMatchCardsShowTeamQuotesWithoutSeriesMetadataOrScores() throws {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)
        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad, "Hub should load")

        let hotCards = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "esports.featured.card."))
        guard hotCards.firstMatch.waitForExistence(timeout: UIWait.firstLoad) else {
            throw XCTSkip("The Esports feed has no hot matches to inspect right now")
        }

        for card in hotCards.allElementsBoundByIndex {
            XCTAssertEqual(
                card.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "BO3")).count,
                0,
                "Featured previews should leave the series format for match detail")
            XCTAssertEqual(
                card.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+[–-][0-9]+$")).count,
                0,
                "Featured previews should leave map and series scores for match detail")
            let teamQuotes = card.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "preview.buy.esports.featured."))
            XCTAssertTrue(
                teamQuotes.count == 0 || teamQuotes.count == 2,
                "A featured match should show both exact moneyline outcomes or no moneyline quotes")
        }
    }

    /// TC-094: YouTube-hosted broadcasts get a player, not artwork.
    ///
    /// Mobile Legends points every match at YouTube, and the keyless liveness probe can't
    /// read YouTube (bot check on `watch?v=`, 404 on `/@handle/streams`), so those heroes
    /// showed artwork while polymarket.com played the stream. Swipes the hero carousel
    /// looking for any YouTube player.
    ///
    /// Skips when no YouTube-hosted match happens to be live — the assertion needs live
    /// data, and a red test that only means "nothing is on air" is worse than none.
    @MainActor
    func testYouTubeBroadcastsGetAPlayer() throws {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)
        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad, "Hub should load")
        assertAppears(app.anyVolumeLabel, timeout: UIWait.firstLoad, "Hub should finish loading")

        func matching(_ prefix: String) -> XCUIElementQuery {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        }

        // The hero media areas are identified `stream-<platform>-<broadcast>` (or
        // `stream-artwork`), so their presence says exactly which branch rendered. Cards
        // outside the viewport are still in the tree, which is what makes this assertable
        // without hunting through the carousel.
        XCTAssertGreaterThan(matching("stream-").count, 0,
                             "No hero media area was addressable — EsportsStreamView's "
                             + "accessibility identifier is not reaching the tree")

        // `allElementsBoundByIndex`, not `.firstMatch`: a `.any` descendants query resolves
        // `firstMatch` unreliably here — it reported no match while the full list held one.
        func heroIdentifiers() -> [String] {
            matching("stream-").allElementsBoundByIndex.map(\.identifier)
        }
        func youTubePlayerIsPresent() -> Bool {
            heroIdentifiers().contains { $0.hasPrefix("stream-youtube-") }
        }

        // The carousel is lazy, so only nearby cards are in the tree — swipe to widen it.
        var swipes = 0
        while !youTubePlayerIsPresent() && swipes < 12 {
            guard let visibleHero = matching("stream-").allElementsBoundByIndex
                .first(where: \.isHittable) else { break }
            visibleHero.swipeLeft()
            swipes += 1
        }

        try XCTSkipUnless(
            youTubePlayerIsPresent(),
            "No YouTube-hosted match is live right now — nothing to assert against. "
            + "Heroes seen: \(heroIdentifiers())")
        attachScreenshot(of: app, named: "Esports — YouTube stream hero")
    }

    /// TC-091: the inline Esports ⇄ Leaderboard toggle swaps content in place.
    @MainActor
    func testEsportsLeaderboardToggle() throws {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)

        let leaderboard = app.leaderboardModeButton
        assertAppears(leaderboard, timeout: UIWait.firstLoad, "Toggle should exist")
        leaderboard.tap()

        XCTAssertFalse(app.backButton.exists, "Mode toggle swaps in place — no push")
        attachScreenshot(of: app, named: "Esports — Leaderboard mode")

        app.esportsModeButton.tap()
        attachScreenshot(of: app, named: "Esports — back to matches mode")
    }

    /// TC-092: `-forceTwitchChannel` pins the stream hero to a known channel
    /// so the embed WebView renders. The visual "is video actually playing"
    /// check stays manual (TC-130).
    ///
    /// The hero embeds only confirmed-live broadcasts, so this asserts something about the
    /// outside world as much as about the app: when the channel is off air there is
    /// correctly no player, and failing then would just mean "nobody is streaming". The
    /// precondition check separates the two, so a real regression still fails.
    @MainActor
    func testForcedTwitchChannelHero() async throws {
        let channel = "esl_csgo"
        switch await BroadcastPrecondition.twitchStatus(channel: channel) {
        case .live:
            break
        case .offAir:
            throw XCTSkip("twitch.tv/\(channel) is off air — the hero embeds only live "
                          + "broadcasts, so there is nothing to assert")
        case .unknown:
            throw XCTSkip("Couldn't determine whether twitch.tv/\(channel) is live "
                          + "(network or page-shape change) — not treating that as off air")
        }

        let app = XCUIApplication.launched(
            preselecting: "esports", tagID: esportsTagID,
            extraArguments: ["-forceTwitchChannel", channel])

        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad,
                      "Hub should load with the forced channel")
        // The Twitch embed lives in a WKWebView inside the hero card.
        assertAppears(app.webViews.firstMatch, timeout: UIWait.load,
                      "Expected the stream hero's Twitch embed web view")
        attachScreenshot(of: app, named: "Esports — forced Twitch hero")
    }
    /// TC-095: tapping a match opens the purpose-built detail screen.
    ///
    /// The section assertion is the point of this test. Esports markets name their outcomes
    /// after the teams, and the screen this replaced classified none of them — so every
    /// market landed in one "Other" pile with no prices. Finding a real section header is
    /// what catches that regression coming back.
    @MainActor
    func testEsportsMatchDetailOpensFromTheGamesList() throws {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)

        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad, "Hub should load")
        guard app.anyVolumeLabel.waitForExistence(timeout: UIWait.firstLoad) else {
            throw XCTSkip("No esports matches are listed right now — nothing to open")
        }

        app.anyVolumeLabel.tap()
        assertAppears(app.backButton, timeout: UIWait.load, "Tapping a match should push a screen")

        assertAppears(app.scoreboard, timeout: UIWait.load,
                      "The match screen should show its map-by-map scoreboard")
        XCTAssertTrue(app.marketSegment.exists, "Expected the Market/Livestream toggle")

        // Any real section beats the "everything is Other" failure mode. Which sections a
        // given match carries depends on its game, so accept any of the esports set.
        let sectionTitles = ["Moneyline", "Map Winners", "Totals", "Map Rounds"]
        let hasRealSection = sectionTitles.contains { title in
            app.staticTexts[title].waitForExistence(timeout: UIWait.load)
                || app.scrollTo(app.staticTexts[title], maxSwipes: 3)
        }
        XCTAssertTrue(hasRealSection,
                      "Expected a classified market section, one of \(sectionTitles) — "
                      + "their absence means the markets fell back into \"Other\"")
        attachScreenshot(of: app, named: "Esports — match detail")
    }

    /// TC-096: the Livestream tab either plays the broadcast or offers to open it.
    ///
    /// Like TC-092 this asserts partly about the outside world: only a live match has a
    /// broadcast at all. What must always hold is that the tab shows *something* honest —
    /// a player, or artwork plus a way out to the real stream — never a dead frame.
    @MainActor
    func testLivestreamSegmentShowsAPlayerOrAnOpenBroadcastLink() throws {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)

        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad, "Hub should load")
        guard app.anyVolumeLabel.waitForExistence(timeout: UIWait.firstLoad) else {
            throw XCTSkip("No esports matches are listed right now — nothing to open")
        }
        app.anyVolumeLabel.tap()
        assertAppears(app.backButton, timeout: UIWait.load, "Tapping a match should push a screen")

        let livestream = app.buttons["Livestream"]
        guard livestream.waitForExistence(timeout: UIWait.load) else {
            throw XCTSkip("The Livestream segment didn't appear — no broadcast tab to check")
        }
        livestream.tap()

        // One of the three `stream-*` identifiers always renders: a Twitch or YouTube
        // player, or the artwork placeholder.
        let artwork = app.otherElements["stream-artwork"]
        let player = app.webViews.firstMatch
        let showedSomething = artwork.waitForExistence(timeout: UIWait.load) || player.exists
        XCTAssertTrue(showedSomething, "The Livestream tab should show a player or artwork")

        if player.exists {
            // A player only renders when the event listed a broadcast URL, so the way out to
            // the full-size stream must be offered — the inline player is view-only, and this
            // is the only route to watching properly.
            XCTAssertTrue(app.openBroadcastLink.exists,
                          "A playing stream should still offer a link to the full broadcast")
        } else if artwork.exists {
            // No embeddable broadcast: the screen must still offer the real one when the
            // event lists a URL (Kick, which we can't embed, is common on esports events).
            XCTAssertTrue(
                app.openBroadcastLink.exists
                    || app.staticTexts["No broadcast is listed for this match."].exists
                    || app.staticTexts["The broadcast starts when the match goes live."].exists
                    || app.staticTexts["This match has finished."].exists,
                "With no player, expect an Open broadcast link or an explicit reason there isn't one")
        }
        attachScreenshot(of: app, named: "Esports — match detail livestream")
    }

    /// Main/Chat retain the same match identity; statistics are a separate dismissible sheet.
    @MainActor
    func testMatchIdentitySurvivesChatAndStatsSheet() throws {
        let app = try openListedMatch()
        let header = app.otherElements["sports.match.header"]
        assertAppears(header, timeout: UIWait.load, "Expected shared match identity")
        let title = header.staticTexts.firstMatch.label
        app.buttons["sports.stats.open"].tap()
        assertAppears(app.otherElements["sports.stats.sheet"], timeout: UIWait.load, "Stats should be a separate sheet")
        XCTAssertTrue(app.buttons["sports.stats.done"].exists)
        app.buttons["sports.stats.done"].tap()
        assertAppears(header, timeout: UIWait.load, "Dismissing statistics must keep the same page")
        let chat = app.buttons["Chat"]
        try XCTSkipUnless(chat.exists, "This host did not inject the Chat factory")
        chat.tap()
        XCTAssertTrue(header.exists, "Chat must not discard participants/title/score/status")
        XCTAssertTrue(header.staticTexts[title].exists, "Chat should retain this match title")
        app.buttons["Market"].tap()
        assertAppears(app.scoreboard, timeout: UIWait.load, "Back to main should retain scoreboard")
        for _ in 0..<5 where !app.otherElements["sports.match.compact"].exists { app.swipeUp() }
        XCTAssertTrue(app.otherElements["sports.match.compact"].exists, "Collapsed content must retain compact match identity")
        attachScreenshot(of: app, named: "Esports — shared identity and statistics sheet")
    }

    /// Changing a line pins that exact contract's rules and its typed second trade side.
    /// Requires a currently listed match with alternate lines; never submits a trade.
    @MainActor
    func testAlternateLineKeepsSelectedRulesAndTradeSide() throws {
        let app = try openListedMatch()
        let selectors = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "market.line."))
        for _ in 0..<8 where !selectors.allElementsBoundByIndex.contains(where: \.isHittable) { app.swipeUp() }
        guard let selector = selectors.allElementsBoundByIndex.first(where: \.isHittable) else {
            throw XCTSkip("The listed match has no currently visible alternate line contracts")
        }
        let selectorID = selector.identifier
        let previousMarketID = selector.value as? String
        selector.tap()
        let options = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[+-]?[0-9]+([.][0-9]+)?"))
            .allElementsBoundByIndex.filter(\.isHittable)
        guard let next = options.first(where: { !$0.isSelected }) else {
            throw XCTSkip("Native line picker has no different numeric option on this match")
        }
        next.tap()
        let selected = app.buttons[selectorID]
        guard let marketID = selected.value as? String, !marketID.isEmpty else {
            XCTFail("Line selection must expose the concrete market identity")
            return
        }
        let rules = app.descendants(matching: .any)["market.line.rules.\(marketID)"]
        XCTAssertTrue(rules.exists, "Rules must follow the newly selected contract")
        XCTAssertNotEqual(previousMarketID, marketID, "Choosing a different line must select its actual contract")
        let noContainer = app.otherElements["market.buy.\(marketID).no"]
        if !noContainer.isHittable { _ = app.scrollTo(noContainer, maxSwipes: 3) }
        let buyNo = noContainer.buttons.firstMatch
        assertAppears(buyNo, timeout: UIWait.load, "Expected selected contract's second-side buy key")
        buyNo.tap()
        let outcomes = app.segmentedControls.firstMatch
        assertAppears(outcomes, timeout: UIWait.load, "Purchase sheet should expose both contract sides")
        XCTAssertTrue(outcomes.buttons.element(boundBy: 1).isSelected, "Typed .no must remain the second contract outcome")
        app.buttons["Close"].tap()
        attachScreenshot(of: app, named: "Esports — selected line rules and trade side")
    }

    @MainActor
    private func openListedMatch() throws -> XCUIApplication {
        let app = XCUIApplication.launched(preselecting: "esports", tagID: esportsTagID)
        assertAppears(app.esportsModeButton, timeout: UIWait.firstLoad, "Hub should load")
        guard app.anyVolumeLabel.waitForExistence(timeout: UIWait.firstLoad) else {
            throw XCTSkip("No esports matches are listed right now")
        }
        app.anyVolumeLabel.tap()
        assertAppears(app.backButton, timeout: UIWait.load, "Match should push")
        assertAppears(app.scoreboard, timeout: UIWait.load, "Only identifiable matches get the shared match detail")
        return app
    }

}

private extension XCUIApplication {
    /// The hub's inline mode buttons, addressed by identifier rather than label: the home
    /// rail also carries an "Esports" chip, so `buttons["Esports"]` matches two elements and
    /// any tap on it fails as ambiguous.
    var esportsModeButton: XCUIElement { buttons["esports.mode.esports"] }
    var leaderboardModeButton: XCUIElement { buttons["esports.mode.leaderboard"] }
    /// The match detail screen's map-by-map scoreboard.
    var scoreboard: XCUIElement { otherElements["esports.scoreboard"] }
    /// The match detail screen's Market/Livestream toggle.
    var marketSegment: XCUIElement { otherElements["esports.detail.segment"] }
    /// The Livestream tab's link out to a broadcast we can't embed.
    var openBroadcastLink: XCUIElement { buttons["esports.detail.openBroadcast"] }
}
