import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
import Networking
import OrderbookDomain
@testable import OrderbookData

final class PriceHistoryRepositoryTests: XCTestCase {
    private let assetID = "history-token"

    func test_recentIntervalsUseClobSamplingAndAcceptASinglePoint() async throws {
        let cases: [(PriceHistoryInterval, String)] = [
            (.oneHour, "1"), (.sixHour, "1"), (.oneDay, "5"), (.oneWeek, "30")
        ]

        for (interval, fidelity) in cases {
            let transport = PriceHistoryFixtureTransport(steps: [
                .json(#"{"history":[{"t":1000,"p":0.25}]}"#)
            ])

            let points = try await makeRepository(transport).priceHistory(
                assetID: assetID, interval: interval
            )

            XCTAssertEqual(points, [point(1_000, cents: 25)], interval.rawValue)
            let requests = await transport.capturedRequests()
            XCTAssertEqual(requests.count, 1, interval.rawValue)
            try assertClobRequest(requests.first, interval: interval.rawValue, fidelity: fidelity)
        }
    }

    func test_emptyClobHistoryFallsBackToTheCorrespondingDataBucket() async throws {
        let cases: [(PriceHistoryInterval, String, String)] = [
            (.oneHour, "1", "60"), (.sixHour, "1", "60"),
            (.oneDay, "5", "300"), (.oneWeek, "30", "1800")
        ]

        for (interval, fidelity, bucket) in cases {
            let transport = PriceHistoryFixtureTransport(steps: [
                .json(#"{"history":[]}"#),
                dataPage([(1_000, 35)])
            ])

            let points = try await makeRepository(transport).priceHistory(
                assetID: assetID, interval: interval
            )

            XCTAssertEqual(points, [point(1_000, cents: 35)], interval.rawValue)
            let requests = await transport.capturedRequests()
            XCTAssertEqual(requests.count, 2, interval.rawValue)
            try assertClobRequest(requests.first, interval: interval.rawValue, fidelity: fidelity)
            try assertDataRequest(requests.last, interval: interval.rawValue, bucket: bucket)
        }
    }

    func test_clobHistoryDeduplicatesAndSortsTimestamps() async throws {
        let transport = PriceHistoryFixtureTransport(steps: [
            .json("""
            {"history":[{"t":2000,"p":0.25},{"t":1000,"p":0.5},{"t":2000,"p":0.25}]}
            """)
        ])

        let points = try await makeRepository(transport).priceHistory(
            assetID: assetID, interval: .oneHour
        )

        XCTAssertEqual(points, [point(1_000, cents: 50), point(2_000, cents: 25)])
        let requests = await transport.capturedRequests()
        XCTAssertEqual(requests.count, 1)
    }

    func test_clobHTTPFailureFallsBackToDataHistory() async throws {
        let transport = PriceHistoryFixtureTransport(steps: [
            .json("{}", statusCode: 503),
            dataPage([(1_000, 45)])
        ])

        let points = try await makeRepository(transport).priceHistory(
            assetID: assetID, interval: .oneDay
        )

        XCTAssertEqual(points, [point(1_000, cents: 45)])
        let requests = await transport.capturedRequests()
        XCTAssertEqual(requests.count, 2)
        try assertClobRequest(requests.first, interval: "1d", fidelity: "5")
        try assertDataRequest(requests.last, interval: "1d", bucket: "300")
    }

    func test_clobCancellationPropagatesWithoutDataFallback() async throws {
        for cancellation in PriceHistoryFixtureTransport.cancellations {
            let transport = PriceHistoryFixtureTransport(steps: [
                cancellation, dataPage([(1_000, 45)])
            ])

            do {
                _ = try await makeRepository(transport).priceHistory(
                    assetID: assetID, interval: .oneHour
                )
                XCTFail("Expected cancellation to propagate")
            } catch {
                XCTAssertTrue(isCancellation(error), "Unexpected error: \(error)")
            }

            let requests = await transport.capturedRequests()
            XCTAssertEqual(requests.count, 1)
            try assertClobRequest(requests.first, interval: "1h", fidelity: "1")
        }
    }

    func test_allHistoryKeepsOlderAndNewerFullPointsAroundTheFineOverlap() async throws {
        let latest = 1_795_600_000
        let old = latest - 60 * 86_400
        let fineStart = latest - 29 * 86_400
        let transport = PriceHistoryFixtureTransport(steps: [
            dataPage([(old, 10), (fineStart, 20)], nextCursor: "full-next"),
            dataPage([(fineStart + 10_800, 25), (latest, 40), (latest + 600, 55)]),
            dataPage([(fineStart, 30), (fineStart + 600, 35)], nextCursor: "fine-next"),
            dataPage([(latest - 600, 45), (latest, 50)])
        ])

        let points = try await makeRepository(transport).priceHistory(
            assetID: assetID, interval: .max
        )

        XCTAssertEqual(points, [
            point(old, cents: 10),
            point(fineStart, cents: 30),
            point(fineStart + 600, cents: 35),
            point(latest - 600, cents: 45),
            point(latest, cents: 50),
            point(latest + 600, cents: 55)
        ])
        let requests = await transport.capturedRequests()
        XCTAssertEqual(requests.count, 4)
        guard requests.count == 4 else { return }
        try assertDataRequest(requests[0], interval: "max", bucket: "10800")
        try assertDataRequest(requests[1], interval: "max", bucket: "10800", cursor: "full-next")
        try assertDataRequest(requests[2], interval: "1m", bucket: "600")
        try assertDataRequest(requests[3], interval: "1m", bucket: "600", cursor: "fine-next")
    }

    func test_failedFinePaginationPreservesTheCompletedFullHistory() async throws {
        let fullPoints = [point(1_000, cents: 10), point(9_000, cents: 40)]
        let transport = PriceHistoryFixtureTransport(steps: [
            dataPage([(1_000, 10), (9_000, 40)]),
            dataPage([(8_000, 30)], nextCursor: "fine-next"),
            .json("{}", statusCode: 503)
        ])

        let points = try await makeRepository(transport).priceHistory(
            assetID: assetID, interval: .max
        )

        XCTAssertEqual(points, fullPoints)
        let requests = await transport.capturedRequests()
        XCTAssertEqual(requests.count, 3)
        try assertDataRequest(requests.last, interval: "1m", bucket: "600", cursor: "fine-next")
    }

    func test_cancelledFinePaginationThrowsAfterFullHistorySucceeded() async throws {
        let transport = PriceHistoryFixtureTransport(steps: [
            dataPage([(1_000, 10), (9_000, 40)]),
            dataPage([(8_000, 30)], nextCursor: "fine-next"),
            .urlCancellation
        ])

        do {
            _ = try await makeRepository(transport).priceHistory(assetID: assetID, interval: .max)
            XCTFail("Expected cancellation instead of completed coarse history")
        } catch {
            XCTAssertTrue(isCancellation(error), "Unexpected error: \(error)")
        }

        let requests = await transport.capturedRequests()
        XCTAssertEqual(requests.count, 3)
        try assertDataRequest(requests.last, interval: "1m", bucket: "600", cursor: "fine-next")
    }

    func test_monthHistoryReadsBeyondFourPagesAndDeduplicatesSortedTimestamps() async throws {
        let transport = PriceHistoryFixtureTransport(steps: [
            dataPage([(4_000, 40)], nextCursor: "page-2"),
            dataPage([(1_000, 10)], nextCursor: "page-3"),
            dataPage([(3_000, 30)], nextCursor: "page-4"),
            dataPage([(1_000, 10)], nextCursor: "page-5"),
            dataPage([(2_000, 20)], nextCursor: "page-6"),
            dataPage([(5_000, 50)])
        ])

        let points = try await makeRepository(transport).priceHistory(
            assetID: assetID, interval: .oneMonth
        )

        XCTAssertEqual(points, [
            point(1_000, cents: 10), point(2_000, cents: 20), point(3_000, cents: 30),
            point(4_000, cents: 40), point(5_000, cents: 50)
        ])
        let requests = await transport.capturedRequests()
        XCTAssertEqual(requests.count, 6)
        for (index, request) in requests.enumerated() {
            let cursor = index == 0 ? nil : "page-\(index + 1)"
            try assertDataRequest(request, interval: "1m", bucket: "600", cursor: cursor)
        }
    }

    func test_dataCursorCycleThrowsInsteadOfReturningTruncatedHistory() async throws {
        let transport = PriceHistoryFixtureTransport(steps: [
            dataPage([(1_000, 10)], nextCursor: "cursor-a"),
            dataPage([(2_000, 20)], nextCursor: "cursor-b"),
            dataPage([(3_000, 30)], nextCursor: "cursor-a")
        ])

        do {
            _ = try await makeRepository(transport).priceHistory(
                assetID: assetID, interval: .oneMonth
            )
            XCTFail("Expected a repeated cursor to fail")
        } catch {
            XCTAssertFalse(error is PriceHistoryFixtureTransport.FixtureError)
            XCTAssertFalse(isCancellation(error))
        }

        let requests = await transport.capturedRequests()
        XCTAssertEqual(requests.count, 3)
        try assertDataRequest(requests.last, interval: "1m", bucket: "600", cursor: "cursor-b")
    }

    private func makeRepository(_ transport: PriceHistoryFixtureTransport) -> ClobOrderbookRepository {
        ClobOrderbookRepository(client: APIClient(transport: transport, retry: .none))
    }

    private func point(_ timestamp: Int, cents: Int) -> PriceHistoryPoint {
        PriceHistoryPoint(date: Date(timeIntervalSince1970: TimeInterval(timestamp)),
                          price: Decimal(cents) / 100)
    }

    private func dataPage(
        _ points: [(timestamp: Int, cents: Int)],
        nextCursor: String? = nil
    ) -> PriceHistoryFixtureTransport.Step {
        let rows = points.map {
            "{\"timestamp\":\($0.timestamp),\"price\":\(Double($0.cents) / 100)}"
        }.joined(separator: ",")
        let cursor = nextCursor.map { "\"\($0)\"" } ?? "null"
        return .json("""
        {"data":[\(rows)],"pagination":{"next_cursor":\(cursor)}}
        """)
    }

    private func assertClobRequest(
        _ request: URLRequest?, interval: String, fidelity: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        try assertRequest(request, host: "clob.polymarket.com", path: "/prices-history",
                          query: ["market": assetID, "interval": interval, "fidelity": fidelity],
                          file: file, line: line)
    }

    private func assertDataRequest(
        _ request: URLRequest?, interval: String, bucket: String, cursor: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var query = ["token_id": assetID, "interval": interval,
                     "bucket_seconds": bucket, "limit": "1000"]
        query["cursor"] = cursor
        try assertRequest(request, host: "data-api.polymarket.com", path: "/v2/prices-history",
                          query: query, file: file, line: line)
    }

    private func assertRequest(
        _ request: URLRequest?, host: String, path: String, query: [String: String],
        file: StaticString, line: UInt
    ) throws {
        let request = try XCTUnwrap(request, file: file, line: line)
        let url = try XCTUnwrap(request.url, file: file, line: line)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false),
                                       file: file, line: line)
        let items = components.queryItems ?? []
        XCTAssertEqual(request.httpMethod, "GET", file: file, line: line)
        XCTAssertEqual(url.host, host, file: file, line: line)
        XCTAssertEqual(url.path, path, file: file, line: line)
        XCTAssertEqual(items.count, query.count, file: file, line: line)
        for (name, value) in query {
            XCTAssertEqual(items.first { $0.name == name }?.value, value, file: file, line: line)
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError { return urlError.code == .cancelled }
        if case let APIError.unknown(underlying) = error { return isCancellation(underlying) }
        return false
    }
}

private actor PriceHistoryFixtureTransport: HTTPTransport {
    enum Step: Sendable {
        case json(String, statusCode: Int = 200)
        case cancellation
        case urlCancellation
    }

    enum FixtureError: Error {
        case unexpectedRequest
    }

    static let cancellations: [Step] = [.cancellation, .urlCancellation]

    private var steps: [Step]
    private var requests: [URLRequest] = []

    init(steps: [Step]) {
        self.steps = steps
    }

    func capturedRequests() -> [URLRequest] { requests }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        guard !steps.isEmpty else { throw FixtureError.unexpectedRequest }
        switch steps.removeFirst() {
        case let .json(body, statusCode):
            let response = HTTPURLResponse(url: request.url!, statusCode: statusCode,
                                           httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        case .cancellation:
            throw CancellationError()
        case .urlCancellation:
            throw URLError(.cancelled)
        }
    }
}
