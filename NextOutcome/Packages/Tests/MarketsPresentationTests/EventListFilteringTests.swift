//
//  EventListFilteringTests.swift
//  NextOutcome
//

import XCTest
import Observation
@testable import MarketsPresentation
import MarketsDomain
import DesignSystem

@MainActor
final class EventListFilteringTests: XCTestCase {
    private func tag(_ label: String) -> Tag { Tag(id: "id-\(label)", label: label, slug: label.lowercased()) }

    func test_visibleEvents_hideSports_dropsSportsEvents() async {
        let vm = EventListViewModel.makeForTesting(events: [
            Event(id: "1", title: "Game", slug: "g", markets: [.fixture()], volume: 0, imageURL: nil,
                  tags: [tag("Soccer")]),
            Event(id: "2", title: "Vote", slug: "v", markets: [.fixture()], volume: 0, imageURL: nil,
                  tags: [tag("Politics")])
        ])
        XCTAssertEqual(vm.visibleEvents.map(\.id), ["1", "2"])
        vm.toggleHideSports()
        XCTAssertEqual(vm.visibleEvents.map(\.id), ["2"])
    }

    func testCachedProjectionKeepsObservingFilterChangesAfterAnotherRender() async {
        let vm = EventListViewModel.makeForTesting(events: [
            Event(id: "sports", title: "Game", slug: "game", markets: [.fixture()], volume: 0, imageURL: nil,
                  tags: [tag("Soccer")]),
            Event(id: "politics", title: "Vote", slug: "vote", markets: [.fixture()], volume: 0, imageURL: nil,
                  tags: [tag("Politics")])
        ])
        _ = vm.visibleEvents
        _ = vm.hotEvents
        _ = vm.feedEvents
        let changed = expectation(description: "Cached projection observes its input revision")
        withObservationTracking {
            _ = vm.visibleEvents
            _ = vm.hotEvents
            _ = vm.feedEvents
        } onChange: { changed.fulfill() }
        vm.toggleHideSports()
        await fulfillment(of: [changed], timeout: 1)
        XCTAssertEqual(vm.visibleEvents.map(\.id), ["politics"])
        XCTAssertEqual(vm.feedEvents.map(\.id), ["politics"])
    }

    func testCachedProjectionReplacesOldRowsAndClearsForLoading() {
        let old = Event(id: "event", title: "Old", slug: "event", markets: [.fixture()], volume: 0, imageURL: nil)
        let new = Event(id: "event", title: "Updated", slug: "event", markets: [.fixture()], volume: 0, imageURL: nil)
        let vm = EventListViewModel.makeForTesting(events: [old])
        XCTAssertEqual(vm.feedEvents.map(\.title), ["Old"])
        vm.seedForTesting(state: .loaded([new]), nextCursor: nil)
        XCTAssertEqual(vm.visibleEvents.map(\.title), ["Updated"])
        XCTAssertEqual(vm.feedEvents.map(\.title), ["Updated"])
        vm.seedForTesting(state: .loading, nextCursor: nil)
        XCTAssertTrue(vm.visibleEvents.isEmpty)
        XCTAssertTrue(vm.hotEvents.isEmpty)
        XCTAssertTrue(vm.feedEvents.isEmpty)
    }
}
