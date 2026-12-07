import Foundation
import SwiftUI
import PortfolioDomain

public struct OwnerPublicProfile: Sendable, Equatable {
    public enum Positions: Sendable, Equatable {
        case loading
        case failed
        case loaded([PublicProfilePosition])
    }

    public let identity: PublicProfileIdentity
    public let realizedPnL: Decimal?
    public let simulatedVolume: Decimal?
    public let access: PublicProfileAccess
    public let positions: Positions

    public init(identity: PublicProfileIdentity = .init(), realizedPnL: Decimal? = nil,
                simulatedVolume: Decimal? = nil,
                access: PublicProfileAccess = .visible, positions: Positions = .loaded([])) {
        self.identity = identity
        self.realizedPnL = realizedPnL
        self.simulatedVolume = simulatedVolume
        self.access = access
        self.positions = positions
    }
}

private struct OwnerPublicProfileProviderKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> OwnerPublicProfile)? = nil
}

private struct OwnerPublicProfileRefreshKey: EnvironmentKey {
    static let defaultValue: (@MainActor () async -> Void)? = nil
}

private struct PublicProfileRepositoryKey: EnvironmentKey {
    static let defaultValue: (any PublicProfileRepository)? = nil
}

public extension EnvironmentValues {
    var ownerPublicProfileProvider: (@MainActor () -> OwnerPublicProfile)? {
        get { self[OwnerPublicProfileProviderKey.self] }
        set { self[OwnerPublicProfileProviderKey.self] = newValue }
    }

    var ownerPublicProfileRefresh: (@MainActor () async -> Void)? {
        get { self[OwnerPublicProfileRefreshKey.self] }
        set { self[OwnerPublicProfileRefreshKey.self] = newValue }
    }

    var publicProfileRepository: (any PublicProfileRepository)? {
        get { self[PublicProfileRepositoryKey.self] }
        set { self[PublicProfileRepositoryKey.self] = newValue }
    }
}
