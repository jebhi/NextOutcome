import SwiftUI
import MarketsDomain
import OrderbookDomain
import OrderbookPresentation
import DesignSystem

/// Shared full-width chart and team/outcome legend used by market and event details.
struct MarketDetailProbabilityChart: View {
    let markets: [Market]
    let includesAllOutcomes: Bool
    var isDataSourceReady = true
    var refreshGeneration = 0
    var eventChartStrategy: EventProbabilityChartStrategy? = nil
    var eventID: String? = nil
    var showsCompactRangeRow = false

    private enum Scope: Hashable {
        case event(String)
        case markets([String])
    }

    private var scope: Scope {
        eventID.map(Scope.event) ?? .markets(markets.map(\.id).sorted())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LiveEventLegend(markets: markets, includesAllOutcomes: includesAllOutcomes, solidBadges: true)
                .padding(.horizontal, 20)
            LiveProbabilityChart(markets: markets, includesAllOutcomes: includesAllOutcomes,
                                 isDataSourceReady: isDataSourceReady,
                                 refreshGeneration: refreshGeneration,
                                 eventChartStrategy: eventChartStrategy, showsCompactRangeRow: showsCompactRangeRow)
        }
        .id(scope)
    }
}

/// Fixed historical snapshots and real, seeded live traces. Presentation interpolates
/// between confirmed quotes; only the viewport clock advances beyond the last quote.
struct LiveProbabilityChart: View {
    let markets: [Market]
    var includesAllOutcomes = false
    var isDataSourceReady = true
    var refreshGeneration = 0
    var eventChartStrategy: EventProbabilityChartStrategy? = nil
    var showsCompactRangeRow = false
    @State private var selection = ProbabilityHistorySelectionState()
    @State private var completedHistoryRequest: Request?
    @State private var historicalSnapshot = ProbabilityHistorySnapshot()
    @State private var liveSeries: [String: PerpetualRealtimeSeries] = [:]
    @State private var liveAssets = Set<String>()
    @State private var seedFailures = Set<String>()
    @State private var completedLiveSeedRequest: LiveSeedRequest?
    @State private var liveContext: LiveRequest?
    @State private var clockPulse = Date()
    @State private var retry = 0
    @State private var chartWidth: CGFloat = 390
    @State private var inspecting = false
    @Environment(\.priceHistoryProvider) private var historyProvider
    @Environment(\.probabilityStream) private var stream
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var canRunLiveTasks: Bool { isDataSourceReady && isHomeFeedActive && scenePhase == .active }
    private var selections: [EventChartSelection.Entry] {
        Array(EventChartSelection.outcomes(for: markets, includesAllOutcomes: includesAllOutcomes).prefix(4))
    }
    private var plotAssets: [String] { selections.map(\.id) }
    // A catalogue refresh can reorder the legend without changing which histories we need.
    private var assets: [String] { plotAssets.sorted() }
    private var historyFinished: Bool { historicalSnapshot.matches(assets: assets, range: displayedRange) }
    private var failed: Bool { historyFinished && !historicalSnapshot.failedAssets.isEmpty }
    private struct Request: Hashable {
        let assets: [String]
        let range: ChartTimeRange
        let active: Bool
        let retry: Int
        let refreshGeneration: Int
        let selectionRevision: UInt64
    }
    private var request: Request {
        .init(assets: assets, range: selectedRange, active: canRunLiveTasks, retry: retry,
              refreshGeneration: refreshGeneration, selectionRevision: selection.requestRevision)
    }
    private var selectedRange: ChartTimeRange { selection.selectedRange }
    private var timeframeStrategy: EventProbabilityChartStrategy {
        eventChartStrategy ?? EventProbabilityChartStrategy(playsIntroAnimation: false)
    }
    private var displayedRange: ChartTimeRange {
        timeframeStrategy.retainsPreviousLineWhileLoading ? selection.displayedRange : selectedRange
    }
    // The request includes its generation, so returning to the same button can still be loading.
    private var waitingForSelectedRange: Bool {
        guard isHomeFeedActive, scenePhase == .active, !assets.isEmpty else { return false }
        guard isDataSourceReady else { return true }
        if selectedRange == .realtime { return completedLiveSeedRequest != liveSeedRequest }
        return completedHistoryRequest != request
    }
    private struct LiveRequest: Hashable { let assets: [String]; let active: Bool }
    private var liveRequest: LiveRequest {
        let ids = selections.filter { $0.market.isActive && !$0.market.isResolved }.map(\.id)
        return .init(assets: Array(Set(ids.filter { !$0.isEmpty })).sorted(), active: canRunLiveTasks)
    }
    private struct LiveSeedRequest: Hashable {
        let live: LiveRequest
        let retry: Int
        let refreshGeneration: Int
    }
    private var liveSeedRequest: LiveSeedRequest? {
        let live = liveRequest
        guard selectedRange == .realtime, live.active else { return nil }
        return .init(live: live, retry: retry, refreshGeneration: refreshGeneration)
    }
    private var currentLiveSeries: [String: PerpetualRealtimeSeries] {
        liveContext?.assets == liveRequest.assets ? liveSeries : [:]
    }
    private var availableRanges: [ChartTimeRange] {
        var historical = ChartTimeRange.historicalRanges
        if eventChartStrategy != nil, let hour = historical.firstIndex(of: .oneHour) {
            if showsCompactRangeRow { historical.append(.sixHour) }
            else { historical.insert(.sixHour, at: hour + 1) }
        }
        let hasLiveQuotes = liveContext?.assets == liveRequest.assets && !liveAssets.isEmpty
        return historical + (hasLiveQuotes || selectedRange == .realtime ? [.realtime] : [])
    }
    private var hasMovingFeed: Bool { currentLiveSeries.values.contains { $0.status(at: clockPulse) == .live } }
    private var chartHeight: CGFloat {
        min(258, max(238, chartWidth * 248 / 390))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            chartContent(at: displayedRange == .realtime ? clockPulse : Date())
            HStack(spacing: 8) {
                if (failed && !waitingForSelectedRange && selectedRange != .realtime) || (selectedRange == .realtime && !seedFailures.isEmpty) {
                    Button("Retry history") { retryHistory() }
                        .font(.system(size: 14, weight: .semibold))
                } else {
                    HStack(spacing: 5) {
                        PolymarketMark().fill(style: FillStyle(eoFill: true)).frame(width: 16, height: 20)
                        Text(verbatim: "Polymarket").font(.system(size: 16, weight: .semibold))
                    }.foregroundStyle(DSColor.textSecondary.opacity(0.22))
                }
                Spacer(minLength: 0)
                ScrollView(.horizontal) {
                    HStack(spacing: showsCompactRangeRow ? 0 : 8) {
                        ForEach(availableRanges, id: \.self) { option in
                            Button(option == .realtime ? "Live" : option.title) {
                                if eventChartStrategy != nil, option != selectedRange {
                                    AppHaptics.emit(.selection)
                                }
                                selection.select(option)
                                commitLiveIfReady()
                            }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(option == selectedRange ? DSColor.textPrimary : DSColor.textSecondary)
                                .padding(.horizontal, 5).frame(minHeight: 36)
                                .frame(minWidth: showsCompactRangeRow ? 31 : nil)
                                .accessibilityAddTraits(option == selectedRange ? .isSelected : [])
                        }
                    }.buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .scrollIndicators(.hidden)
                .frame(maxWidth: showsCompactRangeRow ? 128 : .infinity)
                .defaultScrollAnchor(.trailing, for: .alignment)
            }
            .padding(.horizontal, 20)
            .frame(height: 36)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chartWidth = $0 }
        .task(id: request) { [captured = request] in
            guard !Task.isCancelled, captured.active, captured.range != .realtime,
                  !captured.assets.isEmpty, completedHistoryRequest != captured else { return }
            var histories = await withTaskGroup(of: (String, [PerpetualMarkPoint]?).self) { group in
                for asset in captured.assets {
                    group.addTask { @MainActor in
                        guard let historyProvider else { return (asset, nil) }
                        do {
                            // Publish all curves together after their full history requests finish.
                            // A coarse lifetime response must not consume the one-shot chart intro.
                            let points = try await historyProvider(asset, captured.range.historyInterval)
                            guard !Task.isCancelled else { return (asset, nil) }
                            let end = Date()
                            let start = captured.range == .all ? Date.distantPast : end.addingTimeInterval(-captured.range.duration)
                            return (asset, ProbabilityHistoryProjection.normalized(points, start: start, end: end))
                        } catch { return (asset, nil) }
                    }
                }
                var results: [String: [PerpetualMarkPoint]] = [:]
                for await (asset, points) in group {
                    if let points { results[asset] = points }
                }
                return results
            }
            guard !Task.isCancelled, captured == request else { return }
            let hasFetchedRealData = histories.values.contains { !$0.isEmpty }
            let failedAssets = Set(captured.assets).subtracting(histories.keys)
            if historicalSnapshot.matches(assets: captured.assets, range: captured.range) {
                for asset in captured.assets {
                    // The lifetime of the same token cannot lose already confirmed history
                    // just because a refresh returns no rows.
                    if failedAssets.contains(asset) || (captured.range == .all && histories[asset]?.isEmpty == true),
                       let confirmed = historicalSnapshot.points[asset], !confirmed.isEmpty {
                        histories[asset] = confirmed
                    }
                }
            }
            let snapshot = ProbabilityHistorySnapshot(assets: captured.assets, range: captured.range,
                                                     points: histories, failedAssets: failedAssets)
            let refinesVisibleHistory = displayedRange == captured.range
                && historicalSnapshot.matches(assets: captured.assets, range: captured.range)
                && historicalSnapshot.points.values.contains { !$0.isEmpty }
                && historicalSnapshot.points != histories
            guard selection.commit(range: captured.range, requestRevision: captured.selectionRevision,
                                   hasRealData: hasFetchedRealData,
                                   resetsIntro: timeframeStrategy.resetsIntroWhenRangeChanges,
                                   refinesVisibleHistory: refinesVisibleHistory) else { return }
            historicalSnapshot = snapshot
            completedHistoryRequest = captured
        }
        .task(id: liveRequest) {
            let captured = liveRequest
            prepareLive(captured)
            guard captured.active, let stream else { disconnectAll(at: Date()); return }
            await withTaskGroup(of: Void.self) { group in
                for asset in captured.assets {
                    group.addTask { @MainActor in
                        for await event in stream.liveUpdates(assetID: asset) {
                            guard !Task.isCancelled, captured == liveRequest else { return }
                            switch event {
                            case .quote(let point):
                                guard point.price >= 0, point.price <= 1 else { continue }
                                liveAssets.insert(asset)
                                liveSeries[asset]?.append(.init(date: point.date, price: NSDecimalNumber(decimal: point.price).doubleValue), receivedAt: Date())
                                commitLiveIfReady()
                            case .connection(let state):
                                if state != .live { liveSeries[asset]?.disconnected(at: Date()) }
                            }
                        }
                        if !Task.isCancelled, captured == liveRequest { liveSeries[asset]?.disconnected(at: Date()) }
                    }
                }
                await group.waitForAll()
            }
        }
        .task(id: liveSeedRequest) { [captured = liveSeedRequest] in
            // The five-minute trace has its own seed. Fetch it only when Live is selected.
            guard !Task.isCancelled, let captured, captured == liveSeedRequest,
                  completedLiveSeedRequest != captured else { return }
            prepareLive(captured.live)
            seedFailures.removeAll()
            await withTaskGroup(of: Void.self) { group in
                for asset in captured.live.assets {
                    group.addTask { @MainActor in
                        do {
                            guard let historyProvider else { throw HistoryFailure.unavailable }
                            let history = try await historyProvider(asset, .oneHour)
                            guard !Task.isCancelled, captured == liveSeedRequest else { return }
                            let end = Date()
                            let real = ProbabilityHistoryProjection.normalized(history, start: end.addingTimeInterval(-300), end: end)
                            liveSeries[asset]?.seed(real, end: end)
                            commitLiveIfReady()
                        } catch {
                            guard !Task.isCancelled, captured == liveSeedRequest else { return }
                            seedFailures.insert(asset)
                        }
                    }
                }
                await group.waitForAll()
            }
            guard !Task.isCancelled, captured == liveSeedRequest else { return }
            completedLiveSeedRequest = captured
            commitLiveIfReady()
        }
        .task(id: displayedRange == .realtime && canRunLiveTasks) {
            guard displayedRange == .realtime, canRunLiveTasks else { return }
            while !Task.isCancelled {
                clockPulse = Date()
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }
    }
    private enum HistoryFailure: Error { case unavailable }
    private func commitLiveIfReady() {
        guard selectedRange == .realtime, selection.displayedRange != .realtime else { return }
        let hasRealData = currentLiveSeries.values.contains { !$0.points.isEmpty }
        guard hasRealData || (liveSeedRequest != nil && completedLiveSeedRequest == liveSeedRequest) else { return }
        _ = selection.commit(range: .realtime, requestRevision: selection.requestRevision,
                             hasRealData: hasRealData, resetsIntro: timeframeStrategy.resetsIntroWhenRangeChanges)
    }
    private func retryHistory() {
        selection.invalidateCurrentRequest()
        retry += 1
    }
    private func prepareLive(_ captured: LiveRequest) {
        guard liveContext != captured else { return }
        let changedAssets = liveContext?.assets != captured.assets
        liveContext = captured
        if changedAssets {
            liveSeries = Dictionary(uniqueKeysWithValues: captured.assets.map {
                ($0, PerpetualRealtimeSeries(duration: 300, staleAfter: 15, allowsZero: true, preservesWindowPredecessor: true))
            })
            liveAssets = []
            seedFailures = []
            completedLiveSeedRequest = nil
        }
        if !captured.active { disconnectAll(at: Date()) }
    }
    private func disconnectAll(at now: Date) { for asset in liveSeries.keys { liveSeries[asset]?.disconnected(at: now) } }
    private func chartHistories(at now: Date) -> [String: [PerpetualMarkPoint]] {
        var recent = currentLiveSeries.mapValues(\.points)
        if displayedRange == .realtime { return recent }
        if eventChartStrategy != nil, displayedRange == .all {
            // Recent ticks can extend an existing historical curve. An empty or
            // single-point series still has too little history to draw an All curve.
            recent = recent.filter { asset, _ in
                (historicalSnapshot.points[asset]?.count ?? 0) >= 2
            }
        }
        // Live ticks can extend a confirmed history after its first response arrives.
        return historicalSnapshot.chartHistories(assets: assets, range: displayedRange,
                                                 recent: recent, end: now)
    }
    @ViewBuilder private func chartContent(at now: Date) -> some View {
        let history = chartHistories(at: now)
        let hasPoints = history.values.contains { !$0.isEmpty }
        let showsLoadingHint = waitingForSelectedRange && timeframeStrategy.showsWaitingHint
        // Keep the native surface and its intro state alive through empty/error responses.
        ZStack {
            probabilityChart(history, now: now)
                .accessibilityHidden(!hasPoints)
            if !showsLoadingHint && !hasPoints {
                emptyHistoryView
            }
        }
        .frame(height: chartHeight)
        .overlay(alignment: .topTrailing) {
            ZStack {
                if showsLoadingHint {
                    loadingHint.transition(reduceMotion ? .identity : .opacity)
                }
            }
            .padding(8)
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsLoadingHint)
        }
        .overlay {
            let scope = EventChartSelection.BuyTradeScope(selections)
            if !scope.assetIDs.isEmpty {
                MarketBuyTradeOverlay(assetIDs: scope.assetIDs,
                                      contextID: "probability-buys:" + scope.assetIDs.joined(separator: ","),
                                      isActive: canRunLiveTasks && hasPoints && !inspecting, conditionIDs: scope.conditionIDs)
            }
        }
    }
    @ViewBuilder private var loadingHint: some View {
        if reduceMotion {
            Text("Loading").font(.caption).foregroundStyle(DSColor.textSecondary)
        } else {
            ProgressView().controlSize(.small).accessibilityLabel(Text("Loading"))
        }
    }

    private var emptyHistoryMessage: LocalizedStringKey {
        if failed || (displayedRange == .realtime && !seedFailures.isEmpty) { return "Chart unavailable" }
        if assets.isEmpty || historyFinished { return "No price history" }
        return "Waiting for price data"
    }

    private var emptyHistoryView: some View {
        VStack(spacing: 8) {
            Text(emptyHistoryMessage)
                .foregroundStyle(DSColor.textSecondary)
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }
    private func probabilityChart(_ history: [String: [PerpetualMarkPoint]], now: Date) -> some View {
        let source = plotAssets.map { asset in
            RealtimeChartSeries(id: asset, name: assetName(asset), samples: (history[asset] ?? []).map {
                .init(timestamp: $0.date.timeIntervalSince1970, value: $0.price)
            })
        }
        let dates = history.values.flatMap { $0.map(\.date) }
        let clock = displayedRange == .realtime
            ? currentLiveSeries.values.map { $0.clockTime(at: now) }.max() ?? dates.max() ?? now
            : dates.max() ?? now
        let domain = xDomain(history, now: now)
        var configuration = RealtimeChartConfiguration.probabilityDetail(
            window: displayedRange == .realtime ? .rolling(duration: 300)
                : .fixed(start: domain.lowerBound.timeIntervalSince1970, end: domain.upperBound.timeIntervalSince1970),
            isLive: displayedRange == .realtime && hasMovingFeed)
        // Leave the one-shot stroke intro to the native renderer once history is drawable.
        configuration.playsIntroAnimation = timeframeStrategy.playsIntroAnimation && displayedRange != .realtime
        if selection.introReplayRevision > 0 { configuration.introReplayRevision = selection.introReplayRevision }
        if selection.dataRevision > 0 {
            configuration.dataUpdateAnimation = RealtimeChartDataUpdateAnimation(
                revision: selection.dataRevision, duration: timeframeStrategy.selectionAnimationDuration)
        }
        return RealtimeLineChart(series: source, configuration: configuration,
                                 contextID: "probability:\(assets.joined(separator: ",")):\(displayedRange):\(configuration.presentation)",
                                 time: clock.timeIntervalSince1970, isActive: canRunLiveTasks,
                                 colors: Dictionary(uniqueKeysWithValues: plotAssets.map { ($0, color(for: $0)) }),
                                 accessibilityIdentifier: displayedRange == .realtime ? "probability.realtimeChart" : "probability.historyChart",
                                 axisValueFormatter: { value, _ in PredictionProbabilityQuote(value).percentText },
                                 tooltipValueFormatter: { value in PredictionProbabilityQuote(value).percentText },
                                 onInspectionChanged: { inspecting = $0 != nil },
                                 inspectionNumberFormat: .probability,
                                 playsInspectionHaptics: true)
    }
    private func color(for asset: String) -> Color {
        Self.seriesColor(plotAssets.firstIndex(of: asset) ?? 0)
    }
    private func assetName(_ asset: String) -> String {
        if let entry = selections.first(where: { $0.id == asset }) { return entry.title }
        guard let market = markets.first(where: { $0.outcomes.contains(where: { $0.id == asset }) }), let outcome = market.outcomes.first(where: { $0.id == asset }) else { return "Outcome" }
        if includesAllOutcomes { return outcome.title }
        return outcome.title == "Yes" || outcome.title == "No" ? (market.groupItemTitle ?? market.question) : outcome.title
    }
    private func xDomain(_ history: [String: [PerpetualMarkPoint]], now: Date) -> ClosedRange<Date> {
        if displayedRange == .realtime {
            let series = currentLiveSeries.values
            let confirmed = series.filter(\.hasLiveData)
            let candidates = confirmed.isEmpty ? series.filter { !$0.points.isEmpty } : confirmed
            if let reference = candidates.max(by: { $0.clockTime(at: now) < $1.clockTime(at: now) }) { return reference.viewport(at: now) }
        }
        if displayedRange != .all {
            let requestedStart = now.addingTimeInterval(-displayedRange.duration)
            let firstAvailablePoint = history.values.compactMap { points in
                points.first { $0.date >= requestedStart && $0.date <= now }?.date
            }.min()
            let earliestVisibleDate = firstAvailablePoint.map { min($0, now.addingTimeInterval(-60)) } ?? requestedStart
            return max(requestedStart, earliestVisibleDate)...now
        }
        let dates = history.values.flatMap { $0.map(\.date) }
        guard let first = dates.min(), let last = dates.max() else { return now.addingTimeInterval(-60)...now }
        let span = max(60, last.timeIntervalSince(first))
        return first...last.addingTimeInterval(span * 0.025)
    }
    static func seriesColor(_ index: Int) -> Color {
        switch index {
        case 0: DSColor.chartPrimary
        case 1: DSColor.chartSecondary
        case 2: DSColor.chartTertiary
        case 3: DSColor.chartQuaternary
        default: DSColor.textSecondary
        }
    }
}
