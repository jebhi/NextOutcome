import Foundation
import MarketsDomain
import Networking

private struct PositionsPage: Decodable {
    let data: [PositionRow]
}

private struct PositionRow: Decodable {
    let proxyWallet: String
    let tokenId: String
    let name: String?
    let outcome: String
    let status: String
    let currentSize: Decimal
    let totalSize: Decimal
    let avgPrice: Decimal
    let currentValue: Decimal
    let totalPnl: Decimal

    var position: MarketPosition {
        MarketPosition(wallet: proxyWallet, tokenId: tokenId, name: name, outcome: outcome,
                       status: status, currentSize: currentSize, totalSize: totalSize,
                       averagePrice: avgPrice, currentValue: currentValue, totalPnl: totalPnl)
    }
}

struct MarketPositionsRequest {
    let client: APIClient
    static let limit = 30

    func fetch(conditionId: String, filter: MarketPositionFilter, ascending: Bool) async throws -> [MarketPosition] {
        switch filter {
        case .open, .closed:
            return try await page(conditionId: conditionId, status: filter.rawValue.uppercased(), ascending: ascending)
        case .all:
            async let open = page(conditionId: conditionId, status: "OPEN", ascending: ascending)
            async let closed = page(conditionId: conditionId, status: "CLOSED", ascending: ascending)
            let rows = try await open + closed
            return Array(rows.sorted {
                ascending ? $0.totalPnl < $1.totalPnl : $0.totalPnl > $1.totalPnl
            }.prefix(Self.limit))
        }
    }

    private func page(conditionId: String, status: String, ascending: Bool) async throws -> [MarketPosition] {
        let endpoint = Endpoint(host: .data, path: "/v2/positions", query: [
            "condition": conditionId, "status": status, "limit": String(Self.limit),
            "sort_by": "TOTAL_PNL", "sort_direction": ascending ? "ASC" : "DESC"
        ])
        let page: PositionsPage = try await client.fetch(endpoint)
        return page.data.map(\.position)
    }
}
