import XCTest
import MarketsDomain
@testable import MarketsPresentation

final class EventRulesProjectionTests: XCTestCase {
    func testOptionsMapMarketsAndOutcomesToTheirOwnRules() {
        let home = market(
            id: "home",
            title: "Uthai Thani FC",
            outcomes: [Outcome(id: "home-yes", title: "Yes", price: 0.6),
                       Outcome(id: "home-no", title: "No", price: 0.4)],
            rules: "The home team must win."
        )
        let winner = market(
            id: "winner",
            title: "Winner",
            outcomes: [Outcome(id: "home-team", title: "Uthai Thani FC", price: 0.5),
                       Outcome(id: "tie", title: "Tie", price: 0.2),
                       Outcome(id: "away-team", title: "Sisaket United FC", price: 0.3)]
        )

        let options = EventRulesProjection.options(
            markets: [home, winner],
            eventDescription: "Use the official match result."
        )

        XCTAssertEqual(options.map(\.rule.title), [
            "Uthai Thani FC",
            "Winner · Uthai Thani FC",
            "Winner · Tie",
            "Winner · Sisaket United FC"
        ])
        XCTAssertNil(options[0].outcomeID)
        XCTAssertEqual(options[0].rule.text, "The home team must win.")
        XCTAssertEqual(options[2].outcomeID, "tie")
        XCTAssertEqual(options[2].rule.text, "Use the official match result.")
    }

    func testExplicitChoiceTakesPriorityOverPreferredMarket() throws {
        let markets = [market(id: "home", title: "Home"), market(id: "away", title: "Away")]
        let options = EventRulesProjection.options(markets: markets, eventDescription: nil)
        let selected = try XCTUnwrap(EventRulesProjection.selectedOption(
            in: options,
            id: "away",
            preferredMarketID: "home"
        ))

        XCTAssertEqual(selected.market.id, "away")
        XCTAssertEqual(EventRulesProjection.selectedOption(
            in: options,
            id: nil,
            preferredMarketID: "home"
        )?.market.id, "home")
    }

    func testPreferredOutcomeSelectsTheMatchingTeamWithinAMarket() {
        let winner = market(id: "winner", title: "Winner", outcomes: [
            Outcome(id: "home-team", title: "Home", price: 0.6),
            Outcome(id: "away-team", title: "Away", price: 0.4)
        ])
        let options = EventRulesProjection.options(markets: [winner], eventDescription: nil)

        XCTAssertEqual(EventRulesProjection.selectedOption(
            in: options, id: nil, preferredMarketID: winner.id, preferredOutcomeID: "away-team"
        )?.outcomeID, "away-team")
        XCTAssertEqual(EventRulesProjection.selectedOption(
            in: options, id: options[0].id, preferredMarketID: winner.id, preferredOutcomeID: "away-team"
        )?.outcomeID, "home-team")
        XCTAssertEqual(EventRulesProjection.selectedOption(
            in: options, id: "removed-option", preferredMarketID: winner.id, preferredOutcomeID: "removed-outcome"
        )?.outcomeID, "home-team")
    }

    func testTimelineUsesOnlyDatesAndResolutionStateFromEventAndMarket() throws {
        let kickoff = Date(timeIntervalSince1970: 1_800_000_000)
        let close = Date(timeIntervalSince1970: 1_800_003_600)
        let event = Event(
            id: "match",
            title: "Uthai Thani FC vs. Sisaket United FC",
            slug: "match",
            markets: [],
            volume: 0,
            imageURL: nil,
            gameStartTime: kickoff,
            ended: true,
            closed: true,
            endDate: close
        )
        let selectedMarket = market(id: "home", title: "Uthai Thani FC", endDate: close, isResolved: true)

        let stages = EventRulesProjection.timeline(event: event, market: selectedMarket)

        XCTAssertEqual(stages.map { $0.id.rawValue }, ["start", "close", "payout"])
        XCTAssertEqual(stages[0].date, kickoff)
        XCTAssertTrue(stages[0].isComplete)
        XCTAssertEqual(stages[1].date, close)
        XCTAssertTrue(stages[1].isComplete)
        XCTAssertNil(stages[2].date)
        XCTAssertEqual(stages[2].detail, "Awaiting final resolution.")
    }

    func testSelectedMarketDatesAndClosedFlagTakePriorityOverTheEvent() throws {
        let eventStart = Date(timeIntervalSince1970: 1_800_000_000)
        let marketStart = eventStart.addingTimeInterval(300)
        let marketClose = eventStart.addingTimeInterval(600)
        let event = Event(
            id: "event", title: "Event", slug: "event", markets: [], volume: 0, imageURL: nil,
            gameStartTime: eventStart, closed: true, endDate: eventStart.addingTimeInterval(3_600)
        )
        let selectedMarket = market(
            id: "market", title: "Outcome", endDate: marketClose, eventStartTime: marketStart
        )

        let stages = EventRulesProjection.timeline(
            event: event, market: selectedMarket, now: marketStart.addingTimeInterval(1)
        )

        XCTAssertEqual(stages[0].date, marketStart)
        XCTAssertTrue(stages[0].isComplete)
        XCTAssertEqual(stages[1].date, marketClose)
        XCTAssertFalse(stages[1].isComplete)
        XCTAssertEqual(stages[1].detail, "Scheduled")
        XCTAssertEqual(stages[2].detail, "After final resolution. Timing to be determined.")
    }

    func testClosedMarketWithoutADateStillShowsItsActualClosedState() {
        let event = Event(id: "event", title: "Event", slug: "event", markets: [], volume: 0, imageURL: nil)
        let selectedMarket = market(id: "market", title: "Outcome", isResolved: true)

        let stages = EventRulesProjection.timeline(event: event, market: selectedMarket)

        XCTAssertEqual(stages.map { $0.id.rawValue }, ["close", "payout"])
        XCTAssertNil(stages[0].date)
        XCTAssertTrue(stages[0].isComplete)
        XCTAssertEqual(stages[1].detail, "Awaiting final resolution.")
        XCTAssertFalse(stages[1].isComplete)
    }

    func testResolutionStatusNeverInventsAPayoutDateOrCompletion() throws {
        let event = Event(id: "event", title: "Event", slug: "event", markets: [], volume: 0, imageURL: nil)
        let cases = [
            (" Resolved ", "Resolution confirmed. Payout timing to be determined."),
            ("proposed", "Outcome proposed. Awaiting final confirmation."),
            ("disputed", "Resolution disputed. Awaiting final confirmation.")
        ]

        for (status, detail) in cases {
            let selectedMarket = market(id: "market", title: "Outcome", isResolved: true, resolutionStatus: status)
            let payout = try XCTUnwrap(EventRulesProjection.timeline(event: event, market: selectedMarket).last)

            XCTAssertEqual(payout.id, .payout)
            XCTAssertEqual(payout.detail, detail)
            XCTAssertNil(payout.date)
            XCTAssertFalse(payout.isComplete)
        }
    }

    func testTimelineOmitsUnavailableStartAndCloseDates() {
        let event = Event(id: "event", title: "Event", slug: "event", markets: [], volume: 0, imageURL: nil)
        let selectedMarket = market(id: "market", title: "Outcome")

        let stages = EventRulesProjection.timeline(event: event, market: selectedMarket)

        XCTAssertEqual(stages.map { $0.id.rawValue }, ["payout"])
        XCTAssertNil(stages.first?.date)
    }

    private func market(
        id: String,
        title: String,
        outcomes: [Outcome] = [],
        rules: String? = nil,
        endDate: Date? = nil,
        isResolved: Bool = false,
        eventStartTime: Date? = nil,
        resolutionStatus: String? = nil
    ) -> Market {
        Market(
            id: id,
            question: title,
            slug: id,
            outcomes: outcomes,
            volume: 0,
            liquidity: 0,
            endDate: endDate,
            isResolved: isResolved,
            imageURL: nil,
            groupItemTitle: title,
            rules: rules,
            eventStartTime: eventStartTime,
            resolutionStatus: resolutionStatus
        )
    }
}
