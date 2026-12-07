import Foundation
import XCTest
@testable import OrderbookDomain

final class ObserveOrderBookUseCaseTests: XCTestCase {
    func testLiveSnapshotArrivesBeforeRESTAndRemainsAuthoritative() async {
        let rest = AsyncStream<OrderBook>.makeStream()
        let socket = AsyncStream<OrderBookEvent>.makeStream()
        let observed = expectation(description: "Live snapshot received before REST")
        let live = OrderBook(assetID: "token", bids: [.init(price: 0.6, size: 10)],
                             asks: [.init(price: 0.7, size: 20)])
        let useCase = ObserveOrderBookUseCase(repository: SuspendedBookRepository(results: rest.stream),
                                              stream: ControlledBookStream(source: socket.stream))
        let consumer = Task {
            var books: [OrderBook] = []
            for await book in useCase.execute(assetID: "token") {
                if books.isEmpty { observed.fulfill() }
                books.append(book)
            }
            return books
        }
        socket.continuation.yield(.snapshot(bids: live.bids, asks: live.asks, tickSize: nil, lastTrade: nil))
        await fulfillment(of: [observed], timeout: 2)
        rest.continuation.yield(OrderBook(assetID: "token", bids: [.init(price: 0.3, size: 1)]))
        rest.continuation.finish()
        socket.continuation.finish()
        let books = await consumer.value
        XCTAssertEqual(books.first, live)
        XCTAssertEqual(books.last, live)
    }

    func testIncrementBeforeRESTIsReplayedOnTheSeed() async {
        let rest = AsyncStream<OrderBook>.makeStream()
        let socket = AsyncStream<OrderBookEvent>.makeStream()
        let observed = expectation(description: "Increment received before REST")
        let useCase = ObserveOrderBookUseCase(repository: SuspendedBookRepository(results: rest.stream),
                                              stream: ControlledBookStream(source: socket.stream))
        let consumer = Task {
            var books: [OrderBook] = []
            for await book in useCase.execute(assetID: "token") {
                if books.isEmpty { observed.fulfill() }
                books.append(book)
            }
            return books
        }
        socket.continuation.yield(.priceChanges([.init(side: .bid, price: 0.4, size: 9)]))
        await fulfillment(of: [observed], timeout: 2)
        rest.continuation.yield(OrderBook(assetID: "token", bids: [.init(price: 0.4, size: 1)],
                                         asks: [.init(price: 0.5, size: 7)]))
        rest.continuation.finish()
        socket.continuation.finish()
        let books = await consumer.value
        XCTAssertEqual(books.last?.bids, [.init(price: 0.4, size: 9)])
        XCTAssertEqual(books.last?.asks, [.init(price: 0.5, size: 7)])
    }

    func testCancellationClosesSuspendedRESTAndSocket() async {
        let restEnded = expectation(description: "REST cancelled")
        let socketEnded = expectation(description: "Socket cancelled")
        let opened = expectation(description: "Socket opened")
        let rest = AsyncStream<OrderBook> { continuation in
            continuation.onTermination = { _ in restEnded.fulfill() }
        }
        let socket = AsyncStream<OrderBookEvent> { continuation in
            continuation.onTermination = { _ in socketEnded.fulfill() }
        }
        let useCase = ObserveOrderBookUseCase(repository: SuspendedBookRepository(results: rest),
                                              stream: ControlledBookStream(source: socket, opened: opened))
        let consumer = Task {
            for await _ in useCase.execute(assetID: "token") {}
        }
        await fulfillment(of: [opened], timeout: 2)
        consumer.cancel()
        await consumer.value
        await fulfillment(of: [restEnded, socketEnded], timeout: 2)
    }
}

private struct ControlledBookStream: MarketStreaming, @unchecked Sendable {
    let source: AsyncStream<OrderBookEvent>
    var opened: XCTestExpectation? = nil

    func events(assetID: String) -> AsyncStream<OrderBookEvent> {
        opened?.fulfill()
        return source
    }
}

private struct SuspendedBookRepository: OrderbookRepository {
    let results: AsyncStream<OrderBook>

    func book(assetID: String) async throws -> OrderBook {
        var iterator = results.makeAsyncIterator()
        guard let value = await iterator.next() else { throw CancellationError() }
        return value
    }
    func priceHistory(assetID: String, interval: PriceHistoryInterval) async throws -> [PriceHistoryPoint] { [] }
    func serverTime() async throws -> Date { Date() }
    func recentTrades(eventID: String, limit: Int) async throws -> [RecentTrade] { [] }
    func recentTrades(conditionIDs: [String], assetIDs: [String]?, limit: Int) async throws -> [RecentTrade] { [] }
}
