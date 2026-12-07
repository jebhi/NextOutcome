import Foundation
import XCTest
@testable import MarketsPresentation

final class EventDetailStickyHeaderTests: XCTestCase {
    func testRepeatedLayoutKeepsTheSameMeasuredHeight() {
        var measurement = EventDetailHeaderMeasurement()
        var calls = 0
        for _ in 0...120 {
            XCTAssertEqual(measurement.height(for: 320) { _ in
                calls += 1
                return 83.25
            }, 84)
        }
        XCTAssertEqual(calls, 1)
    }

    func testInvalidationAllowsTextSizeToGrowAndShrinkAtTheSameWidth() {
        var measurement = EventDetailHeaderMeasurement()
        XCTAssertEqual(measurement.height(for: 320) { _ in 42 }, 52)
        measurement.invalidate()
        XCTAssertEqual(measurement.height(for: 320) { _ in 116.25 }, 117)
        XCTAssertEqual(measurement.height, 117)
        measurement.invalidate()
        XCTAssertEqual(measurement.height(for: 320) { _ in 42 }, 52)
    }

    func testWidthChangesRemeasureTheFullContent() {
        var measurement = EventDetailHeaderMeasurement()
        var calls = 0
        let measure: (CGFloat) -> CGFloat = { width in
            calls += 1
            return width < 350 ? 108 : 72
        }
        XCTAssertEqual(measurement.height(for: 390, measure: measure), 72)
        XCTAssertEqual(measurement.height(for: 320, measure: measure), 108)
        XCTAssertEqual(measurement.height(for: 320, measure: measure), 108)
        XCTAssertEqual(calls, 2)
    }

    func testInvalidMeasurementsPreserveTheHeightAndAllowRetry() {
        var measurement = EventDetailHeaderMeasurement()
        XCTAssertEqual(measurement.height(for: 390) { _ in 80 }, 80)
        let invalidValues: [CGFloat] = [0, -1, .nan, .infinity]
        for width in invalidValues {
            XCTAssertEqual(measurement.height(for: width) { _ in
                XCTFail("Invalid widths must not reach the hosting measurement.")
                return 200
            }, 80)
        }
        for height in invalidValues {
            XCTAssertEqual(measurement.height(for: 320) { _ in height }, 80)
        }
        XCTAssertEqual(measurement.height(for: 320) { _ in 96.25 }, 97)
    }
}
