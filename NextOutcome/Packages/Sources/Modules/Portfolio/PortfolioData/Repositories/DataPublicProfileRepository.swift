import Foundation
import Networking
import PortfolioDomain

public struct DataPublicProfileRepository: PublicProfileRepository {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func publicIdentity(for wallet: WalletAddress) async throws -> PublicProfileIdentity? {
        let response: PublicProfileResponseDTO = try await client.fetch(Endpoint(
            host: .gamma,
            path: "/public-profiles",
            query: ["address": wallet.value]
        ))
        return response.profiles.first(where: { profile in
            [profile.address, profile.proxyWallet]
                .compactMap { $0?.lowercased() }
                .contains(wallet.value)
        })?.identity
    }

    public func publicPositions(
        for wallet: WalletAddress,
        sort: PublicProfilePositionSort,
        cursor: String?
    ) async throws -> PublicProfilePositionsPage {
        var query = [
            "user": wallet.value,
            "status": "OPEN",
            "filter_type": "TOKENS",
            "filter_amount": "0.1",
            "limit": "20",
            "sort_by": sort == .mostRecent ? "TIMESTAMP" : "UNREALIZED_PNL",
            "sort_direction": "DESC",
        ]
        if let cursor { query["cursor"] = cursor }

        let response: PublicProfilePositionsResponseDTO = try await client.fetch(Endpoint(
            host: .data,
            path: "/v2/positions",
            query: query
        ))
        return PublicProfilePositionsPage(
            positions: response.data.compactMap(\.position),
            nextCursor: response.pagination.nextCursor
        )
    }
}
