//
//  Market.swift
//  NextOutcome
//
//  Created by Sok Pich on 30/06/2026.
//

import Foundation
import SharedDomain

/// A single prediction market — one question with a set of tradeable outcomes. Several
/// markets can belong to one `Event` (e.g. a sports game's moneyline, spread, and totals).
public struct Market: Identifiable, Hashable {
    /// The market's unique id.
    public let id: String
    /// The condition id used for holders / CLOB lookups.
    public let conditionId: String   // for holders / CLOB lookups
    /// The market question (e.g. "Will X win?").
    public let question: String
    /// The market's URL slug.
    public let slug: String
    /// The parent event's web slug, since grouped markets are displayed on their event page.
    public private(set) var eventSlug: String?
    public private(set) var resolutionSource: String?

    public var shareURL: URL? {
        eventSlug.flatMap(Event.shareURL(for:)) ?? Event.shareURL(for: slug)
    }
    /// The tradeable outcomes (e.g. Yes/No, or team choices).
    public private(set) var outcomes: [Outcome]
    /// Total traded volume in dollars.
    public let volume: Decimal
    /// Available liquidity in dollars.
    public let liquidity: Decimal
    /// When the market closes, if known.
    public let endDate: Date?
    /// Whether the market has resolved.
    public let isResolved: Bool
    /// Tradeable per Gamma's `active` flag. `false` for undetermined placeholder outcomes
    /// (e.g. not-yet-qualified "Team AG" slots) that carry no prices and shouldn't be listed.
    public let isActive: Bool
    public let acceptingOrders: Bool?
    public var isOpenForTrading: Bool {
        isActive && !isResolved && acceptingOrders != false && resolutionStatus?.lowercased() != "resolved"
    }
    public let imageURL: URL?
    /// Candidate/participant thumbnail from Gamma, separate from the wide market artwork.
    public let iconURL: URL?
    /// Sports section hint from Gamma, e.g. "moneyline" / "spreads" / "totals". Absent for non-sports markets.
    public let sportsMarketType: String?
    /// Sports sub-label from Gamma, e.g. a team name or "Both Teams to Score". Absent for non-sports markets.
    public let groupItemTitle: String?
    public let line: Decimal?
    public let groupItemThreshold: String?
    public let eventStartTime: Date?
    public let cryptoMarketConfig: CryptoMarketConfiguration?
    public let resolutionStatus: String?
    /// Sports feed ID for this contract, including an individual esports map.
    public let gameID: String?
    /// Full resolution-criteria text from Gamma's per-market `description`, shown in the Rules expander.
    public let rules: String?

    /// Creates a market. Most callers are the mapping layer turning a DTO into this type.
    public init(
        id: String,
        conditionId: String = "",
        question: String,
        slug: String,
        outcomes: [Outcome],
        volume: Decimal,
        liquidity: Decimal,
        endDate: Date?,
        isResolved: Bool,
        isActive: Bool = true,
        imageURL: URL?,
        sportsMarketType: String? = nil,
        groupItemTitle: String? = nil,
        rules: String? = nil,
        eventSlug: String? = nil,
        resolutionSource: String? = nil,
        line: Decimal? = nil,
        groupItemThreshold: String? = nil,
        eventStartTime: Date? = nil,
        cryptoMarketConfig: CryptoMarketConfiguration? = nil,
        resolutionStatus: String? = nil,
        iconURL: URL? = nil,
        gameID: String? = nil,
        acceptingOrders: Bool? = nil
    ) {
        self.id = id
        self.conditionId = conditionId
        self.question = question
        self.slug = slug
        self.eventSlug = eventSlug
        self.resolutionSource = resolutionSource
        self.outcomes = outcomes
        self.volume = volume
        self.liquidity = liquidity
        self.endDate = endDate
        self.isResolved = isResolved
        self.isActive = isActive
        self.acceptingOrders = acceptingOrders
        self.imageURL = imageURL
        self.iconURL = iconURL
        self.gameID = gameID
        self.sportsMarketType = sportsMarketType
        self.groupItemTitle = groupItemTitle
        self.line = line.flatMap { $0.isNaN ? nil : $0 }
        self.groupItemThreshold = groupItemThreshold
        self.eventStartTime = eventStartTime
        self.cryptoMarketConfig = cryptoMarketConfig
        self.resolutionStatus = resolutionStatus
        self.rules = rules
    }
    /// A closed market is not necessarily resolved; only confirmed outcome metadata wins.
    public var confirmedWinningOutcome: Outcome? {
        let flagged = outcomes.filter { $0.isWinner == true }
        if flagged.count == 1 { return flagged[0] }
        guard isResolved, resolutionStatus?.lowercased() == "resolved" else { return nil }
        let winners = outcomes.filter { $0.price == 1 }
        return winners.count == 1 ? winners[0] : nil
    }

    /// The "Yes" outcome for a binary market, if present.
    public var yesOutcome: Outcome? {
        outcomes.first { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Yes") == .orderedSame }
    }
    /// The "No" outcome for a binary market, if present.
    public var noOutcome: Outcome? {
        outcomes.first { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("No") == .orderedSame }
    }

    /// The two sides of a binary market, in display order.
    ///
    /// Yes/No markets answer with their named outcomes whatever order Gamma listed them in.
    /// Sports and esports markets have no Yes/No at all — their outcomes are the two teams
    /// ("Eternal Fire Academy"/"Vitality Academy") or the two sides of a line
    /// ("Over"/"Under") — so those fall back to array order, which is the order Gamma prices
    /// them in. `nil` for anything that isn't two-sided.
    ///
    /// Prefer this over `yesOutcome`/`noOutcome` anywhere a market is rendered or traded:
    /// reading a team-named market through the Yes/No pair silently yields no price, which
    /// is how esports rows came to show neither a percentage nor a buy button.
    public var binaryOutcomes: (first: Outcome, second: Outcome)? {
        if let yes = yesOutcome, let no = noOutcome { return (yes, no) }
        guard outcomes.count == 2 else { return nil }
        return (outcomes[0], outcomes[1])
    }

    /// The outcome a single "chance" figure should quote — the Yes side, or the first side
    /// of a two-sided market that has no Yes.
    public var primaryOutcome: Outcome? { binaryOutcomes?.first ?? yesOutcome }
}

extension Market {
    public func contextualized(eventSlug: String, resolutionSource: String? = nil) -> Self {
        var copy = self
        if copy.eventSlug?.isEmpty != false { copy.eventSlug = eventSlug }
        if copy.resolutionSource?.isEmpty != false { copy.resolutionSource = resolutionSource }
        return copy
    }

    public func repriced(_ prices: [String: Decimal]) -> Self {
        var copy = self
        guard !isResolved else { return self }
        copy.outcomes = outcomes.map { outcome in
            guard let price = prices[outcome.id], price >= 0, price <= 1 else { return outcome }
            return Outcome(id: outcome.id, title: outcome.title, price: price, isWinner: outcome.isWinner)
        }
        return copy
    }
}
