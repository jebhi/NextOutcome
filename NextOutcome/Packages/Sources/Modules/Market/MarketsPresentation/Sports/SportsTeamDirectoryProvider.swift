import SwiftUI
import MarketsDomain

/// One shared, coalesced lookup per league using Gamma's official /teams endpoint.
public struct SportsTeamDirectoryProvider: Sendable {
    private let cache: SportsTeamDirectoryCache
    public init(fetch: @escaping @Sendable (String) async throws -> [GameTeam], catalogue: @escaping @Sendable () async throws -> [SportLeague] = { [] }) {
        cache = SportsTeamDirectoryCache(fetch: fetch, catalogue: catalogue)
    }
    public func teams(league: String) async throws -> [GameTeam] { try await cache.teams(league: league) }
    public func teams(for event: Event, league: String? = nil) async throws -> [GameTeam] {
        if let league { return try await cache.teams(league: league) }
        let supplied = Set((event.initialResult?.teams ?? []).compactMap(\.league))
        if supplied.count == 1, let league = supplied.first { return try await cache.teams(league: league) }
        let tags = Set(event.tags.map(\.id))
        let matches = try await cache.catalogue().filter { tags.contains($0.primaryTagID) }
        guard matches.count == 1, let league = matches.first else { return [] }
        return try await cache.teams(league: league.id)
    }
}
private actor SportsTeamDirectoryCache {
    private let fetch: @Sendable (String) async throws -> [GameTeam]
    private let fetchCatalogue: @Sendable () async throws -> [SportLeague]
    private var leagues: [SportLeague]?
    private var leagueRequest: Task<[SportLeague], Error>?
    private var results: [String: [GameTeam]] = [:]
    private var requests: [String: Task<[GameTeam], Error>] = [:]
    init(fetch: @escaping @Sendable (String) async throws -> [GameTeam], catalogue: @escaping @Sendable () async throws -> [SportLeague]) {
        self.fetch = fetch; fetchCatalogue = catalogue
    }
    func catalogue() async throws -> [SportLeague] {
        if let leagues { return leagues }
        if let leagueRequest { return try await leagueRequest.value }
        let request = Task { try await fetchCatalogue() }
        leagueRequest = request
        do {
            let result = try await request.value
            leagueRequest = nil; leagues = result
            return result
        } catch { leagueRequest = nil; throw error }
    }
    func teams(league: String) async throws -> [GameTeam] {
        let key = league.lowercased()
        if let result = results[key] { return result }
        if let request = requests[key] { return try await request.value }
        let request = Task { try await fetch(key) }
        requests[key] = request
        do {
            let result = try await request.value
            requests[key] = nil; results[key] = result
            return result
        } catch { requests[key] = nil; throw error }
    }
}
private struct SportsTeamDirectoryKey: EnvironmentKey {
    static let defaultValue: SportsTeamDirectoryProvider? = nil
}
public extension EnvironmentValues {
    var sportsTeamDirectory: SportsTeamDirectoryProvider? {
        get { self[SportsTeamDirectoryKey.self] }
        set { self[SportsTeamDirectoryKey.self] = newValue }
    }
}
