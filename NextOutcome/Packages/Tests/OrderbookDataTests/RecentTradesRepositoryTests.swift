import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
import Networking
import OrderbookDomain
@testable import OrderbookData

final class RecentTradesRepositoryTests: XCTestCase {
    func testLivePollUsesV2EventFilterAndBypassesCachedResponses() async throws {
        let transport = RecentTradesFixtureTransport(responses: [Self.page, Self.page])
        let repository = ClobOrderbookRepository(client: APIClient(transport: transport, retry: .none))

        let first = try await repository.recentTrades(eventID: "1471057", limit: 10)
        let second = try await repository.recentTrades(eventID: "1471057", limit: 10)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 2)
        XCTAssertNotEqual(first[0].id, first[1].id)
        XCTAssertEqual(first[0].side, .sell)
        XCTAssertEqual(first[0].outcome, "Up")
        XCTAssertEqual(first[0].timestamp.timeIntervalSince1970, 1_795_920_869)
        let amount = try XCTUnwrap(first[0].amountUSD)
        XCTAssertEqual(NSDecimalNumber(decimal: amount).doubleValue, 8.3556, accuracy: 0.000001)

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "data-api.polymarket.com")
            XCTAssertEqual(url.path, "/v2/trades")
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            var query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            let refreshTime = try XCTUnwrap(query.removeValue(forKey: "_").flatMap(Int64.init))
            XCTAssertGreaterThan(refreshTime, 0)
            XCTAssertEqual(query, ["event_id": "1471057", "limit": "10"])
        }
    }

    func testEmptyV2PageProducesNoInventedTrades() async throws {
        let transport = RecentTradesFixtureTransport(responses: [#"{"data":[],"pagination":{"next_cursor":null}}"#])
        let repository = ClobOrderbookRepository(client: APIClient(transport: transport, retry: .none))

        let trades = try await repository.recentTrades(eventID: "pending", limit: 10)

        XCTAssertTrue(trades.isEmpty)
    }

    func testConditionLookupUsesBoundedFilterAndValidatesConditionAndAsset() async throws {
        let transport = RecentTradesFixtureTransport(responses: [#"""
        {"data":[
          {"condition_id":"condition-a","token_id":"up-token","proxy_wallet":"wallet-a","transaction_hash":"tx-a","side":"BUY","size":25,"price":0.4,"timestamp":1795920869,"outcome":"Up"},
          {"condition_id":"condition-b","token_id":"down-token","side":"SELL","size":10,"price":0.5,"timestamp":1795920870,"outcome":"Down"},
          {"condition_id":"condition-outside","token_id":"up-token","side":"BUY","size":10,"price":0.5,"timestamp":1795920871,"outcome":"Up"},
          {"condition_id":"condition-a","token_id":"other-token","side":"BUY","size":10,"price":0.5,"timestamp":1795920872,"outcome":"Up"},
          {"token_id":"up-token","side":"BUY","size":10,"price":0.5,"timestamp":1795920872,"outcome":"Up"},
          {"condition_id":"condition-a","side":"BUY","size":10,"price":0.5,"timestamp":1795920872,"outcome":"Up"},
          {"condition_id":"condition-a","token_id":"up-token","side":"UNKNOWN","size":10,"price":0.5,"timestamp":1795920873,"outcome":"Up"}
        ]}
        """#])
        let repository = ClobOrderbookRepository(client: APIClient(transport: transport, retry: .none))

        let trades = try await FetchRecentTradesUseCase(repository: repository).execute(
            conditionIDs: [" CONDITION-A ", "condition-b", "condition-a"],
            assetIDs: ["up-token", "down-token"]
        )

        XCTAssertEqual(trades.count, 2)
        XCTAssertEqual(trades.map(\.transactionHash), ["tx-a", nil])
        XCTAssertEqual(trades.compactMap(\.assetID), ["up-token", "down-token"])
        XCTAssertEqual(trades.map(\.side), [.buy, .sell])
        XCTAssertEqual(trades.first?.assetID, "up-token")
        XCTAssertEqual(trades.first?.side, .buy)
        XCTAssertEqual(trades.first?.amountUSD, 10)

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first?.url)
        let components = try XCTUnwrap(URLComponents(url: request, resolvingAgainstBaseURL: false))
        let queryItems = try XCTUnwrap(components.queryItems)
        let query = Dictionary(uniqueKeysWithValues: queryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["condition"], "condition-a,condition-b")
        XCTAssertEqual(query["limit"], "50")
        XCTAssertNil(query["event_id"])
        XCTAssertNil(query["asset"])
        XCTAssertNotNil(query["_"])
    }

    func testMissingOrMalformedScopeCannotOpenAnUnfilteredRequest() async throws {
        let transport = RecentTradesFixtureTransport(responses: [])
        let repository = ClobOrderbookRepository(client: APIClient(transport: transport, retry: .none))
        let useCase = FetchRecentTradesUseCase(repository: repository)

        let empty = try await useCase.execute(conditionIDs: [" "])
        let noAssets = try await useCase.execute(conditionIDs: ["condition-a"], assetIDs: [])
        let noEvent = try await repository.recentTrades(eventID: " ", limit: 50)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(noAssets.isEmpty)
        XCTAssertTrue(noEvent.isEmpty)
        do {
            _ = try await useCase.execute(conditionIDs: ["condition-a,condition-b"])
            XCTFail("A condition ID cannot inject additional CSV values")
        } catch let error as FetchRecentTradesUseCase.QueryError {
            XCTAssertEqual(error, .invalidConditionID)
        }
        let requests = await transport.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testConditionOnlyQueryCapsResultsAndKeepsVerifiedSellsForOtherConsumers() async throws {
        let transport = RecentTradesFixtureTransport(responses: [#"""
        {"data":[
          {"condition_id":"condition-a","token_id":"down-token","side":"SELL","size":10,"price":0.5,"timestamp":1795920871},
          {"condition_id":"condition-a","token_id":"up-token","side":"BUY","size":25,"price":0.4,"timestamp":1795920869}
        ]}
        """#])
        let repository = ClobOrderbookRepository(client: APIClient(transport: transport, retry: .none))
        let trades = try await FetchRecentTradesUseCase(repository: repository).execute(conditionIDs: ["condition-a"], limit: 1)

        XCTAssertEqual(trades.map(\.assetID), ["down-token"])
        XCTAssertEqual(trades.map(\.side), [.sell])
    }

    func testConditionLookupRejectsTooManyConditionsWithoutNetworking() async throws {
        let transport = RecentTradesFixtureTransport(responses: [])
        let repository = ClobOrderbookRepository(client: APIClient(transport: transport, retry: .none))

        do {
            _ = try await repository.recentTrades(
                conditionIDs: (0...FetchRecentTradesUseCase.maximumConditionIDs).map { "condition-\($0)" },
                assetIDs: nil,
                limit: 50
            )
            XCTFail("Expected the condition limit to be enforced")
        } catch let error as FetchRecentTradesUseCase.QueryError {
            XCTAssertEqual(error, .tooManyConditionIDs)
        }
        let requests = await transport.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testSnakeCaseWalletAndTransactionHashRemainPartOfIdentity() throws {
        let response = try JSONDecoder.polymarket.decode(RecentTradesResponseDTO.self, from: Data(Self.page.utf8))
        let original = OrderbookMapper.recentTrades(from: response.data)
        let reversed = OrderbookMapper.recentTrades(from: Array(response.data.reversed()))

        XCTAssertEqual(response.data[0].proxyWallet, "wallet-a")
        XCTAssertEqual(response.data[0].transactionHash, "transaction-a")
        XCTAssertNotEqual(original[0].id, original[1].id)
        XCTAssertEqual(original.map(\.id), reversed.reversed().map(\.id))
    }

    // Real v2 numeric field shapes with synthetic identities for the regression fixture.
    private static let page = #"""
    {
      "data": [
        {"proxy_wallet":"wallet-a","transaction_hash":"transaction-a","side":"SELL",
         "size":8.44,"price":0.99,"timestamp":1795920869,"outcome":"Up"},
        {"proxy_wallet":"wallet-b","transaction_hash":"transaction-b","side":"SELL",
         "size":8.44,"price":0.99,"timestamp":1795920869,"outcome":"Up"}
      ],
      "pagination":{"limit":10,"has_more":true,"next_cursor":"older-trades"}
    }
    """#
}

private actor RecentTradesFixtureTransport: HTTPTransport {
    private var responses: [String]
    private(set) var requests: [URLRequest] = []

    init(responses: [String]) {
        self.responses = responses
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        guard !responses.isEmpty, let url = request.url else { throw URLError(.badServerResponse) }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Cache-Control": "public, max-age=300"])!
        return (Data(responses.removeFirst().utf8), response)
    }
}
