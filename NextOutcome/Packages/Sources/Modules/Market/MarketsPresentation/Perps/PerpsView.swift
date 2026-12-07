import SwiftUI
import MarketsDomain
import DesignSystem

public struct PerpsView: View {
    private let fetchMarkets: () async throws -> [PerpetualMarket]
    private let fetchCandles: (Int, PerpetualChartRange) async throws -> [PerpetualCandle]
    private let fetchMarkHistory: ((Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint])?
    private let fetchSparkline: ((Int) async throws -> [PerpetualMarkPoint])?
    private let isRootActive: Bool
    private let isRootUncovered: Bool
    @Environment(\.perpetualStream) private var stream
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var characterField = PerpsCharacterFieldModel()
    @State private var browse = PerpetualBrowsePresentation()
    @State private var isPageVisible = false
    @AppStorage(PerpetualWatchlist.storageKey) private var savedAssetIDs = ""
    @State private var hasCatalogue = false
    @State private var previewEpoch = 0
    @State private var visiblePreviews: [String: Int] = [:]
    @State private var tab = BrowseTab.discover
    @State private var sort = PerpetualMarketSort.volume
    @State private var selectedCategories: Set<String> = []
    @State private var failed = false
    @State private var loading = false
    @State private var loadGeneration = UUID()
    @State private var carouselSelections: [String: Int] = [:]
    @ScaledMetric(relativeTo: .body) private var carouselHeight: CGFloat = 180

    private enum BrowseTab: String, CaseIterable {
        case discover = "Discover", assets = "All assets", watchlist = "Watchlist"
    }
    private struct PreviewRequest: Hashable {
        let instruments: [Int]
        let epoch: Int
    }

    public init(fetchMarkets: @escaping () async throws -> [PerpetualMarket],
                fetchCandles: @escaping (Int, PerpetualChartRange) async throws -> [PerpetualCandle],
                fetchMarkHistory: ((Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint])? = nil,
                fetchSparkline: ((Int) async throws -> [PerpetualMarkPoint])? = nil,
                isRootActive: Bool = true, isRootUncovered: Bool = true) {
        self.fetchMarkets = fetchMarkets; self.fetchCandles = fetchCandles
        self.fetchMarkHistory = fetchMarkHistory; self.fetchSparkline = fetchSparkline
        self.isRootActive = isRootActive; self.isRootUncovered = isRootUncovered
    }

    public var body: some View {
        ScrollViewReader { scroll in
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    PolymarketBrand().frame(maxWidth: .infinity).frame(height: 36)
                    tabs.padding(.horizontal, DSLayout.margin)
                }
                .background(DSColor.background)
                .accessibilityIdentifier("perps.header")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id("perps.top")
                        if showsDiscovery {
                            discoverWrapper
                        } else if hasCatalogue {
                            assetList
                        } else { catalogueState }
                    }
                    .padding(.horizontal, DSLayout.margin)
                    .padding(.bottom, DSLayout.margin)
                    .background(alignment: .topLeading) {
                        if showsDiscovery {
                            PerpsCharacterFieldView(model: characterField, eligibility: fieldEligibility)
                                .frame(height: CGFloat(PerpsCharacterFieldModel.Metrics.expandedHeight))
                                .padding(.horizontal, -DSLayout.margin)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
                .clipped()
                .scrollEdgeEffectHidden(true, for: .top)
                .scrollDismissesKeyboard(.interactively)
                .accessibilityIdentifier("root.scroll.perps")
                .owningRootScroll("perps.\(tab.rawValue).\(showsDiscovery ? "discover" : "list")")
                .rootRefreshable {
                    if eligibility.browseActive { await load(replacingInFlight: true) }
                }
                .onScrollPhaseChange { _, phase in
                    browse.setScrolling(phase == .tracking || phase == .interacting || phase == .decelerating)
                }
                .onChange(of: tab) { _, selected in
                    if selected == .watchlist { selectedCategories = []; sort = .volume }
                    scroll.scrollTo("perps.top", anchor: .top)
                }
            }
        }
        .background(DSColor.background)
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .autocorrectionDisabled()
        .task(id: eligibility.browseActive) { [active = eligibility.browseActive] in
            guard active, !Task.isCancelled else { return }
            await load(replacingInFlight: true)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                await load()
            }
        }
        .task(id: eligibility.browseActive) { [active = eligibility.browseActive] in
            guard active, !Task.isCancelled, let stream else { return }
            for await updates in stream.browseUpdates() {
                guard !Task.isCancelled, eligibility.browseActive else { return }
                browse.apply(updates)
            }
        }
        .task(id: previewRequest) { await loadPreviews(previewRequest) }
        .onAppear {
            let field = characterField
            browse.candidatesChanged = { [weak field] in field?.setCandidates($0) }
            isPageVisible = true
        }
        .onDisappear {
            isPageVisible = false; visiblePreviews.removeAll()
            browse.setScrolling(false); characterField.setPlaybackActive(false)
        }
        .onChange(of: eligibility.browseActive) { _, active in
            if !active {
                browse.setScrolling(false)
            }
        }
        .onChange(of: fieldEligibility.shouldAnimate) { _, active in
            if !active { characterField.setPlaybackActive(false) }
        }
    }

    private var showsDiscovery: Bool { tab == .discover }
    private var watchlist: Set<Int> { PerpetualWatchlist.ids(in: savedAssetIDs) }
    private var eligibility: PerpetualBrowsePolicy.Eligibility {
        .init(rootActive: isRootActive, rootUncovered: isRootUncovered, pageVisible: isPageVisible,
              sceneActive: scenePhase == .active, discover: showsDiscovery, searching: false)
    }
    private var fieldEligibility: PerpsCharacterFieldModel.Eligibility {
        .init(sceneActive: scenePhase == .active, selectedRoot: isRootActive,
              discover: tab == .discover, queryIsEmpty: true,
              pageVisible: isPageVisible, uncovered: isRootUncovered,
              reduceMotion: reduceMotion, voiceOver: voiceOver)
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(BrowseTab.allCases, id: \.self) { option in
                    Button { tab = option } label: {
                        Text(LocalizedStringKey(option.rawValue)).font(.subheadline.weight(.semibold))
                            .foregroundStyle(tab == option ? DSColor.textPrimary : DSColor.textSecondary)
                            .padding(.vertical, 13)
                            .overlay(alignment: .bottom) { if tab == option { Capsule().fill(DSColor.textPrimary).frame(height: 2) } }
                    }.buttonStyle(.plain)
                }
                ForEach([("Stocks", "equity"), ("Crypto", "crypto"), ("Indices", "index"), ("Commodities", "commodity")], id: \.0) { category in
                    Button { tab = .assets; selectedCategories = [category.1] } label: {
                        Text(LocalizedStringKey(category.0)).font(.subheadline.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
                    }.buttonStyle(.plain)
                }
            }
        }.overlay(alignment: .bottom) { Rectangle().fill(DSColor.separator).frame(height: 0.5) }
    }

    private var discoverWrapper: some View {
        VStack(alignment: .leading, spacing: 24) {
            discoveryHero
            if hasCatalogue {
                if failed { Text("Showing the last available quotes.").font(.caption).foregroundStyle(DSColor.textSecondary) }
                carousel("Featured", id: "featured", ids: browse.orders.featured)
                ranking(.gainers, ids: browse.orders.gainers)
                ranking(.losers, ids: browse.orders.losers)
                carousel("New listings", id: "new", ids: browse.orders.recent)
                Button("Browse all assets", systemImage: "arrow.right") {
                    selectedCategories = []; sort = .volume; tab = .assets
                }.font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .trailing)
            } else { catalogueState }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                guard fieldEligibility.shouldAnimate else { return }
                characterField.setPointer(.init(x: Double(point.x + DSLayout.margin), y: Double(point.y)))
            case .ended: characterField.setPointer(nil)
            }
        }
    }

    private var discoveryHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Trade stocks, crypto, indices, and commodities around the clock with up to 50x leverage.")
                .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(DSColor.textPrimary)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .accessibilityIdentifier("perps.discoveryHero")
    }

    @ViewBuilder private var catalogueState: some View {
        if failed {
            StateView(.error("Couldn’t load perpetual markets."))
            Button("Retry") { Task { await load() } }.buttonStyle(.glass)
        } else { StateView(.loading).frame(minHeight: 180) }
    }

    @ViewBuilder private func carousel(_ title: LocalizedStringKey, id: String, ids: [Int]) -> some View {
        let items = ids.compactMap { browse.instrument($0) }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title3.bold())
                MarketCarouselRail(items: items, height: carouselHeight, selection: Binding(
                    get: { carouselSelections[id] }, set: { carouselSelections[id] = $0 }
                ), preferredCardWidth: { min(222, max(180, $0 - 32)) }, spacing: 12,
                    usesCardChrome: false, leadingPlain: true) { item in
                    tile(item, style: .card, token: "\(id).\(item.id)")
                }.accessibilityIdentifier("perps.carousel.\(id)")
            }
        }
    }

    @ViewBuilder private func ranking(_ order: PerpetualMarketSort, ids: [Int]) -> some View {
        let leaders = ids.compactMap { browse.instrument($0) }
        if !leaders.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(LocalizedStringKey(order.rawValue)).font(.title3.bold())
                    Spacer()
                    Button("View all") { selectedCategories = []; sort = order; tab = .assets }
                        .font(.subheadline.weight(.semibold))
                }
                VStack(spacing: 2) {
                    ForEach(leaders) { item in tile(item, style: .ranking, token: "\(order.rawValue).\(item.id)") }
                }
            }
        }
    }

    private var assetList: some View {
        let visible = (browse.orders.sorted[sort] ?? []).compactMap { browse.instrument($0) }.filter {
            (tab != .watchlist || watchlist.contains($0.id))
                && (selectedCategories.isEmpty || selectedCategories.contains($0.identity.category))
        }
        return LazyVStack(alignment: .leading, spacing: 14) {
            controls
            if failed { Text("Showing the last available quotes.").font(.caption).foregroundStyle(DSColor.textSecondary) }
            if visible.isEmpty {
                Text(LocalizedStringKey(tab == .watchlist && watchlist.isEmpty ? "No saved contracts" : "No contracts found"))
                    .font(.subheadline).foregroundStyle(DSColor.textSecondary).padding(.vertical, 24)
                if !selectedCategories.isEmpty { Button("Clear filters") { selectedCategories = []; sort = .volume }.buttonStyle(.glass) }
                if tab == .watchlist { Button("Browse all assets") { tab = .assets; selectedCategories = [] }.buttonStyle(.glass) }
            } else {
                ForEach(visible) { item in tile(item, style: .list, token: "list.\(item.id)") }
            }
        }
    }

    private func tile(_ item: PerpetualInstrumentPresentation, style: PerpetualBrowseTileStyle, token: String) -> some View {
        PerpetualBrowseTile(instrument: item, style: style, previewActive: eligibility.previewActive,
            visibilityChanged: { visible in
                if visible {
                    if visiblePreviews[token] != item.id { visiblePreviews[token] = item.id }
                } else if visiblePreviews[token] != nil { visiblePreviews.removeValue(forKey: token) }
            }, destination: {
                PerpetualDetailView(initial: item.market, fetchCandles: fetchCandles, fetchMarkHistory: fetchMarkHistory,
                                    relatedMarkets: browse.currentMarkets.filter { $0.id != item.id })
                    .toolbar(.visible, for: .navigationBar)
            })
    }

    private var controls: some View {
        let categories = Set(browse.instruments.map { $0.identity.category }).sorted()
        return FilterControlRow {
            FilterDropdown("Sort", options: PerpetualMarketSort.allCases.map { .init(id: $0, title: $0.listTitle, systemImage: "arrow.up.arrow.down") }, selected: [sort]) { sort = $0 }
            CheckboxFilters("Category", items: categories.map { .init(id: $0, title: categoryTitle($0), symbol: categorySymbol($0)) }, selected: selectedCategories) { id in
                if selectedCategories.contains(id) { selectedCategories.remove(id) } else { selectedCategories.insert(id) }
            }
        }
    }

    private var previewRequest: PreviewRequest {
        guard eligibility.previewActive else { return .init(instruments: [], epoch: previewEpoch) }
        return .init(instruments: Set(visiblePreviews.values).sorted(), epoch: previewEpoch)
    }

    private func loadPreviews(_ request: PreviewRequest) async {
        guard eligibility.previewActive, let fetchSparkline else { return }
        let needed = request.instruments.filter { browse.instrument($0)?.previewEpoch != request.epoch }
        // Actual viewport-visible Discover tiles only; at most four recovery requests concurrently.
        for offset in stride(from: 0, to: needed.count, by: 4) {
            guard !Task.isCancelled, eligibility.previewActive else { return }
            let ids = needed.dropFirst(offset).prefix(4)
            await withTaskGroup(of: (Int, [PerpetualMarkPoint]?).self) { group in
                for id in ids { group.addTask { @MainActor in (id, try? await fetchSparkline(id)) } }
                for await (id, points) in group {
                    guard !Task.isCancelled, eligibility.previewActive, request.epoch == previewEpoch else { return }
                    if let points { browse.instrument(id)?.cachePreview(points, epoch: request.epoch) }
                }
            }
        }
    }

    private func load(replacingInFlight: Bool = false) async {
        guard !Task.isCancelled, eligibility.browseActive, replacingInFlight || !loading else { return }
        let generation = UUID(); loadGeneration = generation; loading = true
        defer { if loadGeneration == generation { loading = false } }
        do {
            let result = try await fetchMarkets()
            guard !Task.isCancelled, eligibility.browseActive, generation == loadGeneration else { return }
            browse.replaceCatalogue(result)
            hasCatalogue = true; previewEpoch = Int(Date().timeIntervalSince1970 / 900); failed = false
        } catch {
            if !Task.isCancelled, eligibility.browseActive, generation == loadGeneration { failed = true }
        }
    }

    private func categoryTitle(_ category: String) -> String {
        switch category { case "equity": "Stocks"; case "index": "Indices"; case "commodity": "Commodities"; default: category.capitalized }
    }
    private func categorySymbol(_ category: String) -> String {
        switch category { case "crypto": "bitcoinsign.circle"; case "equity": "building.2"; case "index": "chart.bar.xaxis"; case "commodity": "leaf"; default: "chart.line.uptrend.xyaxis" }
    }
}

private enum PerpetualBrowseTileStyle { case card, ranking, list }

/// Leaf observation boundary: only this instrument's display values/preview change.
private struct PerpetualBrowseTile<Destination: View>: View {
    let instrument: PerpetualInstrumentPresentation
    let style: PerpetualBrowseTileStyle
    let previewActive: Bool
    let visibilityChanged: (Bool) -> Void
    @ViewBuilder let destination: () -> Destination
    @Environment(\.colorScheme) private var colorScheme
    @State private var viewportVisible = false
    @AppStorage(PerpetualWatchlist.storageKey) private var savedAssetIDs = ""

    private var hasPreview: Bool { style != .list }
    private var tint: Color {
        switch instrument.values.direction { case 1: DSColor.positive; case -1: DSColor.negative; default: DSColor.textSecondary }
    }

    var body: some View {
        Group {
            if style == .card {
                link { card }.overlay(alignment: .topTrailing) { watchButton.padding(5) }
            } else {
                HStack(spacing: 8) {
                    link { row }
                    if style == .list { watchButton }
                }
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible in
            viewportVisible = visible
            visibilityChanged(visible && hasPreview && previewActive)
        }
        .onChange(of: previewActive) { _, active in visibilityChanged(viewportVisible && hasPreview && active) }
        .onDisappear { visibilityChanged(false) }
    }

    private func link<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        NavigationLink { destination() } label: { label().foregroundStyle(DSColor.textPrimary) }
            .buttonStyle(.plain).accessibilityIdentifier("perps.asset.\(instrument.id)")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            assetLabel.frame(height: 32).padding(.trailing, 30)
            sparkline(fillsArea: true).frame(height: 60).padding(.horizontal, -16)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(instrument.values.price).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                Text(instrument.values.percent).font(.caption.bold()).foregroundStyle(tint).lineLimit(1)
                Spacer(minLength: 0)
                if let leverage = instrument.identity.maxLeverage, leverage > 0 {
                    Text("\(leverage)×").font(.caption2.bold()).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 3).background(DSColor.surfaceElevated, in: Capsule())
                }
            }.frame(height: 24, alignment: .top)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colorScheme == .dark ? DSColor.surface : Color.white, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(DSColor.separator, lineWidth: 1))
    }

    private var row: some View {
        ViewThatFits(in: .horizontal) {
            if hasPreview {
                HStack(spacing: 10) {
                    assetLabel.frame(minWidth: 90, maxWidth: .infinity, alignment: .leading)
                    sparkline(fillsArea: false).frame(width: 72, height: 32)
                    priceColumn
                }
            }
            HStack(spacing: 10) { assetLabel; Spacer(minLength: 0); priceColumn }
        }.frame(minHeight: 60).contentShape(Rectangle())
    }

    private var assetLabel: some View {
        HStack(spacing: 8) {
            PerpetualAssetIcon(instrumentID: instrument.id, symbol: instrument.identity.symbol,
                lightURL: instrument.identity.logoLightURL, darkURL: instrument.identity.logoDarkURL, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(instrument.identity.ticker).font(.subheadline.bold()).lineLimit(1)
                Text(instrument.identity.name).font(.caption).foregroundStyle(DSColor.textSecondary).lineLimit(1)
            }
        }
    }
    private var priceColumn: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(instrument.values.price).font(.subheadline.weight(.semibold))
            Text(instrument.values.change).font(.caption).foregroundStyle(tint)
        }.monospacedDigit().lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
    private func sparkline(fillsArea: Bool) -> some View {
        PerpetualSparkline(preview: instrument.preview, tint: tint, fillsArea: fillsArea,
            contextID: "perpetual-preview-\(instrument.id)", isActive: previewActive && viewportVisible)
    }
    private var watchButton: some View {
        let saved = PerpetualWatchlist.ids(in: savedAssetIDs).contains(instrument.id)
        return Button { savedAssetIDs = PerpetualWatchlist.toggled(instrument.id, in: savedAssetIDs) } label: {
            Image(systemName: saved ? "star.fill" : "star").font(.subheadline.weight(.semibold))
                .foregroundStyle(saved ? DSColor.categoryGold : DSColor.textSecondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(saved ? "Remove from watchlist" : "Add to watchlist")
    }
}

enum PerpetualWatchlist {
    static let storageKey = "perps.watchlist"
    static func ids(in value: String) -> Set<Int> { Set(value.split(separator: ",").compactMap { Int($0) }) }
    static func toggled(_ id: Int, in value: String) -> String {
        var saved = ids(in: value)
        if saved.remove(id) == nil { saved.insert(id) }
        return saved.sorted().map(String.init).joined(separator: ",")
    }
}
