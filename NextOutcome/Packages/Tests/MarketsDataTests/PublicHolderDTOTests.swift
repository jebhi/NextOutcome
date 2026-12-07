import XCTest
import MarketsDomain
@testable import MarketsData

final class PublicHolderDTOTests: XCTestCase {
    private func decoder() -> JSONDecoder { let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase; return decoder }
    func testV2EnvelopeKeepsBothSidesOfTheSameWalletAndUsesTokenIdentity() throws {
        let json = ##"{"data":[{"token_id":"up-token","holders":[{"proxy_wallet":"0xSame","token_id":"up-token","outcome_index":0,"name":"Whale","amount":100,"current_value":60}]},{"token_id":"down-token","holders":[{"proxy_wallet":"0xsame","token_id":"down-token","outcome_index":0,"name":"Whale","amount":"200","current_value":"80"}]}]}"##
        let response = try decoder().decode(HoldersResponseDTO.self, from: Data(json.utf8))
        let holders = HolderMapper.holders(from: response.data)
        XCTAssertEqual(holders.count, 2)
        XCTAssertNotEqual(holders[0].id, holders[1].id)
        let outcomes = [Outcome(id: "up-token", title: "Up", price: 0.6), Outcome(id: "down-token", title: "Down", price: 0.4)]
        let labelled = holders.compactMap { $0.labelled(with: outcomes) }
        XCTAssertEqual(labelled.first?.outcome, "Down", "token_id must win over a mismatching outcome_index")
        XCTAssertEqual(labelled.first?.currentValue, 80)
    }
    func testDuplicateWalletTokenRowsAreNotDoubleCountedAndHiddenNameIsNotShown() throws {
        let json = ##"{"data":[{"token_id":"token","holders":[{"proxy_wallet":"0xSAME","name":"Hidden name","display_username_public":false,"pseudonym":"Public alias","amount":100},{"proxy_wallet":"0xsame","name":"Hidden name","display_username_public":false,"pseudonym":"Public alias","amount":90}]}]}"##
        let rows = HolderMapper.holders(from: try decoder().decode(HoldersResponseDTO.self, from: Data(json.utf8)).data)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].name, "Public alias")
        XCTAssertEqual(rows[0].shares, 100)
    }
    func testUnknownTokenCannotBeLabelledAsADifferentMarketsOutcome() throws {
        let holder = Holder(id: "wallet", name: "Whale", profileImageURL: nil, outcome: "Yes", shares: 10, tokenID: "wrong", outcomeIndex: 0)
        XCTAssertNil(holder.labelled(with: [Outcome(id: "correct", title: "Candidate", price: 0.5)]))
    }
    func testMissingIdentityDoesNotGenerateAPlaceholderHolderAndValidEmptyIsEmpty() throws {
        let invalid = ##"{"data":[{"token_id":"token","holders":[{"name":"Missing wallet","amount":100}]}]}"##
        XCTAssertTrue(HolderMapper.holders(from: try decoder().decode(HoldersResponseDTO.self, from: Data(invalid.utf8)).data).isEmpty)
        let empty = try decoder().decode(HoldersResponseDTO.self, from: Data(#"{"data":[],"pagination":{"has_more":false}}"#.utf8))
        XCTAssertTrue(empty.data.isEmpty)
        XCTAssertThrowsError(try decoder().decode(HoldersResponseDTO.self, from: Data("[]".utf8)))
    }
    func testPerpetualPublicRankingDecodesSignedPositionsAndFinancialNumbers() throws {
        let json = ##"{"instrument_id":1,"symbol":"SP500-USD","timestamp":1795256491205,"total":2,"entries":[{"rank":2,"account":"0xLong","side":"long","size":"10","entry_price":"100","notional":"1000","unrealized_pnl":"-5","leverage":20},{"rank":1,"account":"0xShort","side":"short","size":"-20","entry_price":"100","notional":"2000","unrealized_pnl":"15","leverage":10}]}"##
        let snapshot = try decoder().decode(PerpetualHolderResponseDTO.self, from: Data(json.utf8)).snapshot
        XCTAssertEqual(snapshot.instrumentID, 1)
        XCTAssertEqual(snapshot.total, 2)
        XCTAssertEqual(snapshot.holders[0].side, .short)
        XCTAssertEqual(snapshot.holders[0].size, -20)
        XCTAssertEqual(snapshot.holders[0].unrealizedPnL, 15)
        XCTAssertEqual(snapshot.holders[1].unrealizedPnL, -5)
    }
    func testEmptyPerpetualPayloadIsDifferentFromAnInvalidPayload() throws {
        let empty = ##"{"instrument_id":1,"symbol":"SP500-USD","timestamp":1795256491205,"total":0,"entries":[]}"##
        XCTAssertTrue(try decoder().decode(PerpetualHolderResponseDTO.self, from: Data(empty.utf8)).snapshot.holders.isEmpty)
        XCTAssertThrowsError(try decoder().decode(PerpetualHolderResponseDTO.self, from: Data(#"{"error":"unavailable"}"#.utf8)))
    }
}
