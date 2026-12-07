//
//  BreakingViewModel.swift
//  NextOutcome
//
//  Created by Sok Pich on 05/07/2026.
//

import Foundation
import Observation
import MarketsDomain
import SharedDomain

/// Drives the Breaking feed: loads the ranked 24h movers for the selected category pill and
/// exposes them through a `LoadState`. Switching pills re-queries scoped to that tag.
@MainActor
@Observable
public final class BreakingViewModel {
    /// The movers list wrapped in a load state.
    public private(set) var state: LoadState<[Mover]> = .idle
    /// The currently-selected category pill.
    public private(set) var category: BreakingCategory = .all
    public private(set) var selectedCategories: Set<BreakingCategory> = []
    public private(set) var hotMovers: [Mover] = []

    /// The use case that fetches the ranked movers.
    private let fetchMovers: FetchMoversUseCase
    private let fetchHotMovers: (@Sendable (String?) async throws -> [Mover])?

    /// Discards stale results when pills are switched rapidly: only the most recent load may
    /// write `state`.
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var hotLoadedAt: Date?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadingTagIDs: [String?]?

    /// Creates the view model.
    /// - Parameter fetchMovers: The use case that fetches the ranked movers.
    public init(fetchMovers: FetchMoversUseCase,
                fetchHotMovers: (@Sendable (String?) async throws -> [Mover])? = nil) {
        self.fetchMovers = fetchMovers
        self.fetchHotMovers = fetchHotMovers
    }

    /// Loads missing, failed, or stale movers. Prefetch and visible feeds share the same
    /// request, which can finish even if the initiating view leaves the hierarchy.
    public func loadIfNeeded() async {
        let hotIsFresh = fetchHotMovers == nil || hotLoadedAt.map { Date().timeIntervalSince($0) < 30 } == true
        if let loadedAt, Date().timeIntervalSince(loadedAt) < 30, hotIsFresh { return }
        await load()
    }

    /// Synchronously updates the selected category pill so SwiftUI animations capture the change immediately.
    @discardableResult
    public func setCategorySelection(_ category: BreakingCategory) -> Bool {
        guard category != self.category || (category == .all && !selectedCategories.isEmpty) else { return false }
        self.category = category
        selectedCategories = category == .all ? [] : Set([category])
        return true
    }

    /// Selects a category pill and reloads the movers scoped to it. No-op if unchanged.
    /// - Parameter category: The pill the user tapped.
    public func select(_ category: BreakingCategory) async {
        guard !Task.isCancelled else { return }
        guard setCategorySelection(category) else { return }
        await load()
    }

    public func toggleCategory(_ option: BreakingCategory) async {
        guard !Task.isCancelled else { return }
        if option == .all { selectedCategories = [] }
        else if selectedCategories.contains(option) { selectedCategories.remove(option) }
        else { selectedCategories.insert(option) }
        category = selectedCategories.count == 1 ? selectedCategories.first! : .all
        await load()
    }

    /// Reloads the movers for the current category (pull-to-refresh / retry).
    public func reload() async {
        await load()
    }

    /// Owns the finite request independently of whichever view starts or joins it.
    private func load() async {
        guard !Task.isCancelled else { return }
        let selections = selectedCategories.sorted { $0.rawValue < $1.rawValue }
        let tagIDs = selections.isEmpty ? [category.tagID] : selections.map(\.tagID)
        if let loadTask, loadingTagIDs == tagIDs {
            await loadTask.value
            return
        }
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        loadingTagIDs = tagIDs
        loadedAt = nil
        hotLoadedAt = nil
        let task = Task { await performLoad(tagIDs: tagIDs, generation: generation) }
        loadTask = task
        await task.value
    }

    /// Keeps the previous list visible while loading and rejects superseded categories.
    private func performLoad(tagIDs: [String?], generation: Int) async {
        guard generation == loadGeneration, !Task.isCancelled else { return }
        defer {
            if generation == loadGeneration {
                loadTask = nil
                loadingTagIDs = nil
                if case .loading = state { state = .idle }
            }
        }
        async let hot: Void = loadHotMovers(tagIDs: tagIDs, generation: generation)
        if case .loaded = state {
            // keep the current list on screen while the new category loads
        } else {
            state = .loading
        }
        do {
            var movers: [Mover] = []
            for tagID in tagIDs {
                movers += try await fetchMovers.execute(tagID: tagID)
                guard generation == loadGeneration, !Task.isCancelled else { return }
            }
            var seen = Set<String>()
            movers = movers.filter { seen.insert($0.id).inserted }.sorted {
                if $0.magnitude != $1.magnitude { return $0.magnitude > $1.magnitude }
                if $0.volume24h != $1.volume24h { return $0.volume24h > $1.volume24h }
                return $0.id < $1.id
            }
            state = movers.isEmpty ? .empty : .loaded(movers)
            loadedAt = Date()
        } catch {
            guard generation == loadGeneration, !Task.isCancelled,
                  !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            if case .loaded = state {
                // Preserve the website list while the independent hot refresh finishes.
            } else {
                state = .failed(message: "Couldn't load breaking movers. Pull to refresh.")
            }
        }
        await hot
    }

    private func loadHotMovers(tagIDs: [String?], generation: Int) async {
        guard let fetchHotMovers else { return }
        // Always load major-category Breaking hot movers (unfiltered), keeping them stable across sub-category taps.
        if !hotMovers.isEmpty, let hotLoadedAt, Date().timeIntervalSince(hotLoadedAt) < 30 { return }
        do {
            let movers = try await fetchHotMovers(nil)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            var seen = Set<String>()
            hotMovers = Array(movers.filter {
                $0.volume24h.isFinite && $0.volume24h > 0 && seen.insert($0.id).inserted
            }.sorted {
                $0.volume24h == $1.volume24h ? $0.id < $1.id : $0.volume24h > $1.volume24h
            }.prefix(6))
            hotLoadedAt = Date()
        } catch {
            // Keep the previous Gamma carousel when a refresh fails.
        }
    }
}
