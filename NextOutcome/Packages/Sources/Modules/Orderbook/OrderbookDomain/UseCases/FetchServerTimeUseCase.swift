//
//  FetchServerTimeUseCase.swift
//  NextOutcome
//

import Foundation

/// Fetches the authoritative server time once, so the countdown can anchor to it and
/// tick forward using a local monotonic offset instead of refetching every second.
public struct FetchServerTimeUseCase: Sendable {
    /// The data source that provides authoritative server time.
    private let repository: OrderbookRepository

    /// Creates the use case.
    /// - Parameter repository: The order book repository to fetch from.
    public init(repository: OrderbookRepository) {
        self.repository = repository
    }

    /// Fetches the current server time.
    /// - Returns: The server's clock as a `Date`.
    /// - Throws: A networking error if the fetch fails.
    public func execute() async throws -> Date {
        try await repository.serverTime()
    }
}
