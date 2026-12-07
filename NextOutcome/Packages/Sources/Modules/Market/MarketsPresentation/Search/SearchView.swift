//
//  SearchView.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//


import SwiftUI
import MarketsDomain
import DesignSystem

/// Global search combines prediction events with matching perpetual contracts.
public struct SearchView: View {
    /// The view model driving search.
    @State private var viewModel: SearchViewModel
    private let fetchPerpetualMarkets: (() async throws -> [PerpetualMarket])?
    private let fetchCandles: ((Int, PerpetualChartRange) async throws -> [PerpetualCandle])?
    private let fetchMarks: ((Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint])?
    @State private var perpetualMarkets: [PerpetualMarket] = []
    @State private var contractsLoaded = false
    @State private var contractsFailed = false
    @State private var contractsRetry = 0
    @State private var matchingContracts: [PerpetualMarket] = []
    @Environment(\.isHomeFeedActive) private var isRootActive
    @Environment(\.scenePhase) private var scenePhase
    private var canRunSearch: Bool { isRootActive && scenePhase == .active }
    private var hasQuery: Bool { !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private struct ContractsRequest: Hashable {
        let active: Bool
        let hasQuery: Bool
        let retry: Int
    }
    private var contractsRequest: ContractsRequest {
        .init(active: canRunSearch, hasQuery: hasQuery, retry: contractsRetry)
    }

    /// Creates the view.
    /// - Parameter viewModel: The search view model.
    public init(viewModel: SearchViewModel,
                fetchPerpetualMarkets: (() async throws -> [PerpetualMarket])? = nil,
                fetchCandles: ((Int, PerpetualChartRange) async throws -> [PerpetualCandle])? = nil,
                fetchMarks: ((Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint])? = nil) {
        self._viewModel = State(initialValue: viewModel)
        self.fetchPerpetualMarkets = fetchPerpetualMarkets
        self.fetchCandles = fetchCandles; self.fetchMarks = fetchMarks
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DSLayout.spacing) {
                contractResults
                content
            }
            .padding(.horizontal, DSLayout.margin)
            .padding(.vertical, DSLayout.spacing)
        }
            .scrollDismissesKeyboard(.interactively)
            .owningRootScroll("search.results")
            .accessibilityIdentifier("root.scroll.search")
            .background(DSColor.background)
            .navigationTitle("Search")
            .searchable(text: Binding(get: { viewModel.query }, set: { viewModel.queryChanged($0) }),
                        prompt: Text("Search markets"))
            .autocorrectionDisabled()
            .eventDetailDestination()
            .onChange(of: canRunSearch, initial: true) { _, active in
                viewModel.setActive(active)
            }
            .onAppear { viewModel.setActive(canRunSearch) }
            .onDisappear { viewModel.setActive(false) }
            .onChange(of: viewModel.query) { _, _ in updateMatchingContracts() }
            .task(id: contractsRequest) {
                guard contractsRequest.active, contractsRequest.hasQuery,
                      !contractsLoaded, let fetchPerpetualMarkets else { return }
                contractsFailed = false
                do {
                    let fetched = try await fetchPerpetualMarkets()
                    guard !Task.isCancelled else { return }
                    perpetualMarkets = fetched; contractsLoaded = true
                    updateMatchingContracts()
                } catch {
                    guard !Task.isCancelled else { return }
                    contractsFailed = true
                }
            }
    }

    private func updateMatchingContracts() {
        let query = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        matchingContracts = query.isEmpty ? [] : perpetualMarkets.filter { PerpetualAssetIdentity.matches($0.symbol, query: query) }
    }

    @ViewBuilder private var contractResults: some View {
        if !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let fetchCandles {
            if !matchingContracts.isEmpty {
                Text("Perps").font(.headline)
                ForEach(matchingContracts) { market in
                    NavigationLink {
                        PerpetualDetailView(initial: market, fetchCandles: fetchCandles, fetchMarkHistory: fetchMarks)
                    } label: {
                        HStack(spacing: 12) {
                            PerpetualAssetIcon(instrumentID: market.id, symbol: market.symbol,
                                lightURL: market.logoLightURL, darkURL: market.logoDarkURL, size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(PerpetualAssetIdentity.ticker(market.symbol)).font(.subheadline.bold())
                                Text(PerpetualAssetIdentity.name(market.symbol)).font(.caption).foregroundStyle(DSColor.textSecondary)
                            }
                            Spacer()
                            if let price = market.markPrice { Text(price, format: .currency(code: "USD")).font(.subheadline).monospacedDigit() }
                        }.foregroundStyle(DSColor.textPrimary).padding(.vertical, 8)
                    }.buttonStyle(.plain)
                }
            } else if contractsFailed {
                Button("Retry contract search") { contractsRetry += 1 }.buttonStyle(.glass)
            } else if !contractsLoaded { ProgressView("Searching contracts") }
        }
    }

    /// Switches on the view model's state to show the prompt, loading/empty/error states, or
    /// the results list.
    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle:
            prompt
        case .loading:
            StateView(.loading)
        case .empty:
            if matchingContracts.isEmpty { StateView(.empty) }
        case .failed(let message):
            StateView(.error(message))
        case .results(let events):
            results(events)
        }
    }

    /// The idle-state prompt shown before the user types a query.
    private var prompt: some View {
        VStack(spacing: DSLayout.spacing) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(DSColor.textSecondary)
            Text("Search Polymarket markets")
                .font(DSFont.subheadline)
                .foregroundStyle(DSColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .background(DSColor.background)
    }

    /// The scrolling list of matching event cards. Uses the same `HomeCard` the feed does,
    /// so a result looks identical to the card it came from.
    /// - Parameter events: The search results to show.
    private func results(_ events: [Event]) -> some View {
        ForEach(events) { event in
            HomeCard(event: event)
        }
    }
}
