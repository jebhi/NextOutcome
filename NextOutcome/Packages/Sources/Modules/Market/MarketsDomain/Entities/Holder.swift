//
//  Holder.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation

/// A top holder of a market's outcome token.
public struct Holder: Identifiable, Hashable, Sendable {
    /// One wallet may hold both outcome tokens. They must remain distinct rows.
    public var id: String { wallet.lowercased() + (tokenID.map { ":\($0)" } ?? "") }
    public let wallet: String
    public let tokenID: String?
    public let outcomeIndex: Int?
    /// The holder's display name.
    public let name: String
    /// The holder's avatar image, if any.
    public let profileImageURL: URL?
    /// Which outcome they hold.
    public let outcome: String
    /// How many shares they hold.
    public let shares: Decimal
    public let averagePrice: Decimal?
    public let currentValue: Decimal?
    public let totalPnL: Decimal?

    /// Creates a holder row.
    public init(id: String, name: String, profileImageURL: URL?, outcome: String, shares: Decimal, tokenID: String? = nil, outcomeIndex: Int? = nil,
                averagePrice: Decimal? = nil, currentValue: Decimal? = nil, totalPnL: Decimal? = nil) {
        self.wallet = id
        self.tokenID = tokenID; self.outcomeIndex = outcomeIndex
        self.name = name
        self.profileImageURL = profileImageURL
        self.outcome = outcome
        self.shares = shares
        self.averagePrice = averagePrice; self.currentValue = currentValue; self.totalPnL = totalPnL
    }
    /// Token identity takes priority over outcome_index, which is only a legacy fallback.
    public func labelled(with outcomes: [Outcome]) -> Holder? {
        guard !outcomes.isEmpty else { return self }
        let label: String
        if let tokenID {
            guard let match = outcomes.first(where: { $0.id == tokenID }) else { return nil }
            label = match.title
        } else if let outcomeIndex, outcomes.indices.contains(outcomeIndex) { label = outcomes[outcomeIndex].title }
        else { label = outcome }
        return .init(id: wallet, name: name, profileImageURL: profileImageURL, outcome: label, shares: shares, tokenID: tokenID,
            outcomeIndex: outcomeIndex, averagePrice: averagePrice, currentValue: currentValue, totalPnL: totalPnL)
    }
}
