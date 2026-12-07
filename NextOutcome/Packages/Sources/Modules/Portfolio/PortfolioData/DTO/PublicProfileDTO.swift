import Foundation
import PortfolioDomain

struct PublicProfileResponseDTO: Decodable {
    let profiles: [PublicProfileDTO]
}

struct PublicProfileDTO: Decodable {
    let address: String?
    let proxyWallet: String?
    let displayUsernamePublic: Bool?
    let name: String?
    let pseudonym: String?
    let createdAt: String?
    let bio: String?
    let profileImage: String?
    let profileImageOptimized: String?
    let verifiedBadge: Bool?

    var identity: PublicProfileIdentity {
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPseudonym = pseudonym?.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleName = displayUsernamePublic == false ? nil : trimmedName
        let image = [profileImageOptimized, profileImage]
            .compactMap { $0 }
            .compactMap(URL.init(string:))
            .first { $0.scheme?.lowercased() == "https" }
        let description = bio?.trimmingCharacters(in: .whitespacesAndNewlines)

        return PublicProfileIdentity(
            name: visibleName?.isEmpty == false ? visibleName : nil,
            pseudonym: trimmedPseudonym?.isEmpty == false ? trimmedPseudonym : nil,
            joinedAt: createdAt.flatMap(Self.date(from:)),
            bio: description?.isEmpty == false ? description : nil,
            avatarURL: image,
            isVerified: verifiedBadge ?? false
        )
    }

    private static func date(from value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct PublicProfilePositionsResponseDTO: Decodable {
    let data: [PublicProfilePositionDTO]
    let pagination: PublicProfilePaginationDTO
}

struct PublicProfilePaginationDTO: Decodable {
    let nextCursor: String?
}

struct PublicProfilePositionDTO: Decodable {
    let tokenId: String?
    let conditionId: String?
    let title: String?
    let outcome: String?
    let icon: String?
    let currentSize: Decimal?
    let currentValue: Decimal?
    let unrealizedPnl: Decimal?
    let lastEventAt: Int?

    enum CodingKeys: String, CodingKey {
        case tokenId, conditionId, title, outcome, icon
        case currentSize, currentValue, unrealizedPnl, lastEventAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tokenId = try? values.decode(String.self, forKey: .tokenId)
        conditionId = try? values.decode(String.self, forKey: .conditionId)
        title = try? values.decode(String.self, forKey: .title)
        outcome = try? values.decode(String.self, forKey: .outcome)
        icon = try? values.decode(String.self, forKey: .icon)
        currentSize = Self.decimal(values, .currentSize)
        currentValue = Self.decimal(values, .currentValue)
        unrealizedPnl = Self.decimal(values, .unrealizedPnl)
        if let integer = try? values.decode(Int.self, forKey: .lastEventAt) {
            lastEventAt = integer
        } else if let string = try? values.decode(String.self, forKey: .lastEventAt) {
            lastEventAt = Int(string)
        } else {
            lastEventAt = nil
        }
    }

    private static func decimal(
        _ values: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) -> Decimal? {
        if let number = try? values.decode(Decimal.self, forKey: key) { return number }
        if let string = try? values.decode(String.self, forKey: key) { return Decimal(string: string) }
        return nil
    }

    var position: PublicProfilePosition? {
        guard let title, !title.isEmpty else { return nil }
        let image = icon.flatMap(URL.init(string:)).flatMap {
            $0.scheme?.lowercased() == "https" ? $0 : nil
        }
        return PublicProfilePosition(
            id: tokenId ?? conditionId ?? title,
            title: title,
            outcome: outcome,
            imageURL: image,
            quantity: currentSize,
            currentValue: currentValue,
            unrealizedPnL: unrealizedPnl,
            lastActivity: lastEventAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }
}
