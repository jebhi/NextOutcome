import XCTest
@testable import DesignSystem

final class ShellFormatTests: XCTestCase {
    func test_balanceLabel_formatsTwoDecimalsWithDollar() {
        XCTAssertEqual(ShellFormat.balanceLabel(Decimal(string: "7.02")), "$7.02")
    }

    func test_balanceLabel_wholeNumber_stillTwoDecimals() {
        XCTAssertEqual(ShellFormat.balanceLabel(Decimal(7)), "$7.00")
    }

    func test_balanceLabel_nilIsPlaceholder() {
        XCTAssertEqual(ShellFormat.balanceLabel(nil), "$--")
    }

    func test_tabBalance_truncatesTowardZeroWithGrouping() {
        XCTAssertEqual(ShellFormat.tabBalance(Decimal(string: "27.79")!), "$27")
        XCTAssertEqual(ShellFormat.tabBalance(Decimal(string: "10086.4")!), "$10,086")
        XCTAssertEqual(ShellFormat.tabBalance(Decimal(string: "999.999")!), "$999")
        XCTAssertEqual(ShellFormat.tabBalance(Decimal(string: "1234567.89")!), "$1,234,567")
        XCTAssertEqual(ShellFormat.tabBalance(0), "$0")
        XCTAssertEqual(ShellFormat.tabBalance(Decimal(string: "0.99")!), "$0")
    }

    func test_shortAddress_truncatesTo0xPlusEightThenEllipsis() {
        XCTAssertEqual(
            ShellFormat.shortAddress("0xd8C7e8F26546f64e1234567890"),
            "0xd8C7e8F2…"
        )
    }

    func test_shortAddress_nilIsEmptyDash() {
        XCTAssertEqual(ShellFormat.shortAddress(nil), "—")
    }
}
