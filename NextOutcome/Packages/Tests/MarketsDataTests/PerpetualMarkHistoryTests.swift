import XCTest
import Networking
import MarketsDomain
@testable import MarketsData
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private actor MarkHistoryTransport: HTTPTransport {
    let fixture: @Sendable (String, String) -> String
    private(set) var intervals: [String] = []

    init(_ fixture: @escaping @Sendable (String, String) -> String) { self.fixture = fixture }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let interval = try XCTUnwrap(query.first { $0.name == "interval" }?.value)
        let cursor = try XCTUnwrap(query.first { $0.name == "start_timestamp" }?.value)
        intervals.append(interval)
        return (Data(fixture(interval, cursor).utf8),
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

final class PerpetualMarkHistoryTests: XCTestCase {
    func testYoungListingUsesFinerRealMarksOverTheFullRange() async throws {
        let transport = MarkHistoryTransport { interval, cursor in
            XCTAssertEqual(cursor, "0")
            let count = interval == "1d" ? 1 : interval == "1h" ? 9 : 80
            let rows = (1...count).map { "[\($0 * 1000),\"3.115\"]" }.joined(separator: ",")
            return "{\"data\":[\(rows)],\"more\":false}"
        }
        let repo = PerpetualMarketRepository(client: APIClient(transport: transport, retry: .none))
        let series = try await repo.markHistory(instrumentId: 99, range: .all)
        let intervals = await transport.intervals
        XCTAssertEqual(intervals, ["1d", "1h", "5m"])
        XCTAssertEqual(series.count, 80)
        XCTAssertEqual(series.first?.price, 3.115)
        XCTAssertEqual(series.last?.date.timeIntervalSince1970, 80)
    }

    func testFollowsNextPageSkipsInvalidMarksAndDeduplicatesBoundary() async throws {
        let t = Int64(Date().timeIntervalSince1970) * 1000 - 5000
        let transport = MarkHistoryTransport { _, cursor in
            if cursor == String(t + 3001) {
                return #"{"data":[[\#(t + 3000),"2.5"],[\#(t + 4000),"3"]],"more":false}"#
            }
            return #"{"data":[[\#(t + 1000),"1"],[\#(t + 2000),"0"],[\#(t + 2500),null],[\#(t + 3000),"2"]],"more":true}"#
        }
        let repo = PerpetualMarketRepository(client: APIClient(transport: transport, retry: .none))
        let series = try await repo.markHistory(instrumentId: 99, range: .hour)
        XCTAssertEqual(series.map(\.price), [1, 2.5, 3])
        XCTAssertEqual(series.map(\.date.timeIntervalSince1970), [1, 3, 4].map { Double(t) / 1000 + $0 })
    }
}
