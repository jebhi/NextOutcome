import XCTest
@testable import DesignSystem

final class ProbabilityKeyGeometryTests: XCTestCase {
    func testSportsGeometryIsSharedWithoutAColorPolicy() {
        XCTAssertEqual(ProbabilityKeyGeometry.cornerRadius, 11)
        XCTAssertEqual(ProbabilityKeyGeometry.minimumWidth, 74)
        XCTAssertEqual(ProbabilityKeyGeometry.minimumHeight, 36)
        XCTAssertEqual(ProbabilityKeyGeometry.multiplierWidth, 64)
        XCTAssertEqual(ProbabilityKeyGeometry.lip, 3)
        XCTAssertEqual(ProbabilityKeyGeometry.borderWidth, 1)
    }
    func testFontScalingKeepsProportionsAndRejectsInvalidMetrics() {
        XCTAssertEqual(ProbabilityKeyGeometry.scale(for: 16), 1)
        XCTAssertEqual(ProbabilityKeyGeometry.scale(for: 32), 2)
        XCTAssertEqual(ProbabilityKeyGeometry.scale(for: .nan), 1)
        XCTAssertEqual(ProbabilityKeyGeometry.scale(for: 0), 1)
    }
    func testTradeGeometryUsesWideDirectionKeyProportions() {
        XCTAssertEqual(ProbabilityKeyGeometry.Layout.trade.minimumHeight, 48)
        XCTAssertEqual(ProbabilityKeyGeometry.Layout.trade.cornerRadius, 16)
        XCTAssertEqual(ProbabilityKeyGeometry.Layout.trade.lip, 4)
        XCTAssertEqual(ProbabilityKeyGeometry.Layout.compact.minimumHeight, 36)
    }
}
