//
//  HolderDTO.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation

/// Current Data API /v2/holders returns an envelope, with one group per token_id.
struct HoldersResponseDTO: Decodable {
    let data: [HolderGroupDTO]
    let pagination: HolderPaginationDTO?
}
struct HolderPaginationDTO: Decodable { let hasMore: Bool }
struct HolderGroupDTO: Decodable {
    let tokenId: String?
    let token: String?
    /// The holders belonging to one outcome token.
    let holders: [HolderDTO]
}

/// One holder row within a group.
struct HolderDTO: Decodable {
    let tokenId: String?
    let displayUsernamePublic: Bool?
    let profileImageOptimized: String?
    let avgPrice: Decimal?
    let currentValue: Decimal?
    let totalPnl: Decimal?
    /// The holder's proxy wallet address.
    let proxyWallet: String?
    /// The holder's display name, if any.
    let name: String?
    /// A generated pseudonym, used when `name` is absent.
    let pseudonym: String?
    /// The holder's avatar URL string.
    let profileImage: String?
    /// Which outcome index they hold.
    let outcomeIndex: Int?
    /// The holding size (from `amount`, falling back to `shares`).
    let amount: Decimal

    /// JSON keys, including the alternate `shares` amount key.
    enum CodingKeys: String, CodingKey {
        case proxyWallet, name, pseudonym, profileImage, outcomeIndex
        case amount, shares
        case tokenId, displayUsernamePublic, profileImageOptimized, avgPrice, currentValue, totalPnl
    }

    /// Tolerant decoder resolving the amount from `amount` or `shares`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tokenId = try? c.decode(String.self, forKey: .tokenId)
        displayUsernamePublic = try? c.decode(Bool.self, forKey: .displayUsernamePublic)
        profileImageOptimized = try? c.decode(String.self, forKey: .profileImageOptimized)
        avgPrice = Self.decimal(c, .avgPrice)
        currentValue = Self.decimal(c, .currentValue)
        totalPnl = Self.decimal(c, .totalPnl)
        proxyWallet = try? c.decode(String.self, forKey: .proxyWallet)
        name = try? c.decode(String.self, forKey: .name)
        pseudonym = try? c.decode(String.self, forKey: .pseudonym)
        profileImage = try? c.decode(String.self, forKey: .profileImage)
        outcomeIndex = try? c.decode(Int.self, forKey: .outcomeIndex)
        amount = Self.decimal(c, .amount) ?? Self.decimal(c, .shares) ?? 0
    }
    private static func decimal(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Decimal? {
        if let value = try? c.decode(String.self, forKey: key) { return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) }
        return try? c.decode(Decimal.self, forKey: key)
    }
}
