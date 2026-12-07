import Foundation

/// Fetches recent executed trades for event- and condition-scoped consumers.
public struct FetchRecentTradesUseCase: Sendable {
    public enum QueryError: Error, Equatable, Sendable {
        case tooManyConditionIDs
        case tooManyAssetIDs
        case invalidConditionID
        case invalidLimit
    }

    public static let maximumConditionIDs = 20
    public static let maximumAssetIDs = 40
    public static let maximumLimit = 50

    private let repository: OrderbookRepository

    public init(repository: OrderbookRepository) {
        self.repository = repository
    }

    /// Fetches recent trades for an event, preserving the existing event-based API.
    public func execute(eventID: String, limit: Int = 10) async throws -> [RecentTrade] {
        let eventID = eventID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !eventID.isEmpty, limit > 0 else { return [] }
        return try await repository.recentTrades(eventID: eventID, limit: limit)
    }

    /// Fetches recent trades for at most 20 distinct conditions.
    public func execute(conditionIDs: [String], limit: Int = 50) async throws -> [RecentTrade] {
        try await execute(conditionIDs: conditionIDs, assetIDs: Optional<[String]>.none, limit: limit)
    }

    /// Fetches condition-scoped trades and validates any supplied outcome-token IDs.
    public func execute(
        conditionIDs: [String],
        assetIDs: [String],
        limit: Int = 50
    ) async throws -> [RecentTrade] {
        try await execute(conditionIDs: conditionIDs, assetIDs: Optional(assetIDs), limit: limit)
    }

    private func execute(
        conditionIDs: [String],
        assetIDs: [String]?,
        limit: Int
    ) async throws -> [RecentTrade] {
        let conditions = Self.uniqueIDs(conditionIDs, lowercased: true)
        guard conditions.count <= Self.maximumConditionIDs else { throw QueryError.tooManyConditionIDs }
        guard conditions.allSatisfy(Self.isSingleConditionID) else { throw QueryError.invalidConditionID }
        guard (0...Self.maximumLimit).contains(limit) else { throw QueryError.invalidLimit }
        guard !conditions.isEmpty, limit > 0 else { return [] }

        let assets = assetIDs.map { Self.uniqueIDs($0, lowercased: false) }
        if let assets, assets.count > Self.maximumAssetIDs { throw QueryError.tooManyAssetIDs }
        if let assets, assets.isEmpty { return [] }
        let trades = try await repository.recentTrades(conditionIDs: conditions, assetIDs: assets, limit: limit)
        return Array(trades.prefix(limit))
    }

    package static func isSingleConditionID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 66 && !value.contains(",")
    }

    package static func uniqueIDs(_ values: [String], lowercased: Bool) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let key = lowercased ? trimmed.lowercased() : trimmed
            guard seen.insert(key).inserted else { return nil }
            return key
        }
    }
}
