import Foundation

public struct PublicProfileIdentity: Sendable, Equatable {
    public let name: String?
    public let pseudonym: String?
    public let joinedAt: Date?
    public let bio: String?
    public let avatarURL: URL?
    public let isVerified: Bool

    public init(name: String? = nil, pseudonym: String? = nil, joinedAt: Date? = nil,
                bio: String? = nil, avatarURL: URL? = nil, isVerified: Bool = false) {
        self.name = name
        self.pseudonym = pseudonym
        self.joinedAt = joinedAt
        self.bio = bio
        self.avatarURL = avatarURL
        self.isVerified = isVerified
    }
}

public struct PublicProfilePosition: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let outcome: String?
    public let imageURL: URL?
    public let quantity: Decimal?
    public let currentValue: Decimal?
    public let unrealizedPnL: Decimal?
    public let lastActivity: Date?

    public init(id: String, title: String, outcome: String? = nil, imageURL: URL? = nil,
                quantity: Decimal? = nil, currentValue: Decimal? = nil,
                unrealizedPnL: Decimal? = nil, lastActivity: Date? = nil) {
        self.id = id
        self.title = title
        self.outcome = outcome
        self.imageURL = imageURL
        self.quantity = quantity
        self.currentValue = currentValue
        self.unrealizedPnL = unrealizedPnL
        self.lastActivity = lastActivity
    }
}

public enum PublicProfilePositionSort: Sendable, Hashable, CaseIterable {
    case mostRecent
    case largestReturn

    public func ordered(_ positions: [PublicProfilePosition]) -> [PublicProfilePosition] {
        positions.sorted { lhs, rhs in
            if self == .largestReturn, lhs.unrealizedPnL != rhs.unrealizedPnL {
                guard let left = lhs.unrealizedPnL else { return false }
                guard let right = rhs.unrealizedPnL else { return true }
                return left > right
            }
            return (lhs.lastActivity ?? .distantPast) > (rhs.lastActivity ?? .distantPast)
        }
    }
}

/// Only set a restricted state when the caller has an explicit access decision.
public enum PublicProfileAccess: Sendable, Hashable {
    case visible
    case hidden
    case blocked
}

public struct PublicProfilePositionsPage: Sendable, Equatable {
    public let positions: [PublicProfilePosition]
    public let nextCursor: String?

    public init(positions: [PublicProfilePosition], nextCursor: String? = nil) {
        self.positions = positions
        self.nextCursor = nextCursor
    }
}
