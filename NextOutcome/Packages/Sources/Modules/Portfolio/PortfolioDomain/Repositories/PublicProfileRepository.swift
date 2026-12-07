public protocol PublicProfileRepository: Sendable {
    func publicIdentity(for wallet: WalletAddress) async throws -> PublicProfileIdentity?
    func publicPositions(for wallet: WalletAddress, sort: PublicProfilePositionSort,
                         cursor: String?) async throws -> PublicProfilePositionsPage
}
