//
//  SimulatedTradeSubmitterTests.swift
//  NextOutcome
//

import XCTest
@testable import TradingDomain
import SharedDomain

final class SimulatedTradeSubmitterTests: XCTestCase {
    func test_viewSuppliedPriceCannotProduceAnUnpersistedFill() async {
        let submitter = SimulatedTradeSubmitter()
        do {
            _ = try await submitter.submit(marketID: "m1", side: .yes, amountUSD: 10, priceCents: 50)
            XCTFail("A displayed price without an executable quote or account must not produce a fill")
        } catch let error as PaperTradingError {
            XCTAssertEqual(error, .quoteUnavailable)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
