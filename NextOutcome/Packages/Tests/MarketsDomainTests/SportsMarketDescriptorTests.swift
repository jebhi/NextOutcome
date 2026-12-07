import XCTest
import MarketsDomain

final class SportsMarketDescriptorTests: XCTestCase {
    private func market(_ type: String, id: String = "m", title: String = "Test player: Points O/U 20.5", line: Decimal? = nil, volume: Decimal = 1) -> Market {
        Market(id: id, question: title, slug: id, outcomes: [], volume: volume, liquidity: 1,
               endDate: nil, isResolved: false, imageURL: nil, sportsMarketType: type, line: line)
    }

    func testBasketballPeriodsKeepTheirMarketFamily() {
        let cases: [(String, MarketGroup, String)] = [
            ("first_half_moneyline", .moneyline, "half1"), ("first_half_spreads", .spreads, "half1"),
            ("first_half_team_totals", .teamTotals, "half1"), ("second_half_team_totals", .teamTotals, "half2"),
            ("q1_totals", .totals, "q1"), ("q4_spreads", .spreads, "q4")
        ]
        for (type, group, period) in cases {
            let descriptor = SportsMarketDescriptor(market: market(type))
            XCTAssertEqual(descriptor.group, group)
            XCTAssertEqual(descriptor.period.id, period)
        }
    }

    func testAllVerifiedBasketballTypesAvoidOther() {
        let types = ["moneyline", "spreads", "totals", "team_totals", "points", "rebounds", "assists",
                     "threes", "blocks", "steals", "basketball_game_overtime", "basketball_game_race_to_points",
                     "basketball_team_to_score_first", "basketball_odd_even", "first_half_moneyline",
                     "first_half_spreads", "first_half_totals", "first_half_team_totals", "second_half_team_totals",
                     "q1_spreads", "q1_totals", "q2_spreads", "q2_totals", "q3_spreads", "q3_totals", "q4_spreads", "q4_totals"]
        for type in types {
            XCTAssertNotEqual(SportsMarketDescriptor(market: market(type)).group, .other, type)
        }
    }

    func testPlayerThresholdsStayTogetherWithoutMergingDifferentPlayers() {
        let a = market("points", id: "a", line: 20.5)
        let b = market("points", id: "b", line: 22.5)
        let c = market("points", id: "c", title: "Another player: Points O/U 10.5", line: 10.5)
        let groups = MarketLineGroup.groups(for: [b, a, c])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].markets.map(\.id), ["a", "b"])
        XCTAssertEqual(groups[0].title, "Test player")
    }

    func testMapThresholdsNeverCollideAcrossMapsOrFamilies() {
        let markets = [
            market("round_over_under_game_1", id: "m1a", line: 20.5),
            market("round_over_under_game_1", id: "m1b", line: 22.5),
            market("round_over_under_game_2", id: "m2", line: 20.5),
            market("round_handicap_game_1", id: "h1", line: 2.5),
            market("round_handicap_game_2", id: "h2", line: 2.5)
        ]
        let groups = MarketLineGroup.groups(for: markets)
        XCTAssertEqual(groups.count, 4)
        XCTAssertEqual(groups[0].markets.map(\.id), ["m1a", "m1b"])
        XCTAssertEqual(Set(groups.map(\.id)).count, 4)
        XCTAssertEqual(SportsMarketDescriptor(market: markets[0]).mapNumber, 1)
        XCTAssertEqual(SportsMarketDescriptor(market: markets[2]).mapNumber, 2)
    }

    func testChildMapParserFallsBackToQuestionAndSeriesMarketsStaySeriesLevel() {
        let map = market("child_moneyline", title: "Match: Map 3 Winner")
        XCTAssertEqual(SportsMarketDescriptor(market: map).mapNumber, 3)
        for type in ["totals", "map_handicap", "moneyline"] {
            let descriptor = SportsMarketDescriptor(market: market(type, title: "Total maps: Map 3 may be needed", line: 2.5))
            XCTAssertNil(descriptor.mapNumber)
            XCTAssertEqual(descriptor.period, .fullGame)
            XCTAssertNil(MarketGroupClassifier.mapNumber(for: market(type, title: "Map 3")))
        }
        XCTAssertNil(MarketGroupClassifier.mapNumber(for: market("basketball_game_race_to_3")))
    }

    func testMapPeriodBucketsKeepTheirActualMapIdentity() {
        let buckets = MarketPeriodGroup.groups(for: [
            market("round_over_under_game_1", id: "a", line: 20.5),
            market("round_over_under_game_1", id: "b", line: 22.5),
            market("round_over_under_game_2", id: "c", line: 20.5)
        ])
        XCTAssertEqual(buckets.map(\.title), ["Map 1", "Map 2"])
        XCTAssertEqual(buckets.map { $0.markets.map(\.id) }, [["a", "b"], ["c"]])
    }

    func testLineSelectionIsPinnedAcrossReorderingAndHigherVolume() {
        let a = market("round_over_under_game_1", id: "a", line: 20.5)
        let b = market("round_over_under_game_1", id: "b", line: 22.5)
        var selection = MarketLineSelection()
        let initial = MarketLineGroup.groups(for: [a, b])
        selection.reconcile(initial)
        selection.select(marketID: "b", in: initial[0])
        let updated = MarketLineGroup.groups(for: [b, market("round_over_under_game_1", id: "a", line: 20.5, volume: 100)])
        selection.reconcile(updated)
        XCTAssertEqual(selection.market(in: updated[0])?.id, "b")
        selection.select(marketID: "not-a-contract", in: updated[0])
        XCTAssertEqual(selection.market(in: updated[0])?.id, "b")
        let removed = MarketLineGroup.groups(for: [a])
        selection.reconcile(removed)
        XCTAssertEqual(selection.market(in: removed[0])?.id, "a")
    }

    func testDifferentPeriodsAndStatisticsNeverShareAnAlternateLine() {
        let markets = [market("q1_totals", id: "q1", line: 20.5), market("q2_totals", id: "q2", line: 20.5),
                       market("points", id: "points", line: 20.5), market("rebounds", id: "rebounds", line: 20.5)]
        XCTAssertEqual(MarketLineGroup.groups(for: markets).count, 4)
    }

    func testOneSidedHandicapsKeepParticipantIdentity() {
        func handicap(_ name: String, _ id: String) -> Market {
            Market(id: id, question: "\(name) +2.5", slug: id,
                   outcomes: [.init(id: id + "y", title: "Yes", price: 0.5), .init(id: id + "n", title: "No", price: 0.5)],
                   volume: 1, liquidity: 1, endDate: nil, isResolved: false, imageURL: nil,
                   sportsMarketType: "round_handicap_game_1", groupItemTitle: "\(name) +2.5", line: 2.5)
        }
        let groups = MarketLineGroup.groups(for: [handicap("Alpha", "a"), handicap("Beta", "b")])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.map(\.title), ["Alpha", "Beta"])
    }

    func testUnknownSportTypesRemainInspectableWithoutInventingAStat() {
        let descriptor = SportsMarketDescriptor(market: market("future_unknown_stat"))
        XCTAssertEqual(descriptor.group, .other)
        XCTAssertNil(descriptor.statistic)
        XCTAssertFalse(descriptor.hasSelectableLine)
    }
}
