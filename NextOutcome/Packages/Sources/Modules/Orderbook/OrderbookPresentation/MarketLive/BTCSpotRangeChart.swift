import SwiftUI
import Charts
import OrderbookDomain
import DesignSystem

struct BTCSpotRangeChart: View {
    let model: BTCLiveViewModel

    var body: some View {
        SpotRangeChartContent(model: model)
            .id("\(model.assetID):\(model.windowStart.timeIntervalSince1970):\(model.windowEnd.timeIntervalSince1970)")
    }
}

private struct SpotRangeChartContent: View {
    let model: BTCLiveViewModel
    @State private var priceRange: CryptoChartRange
    @State private var probabilityRange: CryptoChartRange = .all
    @State private var selectionRevision: UInt64 = 0

    init(model: BTCLiveViewModel) {
        self.model = model
        self._priceRange = State(initialValue: .realtime)
    }
    private var range: CryptoChartRange {
        get { model.chartMode == .chance ? probabilityRange : priceRange }
        nonmutating set {
            guard newValue != range else {
                if loadIssue?.request == request { selectionRevision &+= 1 }
                return
            }
            selectionRevision &+= 1
            if model.chartMode == .chance { probabilityRange = newValue }
            else { priceRange = newValue }
        }
    }
    @State private var snapshots: [BTCLiveViewModel.ChartMode: Snapshot] = [:]
    @State private var loadIssue: LoadIssue?
    @State private var liveChancePoints: [PriceHistoryPoint] = []
    @State private var hasLiveChance = false
    @State private var liveAssetID: String?
    @State private var selectedHistoryTime: Date?
    @State private var inspectingProbability = false
    @State private var inspectingPrice = false
    @State private var showsChartData = false
    @Environment(\.probabilityStream) private var probabilityStream
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    private var canRunLiveTasks: Bool { isHomeFeedActive && scenePhase == .active }
    private var isInspectingChart: Bool {
        inspectingPrice || inspectingProbability || selectedHistoryTime != nil
    }
    private var buyOverlayContextID: String {
        let assets = model.tradeAssetIDs.sorted().joined(separator: ",")
        return "crypto-market-buys:\(model.conditionID ?? "ws-only"):\(model.eventID):\(model.windowStart.timeIntervalSince1970):\(assets)"
    }

    private struct Request: Hashable {
        let asset: String
        let range: CryptoChartRange
        let representation: BTCLiveViewModel.ChartMode
        let active: Bool
        let revision: UInt64
        let liveDataReady: Bool
    }
    private struct Snapshot {
        let request: Request
        var candles: [Candle] = []
        var probabilities: [PriceHistoryPoint] = []
        var samples: [RealtimeChartSample] = []
        var animation: RealtimeChartDataUpdateAnimation?
    }
    private struct LoadIssue {
        let request: Request
        let message: LocalizedStringKey
    }
    private var currentSnapshot: Snapshot? {
        snapshots[model.chartMode]
    }
    private var displayedRange: CryptoChartRange { currentSnapshot?.request.range ?? range }
    private var request: Request {
        let ready: Bool
        if range.isHistory {
            ready = false
        } else {
            switch model.chartMode {
            case .chance: ready = liveAssetID == model.assetID && !liveChancePoints.isEmpty
            case .price:
                ready = model.displayedSpotPoints.last(where: {
                    $0.date.timeIntervalSince1970.isFinite && !$0.price.isNaN && $0.price > 0
                }) != nil
            case .candles: ready = !liveCandles(for: range).isEmpty
            }
        }
        return .init(asset: model.assetID, range: range, representation: model.chartMode, active: canRunLiveTasks,
                     revision: selectionRevision, liveDataReady: ready)
    }
    private struct LiveRequest: Hashable { let asset: String; let active: Bool }
    private var liveRequest: LiveRequest { .init(asset: model.assetID, active: canRunLiveTasks && !model.hasWindowClosed) }
    private var availableRanges: [CryptoChartRange] {
        if model.chartMode == .chance { return [.all, .oneHour, .oneDay, .oneWeek, .oneMonth] + (hasLiveChance || range == .realtime ? [.realtime] : []) }
        return [.realtime, .window, .oneHour, .oneDay]
    }
    var body: some View {
        let captured = request
        return VStack(alignment: .leading, spacing: 16) {
            if !displayedRange.isHistory && model.chartMode == .price && model.isSpotPriceStale {
                Label("Waiting for live prices", systemImage: "clock")
                    .font(.caption).foregroundStyle(DSColor.textSecondary)
            }
            sizedPlot
                .overlay(alignment: .bottomLeading) {
                    CryptoTradeFlurryOverlay(model: model,
                                             contextID: buyOverlayContextID,
                                             active: canRunLiveTasks && !isInspectingChart && !showsChartData)
                }
                .padding(.horizontal, -DSLayout.margin)
            nativeControls
            if model.chartMode == .candles || model.chartMode == .price && displayedRange.isHistory {
                Text("Historical candles use Chainlink spot prices.").font(.caption2).foregroundStyle(DSColor.textSecondary)
            }
        }
        .sheet(isPresented: $showsChartData) {
            NavigationStack {
                ScrollView { chartData.padding(DSLayout.margin) }
                    .navigationTitle("Chart data")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsChartData = false }
                        }
                    }
            }
        }
        .task(id: captured) {
            guard !Task.isCancelled, captured.active, captured == request else { return }
            loadIssue = nil
            var next = Snapshot(request: captured)
            guard captured.range.isHistory else {
                if captured.liveDataReady { commit(next) }
                return
            }
            let end = Date()
            let start = captured.range == .all ? Date.distantPast : end.addingTimeInterval(-captured.range.duration)
            let interval = captured.range.historyInterval
            do {
                if captured.representation == .chance {
                    let points = try await model.chartHistoryProbabilities(range: interval)
                    guard !Task.isCancelled, captured == request else { return }
                    var byDate: [Date: PriceHistoryPoint] = [:]
                    for point in points where point.date.timeIntervalSince1970.isFinite && (start...end).contains(point.date)
                        && !point.price.isNaN && point.price >= 0 && point.price <= 1 {
                        byDate[point.date] = point
                    }
                    next.probabilities = byDate.values.sorted { $0.date < $1.date }
                    next.samples = Self.probabilitySamples(next.probabilities)
                } else {
                    let candles = try await model.chartHistoryCandles(range: interval)
                    guard !Task.isCancelled, captured == request else { return }
                    var byDate: [Date: Candle] = [:]
                    for candle in candles where candle.start.timeIntervalSince1970.isFinite && (start...end).contains(candle.start)
                        && !candle.close.isNaN && candle.close > 0 {
                        if captured.representation == .candles,
                           [candle.open, candle.high, candle.low].contains(where: { $0.isNaN || $0 <= 0 }) { continue }
                        byDate[candle.start] = candle
                    }
                    next.candles = byDate.values.sorted { $0.start < $1.start }
                    next.samples = next.candles.map {
                        .init(timestamp: $0.start.timeIntervalSince1970, value: NSDecimalNumber(decimal: $0.close).doubleValue)
                    }
                }
                guard !next.samples.isEmpty else {
                    loadIssue = .init(request: captured, message: "No price history")
                    return
                }
                commit(next)
            } catch {
                guard !Task.isCancelled, captured == request else { return }
                loadIssue = .init(request: captured, message: "Chart unavailable")
            }
        }
        .onChange(of: range) { _, _ in clearChartInspection() }
        .onChange(of: model.chartMode) { _, _ in
            clearChartInspection()
            if !availableRanges.contains(range) { range = model.chartMode == .chance ? .all : .oneHour }
        }
        .onChange(of: canRunLiveTasks) { _, active in
            if !active { clearChartInspection() }
        }
        .task(id: liveRequest) {
            let captured = liveRequest
            if liveAssetID != captured.asset {
                liveAssetID = captured.asset
                hasLiveChance = false; liveChancePoints = []
            }
            guard captured.active, !Task.isCancelled else { return }
            guard let probabilityStream else {
                if model.chartMode == .chance, range == .realtime { range = .all }
                return
            }
            for await event in probabilityStream.liveUpdates(assetID: captured.asset) {
                guard !Task.isCancelled, captured == liveRequest else { return }
                switch event {
                case .quote(let point):
                    guard point.date.timeIntervalSince1970.isFinite, !point.price.isNaN,
                          point.price >= 0, point.price <= 1 else { continue }
                    if let last = liveChancePoints.last, point.date <= last.date { continue }
                    hasLiveChance = true
                    liveChancePoints.append(point)
                    liveChancePoints = Array(liveChancePoints.filter { $0.date >= point.date.addingTimeInterval(-60) }.suffix(240))
                case .connection(let state):
                    if state != .live && liveChancePoints.isEmpty {
                        hasLiveChance = false
                        if model.chartMode == .chance, range == .realtime { range = .all }
                    }
                }
            }
        }
    }

    private func clearChartInspection() {
        selectedHistoryTime = nil
        inspectingPrice = false
        inspectingProbability = false
        model.inspectedSpotPrice = nil
    }

    private func commit(_ result: Snapshot) {
        guard !Task.isCancelled, result.request == request else { return }
        var next = result
        if let previous = currentSnapshot {
            if previous.request.range == next.request.range {
                next.animation = previous.animation
            } else {
                next.animation = .init(revision: result.request.revision, duration: 0.18)
            }
        }
        snapshots[next.request.representation] = next
    }

    private func selectMode(_ mode: BTCLiveViewModel.ChartMode) {
        guard model.chartMode != mode else { return }
        selectionRevision &+= 1
        snapshots[mode]?.animation = nil
        model.chartMode = mode
    }

    @ViewBuilder private var sizedPlot: some View {
        if model.chartMode == .price, displayedRange == .realtime {
            // Keep the axis strip and the price surface in proportion across all Up/Down cadences.
            Color.clear.aspectRatio(1 / 0.70, contentMode: .fit)
                .frame(maxHeight: 300).overlay { plot.id(model.chartMode) }
        } else {
            plot.id(model.chartMode).frame(height: 300)
        }
    }

    @ViewBuilder private var plot: some View {
        let issue = loadIssue?.request == request ? loadIssue?.message : nil
        if let snapshot = currentSnapshot {
            committedPlot(snapshot)
                .overlay(alignment: .topLeading) {
                    if range != displayedRange || issue != nil {
                        HStack(spacing: 4) {
                            if let issue { Text(issue) }
                            else { ProgressView().controlSize(.small) }
                            Text("Showing \(displayedRange == .realtime ? "Live" : displayedRange.title)")
                        }
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                        .padding(.horizontal, DSLayout.margin)
                        .allowsHitTesting(false)
                    }
                }
        } else {
            Text(issue ?? "Waiting for price data").font(.caption).foregroundStyle(DSColor.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func committedPlot(_ snapshot: Snapshot) -> some View {
        if model.chartMode == .price {
            NativePriceChartAdapter(model: model, range: snapshot.request.range, active: canRunLiveTasks,
                                    historicalSamples: displayedRange.isHistory ? snapshot.samples : nil,
                                    animation: snapshot.animation, inspecting: $inspectingPrice)
        } else if model.chartMode == .chance {
            probabilityChart(displayedRange.isHistory ? snapshot.samples : Self.probabilitySamples(liveChancePoints),
                             animation: snapshot.animation)
        } else {
            let values = candlePoints
            if values.isEmpty { pending }
            else {
                Chart {
                    ForEach(values, id: \.start) { candle in
                        let color = candle.close >= candle.open ? DSColor.positive : DSColor.negative
                        RuleMark(x: .value("Time", candle.start), yStart: .value("Low", NSDecimalNumber(decimal: candle.low).doubleValue),
                                 yEnd: .value("High", NSDecimalNumber(decimal: candle.high).doubleValue)).foregroundStyle(color)
                        RectangleMark(x: .value("Time", candle.start), yStart: .value("Open", NSDecimalNumber(decimal: min(candle.open, candle.close)).doubleValue),
                                      yEnd: .value("Close", NSDecimalNumber(decimal: max(candle.open, candle.close)).doubleValue), width: .fixed(5))
                            .foregroundStyle(color)
                    }
                    if let selected = selectedCandle {
                        RuleMark(x: .value("Selected time", selected.start)).foregroundStyle(DSColor.textSecondary)
                        PointMark(x: .value("Selected time", selected.start), y: .value("Close", NSDecimalNumber(decimal: selected.close).doubleValue))
                            .foregroundStyle(DSColor.accent).symbolSize(64)
                    }
                }.chartYScale(domain: .automatic(includesZero: false))
                    .chartTimeScrubbing($selectedHistoryTime, keepSelection: false)
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel().font(.caption2) } }
                    .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel().font(.caption2) } }
                    .overlay(alignment: .topLeading) { historyReadout }
            }
        }
    }
    private static func probabilitySamples(_ points: [PriceHistoryPoint]) -> [RealtimeChartSample] {
        points.map {
            .init(timestamp: $0.date.timeIntervalSince1970, value: NSDecimalNumber(decimal: $0.price).doubleValue)
        }
    }
    private func probabilityChart(_ samples: [RealtimeChartSample], animation: RealtimeChartDataUpdateAnimation?) -> some View {
        let first = samples.first?.timestamp ?? 0
        let last = samples.last?.timestamp ?? first
        var configuration = RealtimeChartConfiguration.probabilityDetail(
            window: displayedRange == .realtime ? .rolling(duration: 60) : .fixed(start: first, end: max(first + 1, last)),
            isLive: displayedRange == .realtime && !model.hasWindowClosed,
            liveEnd: displayedRange == .realtime ? model.windowEnd.timeIntervalSince1970 : nil)
        configuration.dataUpdateAnimation = animation
        return RealtimeLineChart(series: [.init(id: model.assetID, name: "Chance", samples: samples)],
                                 configuration: configuration, contextID: "crypto-chance:\(model.assetID):\(model.windowStart.timeIntervalSince1970):\(model.windowEnd.timeIntervalSince1970):\(displayedRange.rawValue)",
                                 time: last, isActive: canRunLiveTasks, colors: [model.assetID: DSColor.chartPrimary],
                                 accessibilityIdentifier: "crypto.probabilityChart",
                                 axisValueFormatter: { value, _ in PredictionProbabilityQuote(value).percentText },
                                 tooltipValueFormatter: { value in PredictionProbabilityQuote(value).percentText },
                                 onInspectionChanged: { inspectingProbability = $0 != nil }, inspectionNumberFormat: .probability)
    }

    private var nativeControls: some View {
        HStack(spacing: 8) {
            PolymarketBrand().opacity(0.18)
                .fixedSize().accessibilityHidden(true)
            Spacer(minLength: 0)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(availableRanges, id: \.self) { option in
                        Button { range = option } label: {
                            Text(LocalizedStringKey(option == .realtime ? "Live" : option.title)).font(.caption.weight(.semibold))
                                .foregroundStyle(range == option ? DSColor.textPrimary : DSColor.textSecondary).padding(.vertical, 10)
                        }.buttonStyle(.plain)
                    }
                }.frame(maxWidth: .infinity, alignment: .trailing)
            }.defaultScrollAnchor(.trailing, for: .alignment)
            Menu {
                Button("Price") { selectMode(.price) }
                Button("Chance") { selectMode(.chance) }
                Button("Candles") { selectMode(.candles) }
                if currentSnapshot != nil {
                    Button("Chart data") { showsChartData = true }
                }
            } label: { Image(systemName: "chart.xyaxis.line").frame(width: 44, height: 44) }.accessibilityLabel("Chart mode")
        }
    }

    @ViewBuilder private var chartData: some View {
        if model.chartMode == .price, !displayedRange.isHistory {
            CryptoChartDataTable(prices: visibleSpotPoints)
        } else if model.chartMode == .chance {
            CryptoChartDataTable(probabilities: probabilityPoints)
        } else {
            CryptoChartDataTable(candles: candlePoints)
        }
    }

    private var selectedProbability: PriceHistoryPoint? {
        guard let date = selectedHistoryTime else { return nil }
        return probabilityPoints.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
    private var selectedCandle: Candle? {
        guard let date = selectedHistoryTime else { return nil }
        return candlePoints.min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
    }
    @ViewBuilder private var historyReadout: some View {
        if let point = selectedProbability, model.chartMode == .chance {
            VStack(alignment: .leading, spacing: 3) {
                Text(PredictionProbabilityQuote(price: point.price).percentText).font(.caption.bold())
                Text(point.date, format: .dateTime.hour().minute().second()).font(.caption2)
            }.padding(8).foregroundStyle(DSColor.textPrimary).background(DSColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 8)).allowsHitTesting(false)
        } else if let candle = selectedCandle {
            VStack(alignment: .leading, spacing: 3) {
                Text(LiveFormat.usd(candle.close)).font(.caption.bold())
                Text(candle.start, format: .dateTime.hour().minute().second()).font(.caption2)
            }.padding(8).foregroundStyle(DSColor.textPrimary).background(DSColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 8)).allowsHitTesting(false)
        }
    }

    private var visibleSpotPoints: [CryptoSpotPricePoint] {
        let points = model.displayedSpotPoints
        guard let latest = points.last else { return [] }
        let duration = CryptoRealtimeChartProjection.livePriceDuration(roundDuration: model.windowEnd.timeIntervalSince(model.windowStart),
                                                                      symbol: model.symbol)
        let start = displayedRange == .window ? model.windowStart : max(model.windowStart, latest.date.addingTimeInterval(-duration))
        return points.filter { $0.date >= start && $0.date <= model.windowEnd }
    }

    private var probabilityPoints: [PriceHistoryPoint] {
        guard displayedRange == .realtime else { return currentSnapshot?.probabilities ?? [] }
        return liveChancePoints
    }
    private var candlePoints: [Candle] {
        if displayedRange.isHistory { return currentSnapshot?.candles ?? [] }
        return liveCandles(for: displayedRange)
    }
    private func liveCandles(for range: CryptoChartRange) -> [Candle] {
        if range == .window { return model.candles.filter { $0.start >= model.windowStart && $0.start <= model.windowEnd } }
        guard let latest = model.candles.last else { return [] }
        let span = max(3600, model.windowEnd.timeIntervalSince(model.windowStart))
        return model.candles.filter { $0.start >= latest.start.addingTimeInterval(-span) }
    }
    private var pending: some View {
        Text("Waiting for price data").font(.caption).foregroundStyle(DSColor.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NativePriceChartAdapter: View {
    let model: BTCLiveViewModel
    let range: CryptoChartRange
    let active: Bool
    let historicalSamples: [RealtimeChartSample]?
    let animation: RealtimeChartDataUpdateAnimation?
    @Binding var inspecting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        NativeAssetPriceChart(points: range.isHistory ? [] : model.displayedSpotPoints,
                              target: range.isHistory || model.usesUSReferencePrice ? nil : model.priceToBeat,
                              start: model.windowStart, end: model.windowEnd, liveDuration: range == .window ? nil
                                : CryptoRealtimeChartProjection.livePriceDuration(roundDuration: model.windowEnd.timeIntervalSince(model.windowStart),
                                                                                symbol: model.symbol),
                              liveWindow: range == .window && !model.hasWindowClosed
                                ? model.windowEnd.timeIntervalSince(model.windowStart) : nil,
                              // These optional bounds are chart overrides, distinct from the market dates above.
                              liveStart: nil, liveEnd: nil,
                              referenceTime: range.isHistory ? nil : model.estimatedServerTime, closed: model.hasWindowClosed,
                              active: active, reduceMotion: reduceMotion, assetContext: model.assetID, symbol: model.symbol, rangeContext: range.rawValue,
                              historicalSamples: historicalSamples, dataUpdateAnimation: animation,
                              onInspectionChanged: { inspecting = $0 },
                              onSelectedPrice: { model.inspectedSpotPrice = range.isHistory ? nil : $0 })
            .onChange(of: range) { _, _ in model.inspectedSpotPrice = nil }
            .onDisappear { model.inspectedSpotPrice = nil; inspecting = false }
    }
}
