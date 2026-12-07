import XCTest
@testable import MarketsPresentation

final class MarketCarouselLayoutTests: XCTestCase {
    func testFirstAndLastCardsHaveTheSameViewportCenter() {
        for width in [240.0, 320, 390, 768, 1024] {
            let layout = MarketCarouselLayout(viewportWidth: width)
            XCTAssertEqual(layout.inset + layout.cardWidth / 2, width / 2, accuracy: 0.001)
            let lastCenter = layout.inset + 4 * layout.stride + layout.cardWidth / 2 - layout.offset(for: 4)
            XCTAssertEqual(lastCenter, width / 2, accuracy: 0.001)
            XCTAssertEqual(layout.contentWidth(count: 5) - width, layout.offset(for: 4), accuracy: 0.001)
        }
    }

    func testSmallerPerpetualCardsStillReachBothCenteredEdges() {
        let layout = MarketCarouselLayout(viewportWidth: 390, preferredCardWidth: 245, spacing: 12)
        XCTAssertEqual(layout.inset, 72.5)
        XCTAssertEqual(layout.page(at: layout.offset(for: 2)), 2)
        XCTAssertEqual(layout.contentWidth(count: 1), 390)
        XCTAssertEqual(layout.contentWidth(count: 0), 0)
    }

    func testDegenerateDimensionsNeverProduceInvalidOffsets() {
        let layout = MarketCarouselLayout(viewportWidth: .nan, preferredCardWidth: .infinity, spacing: -1)
        XCTAssertEqual(layout.viewportWidth, 1)
        XCTAssertEqual(layout.cardWidth, 1)
        XCTAssertEqual(layout.page(at: .nan), 0)
        XCTAssertEqual(layout.offset(for: -1), 0)
    }

    func testHotRailUsesSixteenPointSpacingAndRevealsAdjacentCards() {
        for width in [320.0, 390, 430] {
            let layout = MarketCarouselLayout(viewportWidth: width)
            XCTAssertEqual(layout.spacing, 16)
            XCTAssertGreaterThan(layout.inset - layout.spacing, 0)
        }
    }
}
