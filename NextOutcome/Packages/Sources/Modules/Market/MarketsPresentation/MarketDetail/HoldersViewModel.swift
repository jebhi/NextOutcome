//
//  HoldersViewModel.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation
import MarketsDomain

@MainActor
@Observable
/// Drives the "top holders" section on market detail.
public final class HoldersViewModel {
    /// What the holders section is currently showing.
    public enum State {
        /// Loading holders.
        case loading
        /// Loaded holders.
        case loaded([Holder])
        /// No holders to show.
        case empty
        /// The load failed.
        case failed
    }

    /// The current section state.
    public private(set) var state: State = .loading

    /// The market condition whose holders to load.
    private let conditionId: String
    /// Use case that fetches holders.
    private let fetchHolders: FetchHoldersUseCase
    private var outcomes: [Outcome] = []
    private var isLoading = false
    public func setOutcomes(_ outcomes: [Outcome]) { self.outcomes = outcomes }

    /// Creates the view model.
    /// - Parameters:
    ///   - conditionId: The market condition to load holders for.
    ///   - fetchHolders: The holders use case.
    public init(conditionId: String, fetchHolders: FetchHoldersUseCase) {
        self.conditionId = conditionId
        self.fetchHolders = fetchHolders
    }

    /// Loads the top holders for the condition.
    public func load() async {
        guard !isLoading else { return }
        isLoading = true; defer { isLoading = false }
        guard !conditionId.isEmpty else { state = .failed; return }
        do {
            let holders = try await fetchHolders.execute(conditionId: conditionId, outcomes: outcomes)
            guard !Task.isCancelled else { return }
            state = holders.isEmpty ? .empty : .loaded(holders)
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed
        }
    }
}
