//
//  SearchViewModel.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import Foundation
import Observation
import MarketsDomain

/// Drives the market search screen: debounces the user's typing, runs the search, and
/// exposes results/empty/error states.
@MainActor
@Observable
public final class SearchViewModel {
    /// What the search screen is currently showing.
    public enum State {
        /// No query yet.
        case idle
        /// A search is running.
        case loading
        /// Matching events.
        case results([Event])
        /// The query returned nothing.
        case empty
        /// The search failed, with a user-facing message.
        case failed(String)
    }

    /// The current query text.
    public private(set) var query: String = ""
    /// The current search state.
    public private(set) var state: State = .idle

    /// Use case that runs the event search.
    ///
    /// Events, not markets: Gamma's `/public-search` stopped returning a `markets` key
    /// entirely — it responds with `{events, pagination}` whatever `type` is passed — so
    /// decoding a markets envelope always threw and every search reported "Search failed".
    /// Events are what the endpoint actually serves, and they carry the id needed to push
    /// a detail screen.
    private var searchEvents: SearchEventsUseCase
    /// The in-flight debounced search task, cancelled when the query changes.
    private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var pendingTerm: String?

    /// Creates the view model.
    /// - Parameter searchEvents: The search use case.
    public init(searchEvents: SearchEventsUseCase) {
        self.searchEvents = searchEvents
    }

    /// Handles a query change from the search field: cancels any pending search, resets to
    /// idle on an empty query, and otherwise schedules a debounced search.
    /// - Parameter newValue: The new query text.
    public func queryChanged(_ newValue: String) {
        guard query != newValue else { return }
        query = newValue
        searchTask?.cancel()

        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { pendingTerm = nil; state = .idle; return }
        pendingTerm = trimmed
        if isActive { scheduleSearch(trimmed) }
    }

    /// Keep query/results while the tab is hidden, pausing unfinished network work.
    public func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        searchTask?.cancel()
        searchTask = nil
        if active, let pendingTerm { scheduleSearch(pendingTerm) }
    }

    private func scheduleSearch(_ term: String) {
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000) // 300ms debounce
            guard !Task.isCancelled else { return }
            await self?.performSearch(term)
        }
    }

    /// Runs the actual search for a term and updates `state`, ignoring the result if the
    /// task was cancelled by a newer keystroke.
    /// - Parameter term: The trimmed search term.
    private func performSearch(_ term: String) async {
        state = .loading
        do {
            let results = try await searchEvents.execute(query: term)
            guard !Task.isCancelled, isActive, query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
            state = results.isEmpty ? .empty : .results(results)
            pendingTerm = nil
        } catch {
            guard !Task.isCancelled, isActive, query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
            state = .failed("Search failed. Try again.")
            pendingTerm = nil
        }
    }
}
