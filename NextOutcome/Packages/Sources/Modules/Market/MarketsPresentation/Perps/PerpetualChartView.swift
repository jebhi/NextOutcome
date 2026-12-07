import Charts
import SwiftUI
import MarketsDomain
import DesignSystem

/// The mobile site's default is a blue area-price chart; candlesticks are an alternate representation.
struct PerpetualChartView: View {
    let instrumentId: Int
    let fetch: (Int, PerpetualChartRange) async throws -> [PerpetualCandle]
    var fetchMarks: ((Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint])? = nil
    var livePrice: Decimal? = nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.perpetualStream) private var stream
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Style: String, CaseIterable, Hashable { case line = "Line", candles = "Candles" }
    private enum Window: CaseIterable, Hashable {
        case realtime, hour, day, week, month, year, all
        var title: String { switch self { case .realtime: "Realtime"; case .hour: "1H"; case .day: "1D"; case .week: "1W"; case .month: "1M"; case .year: "1Y"; case .all: "All" } }
        var history: PerpetualChartRange { switch self { case .realtime, .hour: .hour; case .day: .day; case .week: .week; case .month: .month; case .year: .year; case .all: .all } }
    }
    @State private var style: Style = .line
    @State private var window: Window = .realtime
    @State private var snapshot: [PerpetualCandle] = []
    @State private var snapshotRequest: Request?
    @State private var liveCandles: [PerpetualCandle] = []
    @State private var realtime = PerpetualRealtimeSeries()
    @State private var liveInstrument: Int?
    @State private var realtimeSeedLoaded = false
    @State private var seedFailed = false
    @State private var clockPulse = Date()
    @State private var trades: [RealtimeTradeFlurryEvent] = []
    @State private var chartVisible = true
    @State private var inspecting = false
    @State private var selectedTime: Date?
    @State private var failed = false
    @State private var retry = 0
    private struct Request: Hashable {
        let id: Int
        let window: Window
        let style: Style
        let retry: Int
        let active: Bool

        func representsSameSeries(as other: Request) -> Bool {
            id == other.id && window == other.window && style == other.style
        }
    }
    private var request: Request { .init(id: instrumentId, window: window, style: style, retry: retry, active: scenePhase == .active) }
    private struct LiveRequest: Hashable { let id: Int; let interval: String; let active: Bool }
    private var liveRequest: LiveRequest { .init(id: instrumentId, interval: style == .line ? "1s" : "1m", active: scenePhase == .active) }
    private func values(at now: Date) -> [PerpetualCandle] {
        if window == .realtime {
            if style == .line {
                return realtime.points.map(Self.markAsPlotValue)
            }
            var byDate = Dictionary(uniqueKeysWithValues: (snapshotRequest?.representsSameSeries(as: request) == true ? snapshot : []).map { ($0.date, $0) })
            for live in liveCandles {
                if let seed = byDate[live.date] {
                    // Keep the actual candle open/extremes reported before the observer joined.
                    byDate[live.date] = .init(date: live.date, open: seed.open, high: max(seed.high, live.high),
                                             low: min(seed.low, live.low), close: live.close, volume: seed.volume)
                } else { byDate[live.date] = live }
            }
            return byDate.values.sorted { $0.date < $1.date }
        }
        return snapshotRequest?.representsSameSeries(as: request) == true ? snapshot : []
    }
    private enum ChartFailure: Error { case missingMarkHistory }
    private static func markAsPlotValue(_ point: PerpetualMarkPoint) -> PerpetualCandle {
        .init(date: point.date, open: point.price, high: point.price, low: point.price, close: point.price, volume: 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            chartContent(at: clockPulse)
                .onScrollVisibilityChange(threshold: 0.01) { visible in
                    chartVisible = visible
                    if !visible { trades = []; inspecting = false; selectedTime = nil }
                }
            chartControls
            sourceDataTable
        }
        .task(id: request) {
            let captured = request
            guard captured.active, captured.window != .realtime || captured.style == .candles else { return }
            failed = false; selectedTime = nil
            do { repeat {
                let fetched: [PerpetualCandle]
                if captured.style == .line {
                    guard let fetchMarks else { throw ChartFailure.missingMarkHistory }
                    fetched = try await fetchMarks(captured.id, captured.window.history).map(Self.markAsPlotValue)
                } else { fetched = try await fetch(captured.id, captured.window.history) }
                guard !Task.isCancelled, captured == request else { return }
                let next = normalized(fetched)
                if !next.isEmpty || snapshotRequest?.representsSameSeries(as: captured) != true {
                    snapshot = next
                    snapshotRequest = captured
                }
                if captured.window == .realtime { try await Task.sleep(nanoseconds: 5_000_000_000) }
            } while captured.window == .realtime && !Task.isCancelled && captured == request
            } catch {
                guard !Task.isCancelled, captured == request else { return }
                failed = true
            }
        }
        .task(id: liveRequest) {
            let captured = liveRequest
            prepareLive(captured)
            guard captured.active, let stream else { realtime.disconnected(at: Date()); return }
            for await event in stream.liveUpdates(instrumentID: captured.id, candleInterval: captured.interval) {
                guard !Task.isCancelled, captured == liveRequest else { return }
                switch event {
                case .trade(let trade):
                    guard chartVisible, selectedTime == nil, !inspecting,
                          let event = PerpetualTradeFlurryProjection.event(for: trade, instrumentID: captured.id) else { continue }
                    trades = Array((trades + [event]).suffix(32))
                case .candle(let candle):
                    guard style == .candles else { continue }
                    guard candle.close.isFinite, candle.close > 0 else { continue }
                    if let time = candle.updatedAt { realtime.noteLiveEvent(serverTime: time, receivedAt: Date()) }
                    let cutoff = candle.date.addingTimeInterval(-3600)
                    liveCandles = normalized(liveCandles + [candle]).filter { $0.date >= cutoff }
                case .connection(let connected):
                    if !connected {
                        realtime.disconnected(at: Date())
                    }
                case .ticker(let quote):
                    guard quote.instrumentID == captured.id,
                          let mark = quote.markPrice, let time = quote.timestamp else { continue }
                    let value = NSDecimalNumber(decimal: mark).doubleValue
                    guard value.isFinite, value > 0 else { continue }
                    let point = PerpetualMarkPoint(date: time, price: value)
                    realtime.append(point, receivedAt: Date())
                }
            }
            if !Task.isCancelled, captured == liveRequest { realtime.disconnected(at: Date()) }
        }
        .task(id: "\(liveRequest)-\(retry)") {
            let captured = liveRequest
            let attempt = retry
            prepareLive(captured)
            guard captured.active, captured.interval == "1s" else { return }
            do {
                guard let fetchMarks else { throw ChartFailure.missingMarkHistory }
                let points = try await fetchMarks(captured.id, .realtime)
                guard !Task.isCancelled, captured == liveRequest, retry == attempt else { return }
                realtime.seed(points, end: Date())
                realtimeSeedLoaded = true; seedFailed = points.count < 2
            } catch {
                guard !Task.isCancelled, captured == liveRequest, retry == attempt else { return }
                realtimeSeedLoaded = true; seedFailed = true
            }
        }
        .task(id: window == .realtime && scenePhase == .active) {
            guard window == .realtime, scenePhase == .active else { return }
            while !Task.isCancelled {
                clockPulse = Date()
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }
        .onChange(of: window) { _, _ in selectedTime = nil; trades = [] }
        .onChange(of: style) { _, _ in selectedTime = nil; trades = [] }
        .onChange(of: instrumentId) { _, _ in window = .realtime; trades = []; inspecting = false }
        .onChange(of: selectedTime) { _, time in if time != nil { trades = [] } }
        .onChange(of: inspecting) { _, value in if value { trades = [] } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { trades = []; inspecting = false }
        }
        .onDisappear { trades = []; inspecting = false }
    }

    private var sourceDataTable: some View {
        let points = window == .realtime && style == .line ? realtime.points.map(Self.markAsPlotValue) : values(at: clockPulse)
        return DisclosureGroup("Chart data") {
            LazyVStack(spacing: 8) {
                ForEach(points) { point in
                    HStack {
                        Text(point.date, format: .dateTime.month().day().hour().minute().second())
                            .foregroundStyle(DSColor.textSecondary)
                        Spacer()
                        Text(price(point.close)).monospacedDigit().foregroundStyle(DSColor.textPrimary)
                    }.font(.caption).accessibilityElement(children: .combine)
                }
            }.padding(.top, 8)
        }.font(.caption).tint(DSColor.textSecondary)
    }

    private var chartControls: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 1) {
                    ForEach(Window.allCases, id: \.self) { option in
                        Button { window = option } label: { Text(LocalizedStringKey(option == .realtime ? "Live" : option.title)) }
                            .font(.caption.bold()).fixedSize()
                            .foregroundStyle(option == window ? DSColor.textPrimary : DSColor.textSecondary)
                            .padding(.horizontal, 6).frame(minHeight: 44)
                            .accessibilityAddTraits(option == window ? .isSelected : [])
                    }
                }.buttonStyle(.plain)
            }.scrollIndicators(.hidden)
            Menu {
                Picker("Chart mode", selection: $style) {
                    ForEach(Style.allCases, id: \.self) { option in
                        Text(LocalizedStringKey(option.rawValue)).tag(option)
                    }
                }
            } label: {
                Image(systemName: style == .line ? "chart.xyaxis.line" : "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold)).frame(width: 44, height: 44)
                    .background(DSColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
            }.accessibilityLabel("Chart mode")
        }
    }

    private var tradeFlurryOverlay: some View {
        RealtimeTradeFlurry(
            events: liveInstrument == instrumentId ? trades : [],
            contextID: "perps-trades:\(instrumentId)",
            referenceTime: Date().timeIntervalSince1970,
            isActive: scenePhase == .active && chartVisible && !inspecting && selectedTime == nil,
            style: .text,
            showsRecentSnapshot: true
        )
    }

    private func prepareLive(_ captured: LiveRequest) {
        guard liveInstrument != captured.id else { return }
        liveInstrument = captured.id
        realtime = PerpetualRealtimeSeries(); liveCandles = []; trades = []; inspecting = false
        realtimeSeedLoaded = false; seedFailed = false
    }
    @ViewBuilder private func chartContent(at now: Date) -> some View {
        let samples = values(at: now)
        VStack(alignment: .leading, spacing: 8) {
            if window == .realtime {
                HStack(spacing: 6) {
                    let status = realtime.status(at: now)
                    Circle().fill(status == .live ? DSColor.positive : DSColor.textSecondary).frame(width: 6, height: 6)
                    Text(LocalizedStringKey(status == .live ? "Live" : status == .disconnected ? "Reconnecting" : status == .stale ? "Feed paused" : "Waiting for live data"))
                    Spacer()
                    if let updated = realtime.lastServerTime { Text(updated, format: .dateTime.hour().minute().second()) }
                }.font(.caption).foregroundStyle(DSColor.textSecondary)
                if seedFailed, style == .line {
                    HStack { Text("Recent history unavailable"); Button("Retry") { retry += 1 } }.font(.caption).foregroundStyle(DSColor.textSecondary)
                }
            }
            let selected = selectedTime.flatMap { date in samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
            let domain = chartDomain(samples, at: now)
            let loading = window == .realtime && style == .line ? !realtimeSeedLoaded
                : snapshotRequest?.representsSameSeries(as: request) != true
            if let selected { inspection(selected) }
            ZStack {
                if let domain {
                    priceChart(samples, selected: selected, domain: domain)
                        .overlay(alignment: .topLeading) { PolymarketBrand().opacity(0.18).allowsHitTesting(false) }
                } else {
                    let message = failed ? "Chart unavailable" : loading ? "Loading recent history"
                        : window == .realtime ? "Waiting for price data" : "No price history in this range"
                    Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(DSColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 278)
            .overlay { tradeFlurryOverlay }
            if samples.count == 1 && window != .realtime {
                Text("Only one price observation in this range").font(.caption).foregroundStyle(DSColor.textSecondary)
            }
            if let domain, style == .candles, window != .realtime {
                volumeChart(samples, domain: domain).frame(height: 54)
            }
            if domain == nil && (failed || (!loading && window != .realtime)) {
                Button("Retry") { retry += 1 }.buttonStyle(.glass)
            }
        }
    }

    private func chartDomain(_ samples: [PerpetualCandle], at now: Date) -> ClosedRange<Date>? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if window == .realtime { return realtime.viewport(at: now, duration: style == .line ? 60 : 3600) }
        let step = samples.count > 1 ? max(1, samples[1].date.timeIntervalSince(first.date)) : 1
        return first.date.addingTimeInterval(-step * 0.5)...last.date.addingTimeInterval(max(step * 0.5, last.date.timeIntervalSince(first.date) * 0.08))
    }

    private func normalized(_ values: [PerpetualCandle]) -> [PerpetualCandle] {
        var byDate: [Date: PerpetualCandle] = [:]
        for candle in values where candle.close.isFinite && candle.open.isFinite && candle.high.isFinite && candle.low.isFinite && candle.volume.isFinite && candle.low > 0 && candle.high >= candle.low {
            byDate[candle.date] = candle
        }
        return byDate.values.sorted { $0.date < $1.date }
    }
    @ViewBuilder private func priceChart(_ candles: [PerpetualCandle], selected: PerpetualCandle?, domain: ClosedRange<Date>) -> some View {
        if style == .line {
            let source = RealtimeChartSeries(id: "mark", name: "USD", samples: candles.map {
                .init(timestamp: $0.date.timeIntervalSince1970, value: $0.close)
            })
            let configuration: RealtimeChartConfiguration = {
                var configuration = RealtimeChartConfiguration(
                    window: window == .realtime ? .rolling(duration: 60)
                        : .fixed(start: domain.lowerBound.timeIntervalSince1970, end: domain.upperBound.timeIntervalSince1970),
                    axis: .automatic(.init(paddingFraction: window == .realtime ? 0.20 : 0.12, minimumRelativeSpan: 0.0006)),
                    isLive: window == .realtime && realtime.status(at: clockPulse) == .live,
                    showsArea: true, lineStyle: window == .realtime ? .roundedStepEnd : .smooth, showsLegend: false, staleAfter: realtime.staleAfter,
                    axisTransitionDuration: window == .realtime ? 0.10 : 0.28,
                    showsEndpointEffects: window == .realtime, continuousLiveUpdates: window == .realtime)
                if window == .realtime { configuration.presentation = .perpetualLive }
                return configuration
            }()
            RealtimeLineChart(series: [source], configuration: configuration,
                              contextID: "perpetual-mark:\(instrumentId):\(window)",
                              time: (window == .realtime ? realtime.clockTime(at: clockPulse) : domain.upperBound).timeIntervalSince1970,
                              isActive: scenePhase == .active, colors: ["mark": DSColor.chartPrimary],
                              accessibilityIdentifier: "perps.realtimePriceChart",
                              axisValueFormatter: { value, precision in
                                  value.formatted(.number.precision(.fractionLength(min(6, max(0, precision)))))
                              }, tooltipValueFormatter: price,
                              onInspectionChanged: { inspecting = $0 != nil })
        } else {
            candleChart(candles, selected: selected, domain: domain)
        }
    }
    private func candleChart(_ candles: [PerpetualCandle], selected: PerpetualCandle?, domain: ClosedRange<Date>) -> some View {
        let latest = candles.last!.close
        let low = candles.map(\.low).min() ?? latest
        let high = candles.map(\.high).max() ?? latest
        let pad = max((high - low) * 0.12, latest * 0.0003)
        let bounds = (low - pad)...(high + pad)
        let width = min(8, max(1, 260.0 / Double(candles.count)))
        return Chart {
            ForEach(candles) { candle in
                let color = candle.close >= candle.open ? DSColor.positive : DSColor.negative
                RuleMark(x: .value("Time", candle.date), yStart: .value("Low", candle.low), yEnd: .value("High", candle.high)).foregroundStyle(color)
                RectangleMark(x: .value("Time", candle.date), yStart: .value("Open", min(candle.open, candle.close)), yEnd: .value("Close", max(candle.open, candle.close, min(candle.open, candle.close) + pad * 0.03)), width: .fixed(width)).foregroundStyle(color)
            }
            RuleMark(y: .value("Latest price", latest)).foregroundStyle(DSColor.accent.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .annotation(position: .trailing, alignment: .leading, spacing: 3) {
                    Text(price(latest)).font(.caption2.bold()).foregroundStyle(DSColor.textPrimary)
                        .padding(.horizontal, 6).padding(.vertical, 4).background(DSColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 7))
                }
            if let selected {
                RuleMark(x: .value("Selected time", selected.date)).foregroundStyle(DSColor.textSecondary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: domain).chartYScale(domain: bounds).chartLegend(.hidden)
        .chartTimeScrubbing($selectedTime)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { tick in
                AxisValueLabel { if let value = tick.as(Double.self) { Text(price(value)).font(.caption2).foregroundStyle(DSColor.textSecondary).frame(width: 56, alignment: .trailing) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel().font(.caption2).foregroundStyle(DSColor.textSecondary) }
        }
    }
    private func volumeChart(_ candles: [PerpetualCandle], domain: ClosedRange<Date>) -> some View {
        Chart(candles) { candle in
            BarMark(x: .value("Time", candle.date), y: .value("Volume", candle.volume))
                .foregroundStyle((candle.close >= candle.open ? DSColor.positive : DSColor.negative).opacity(0.4))
        }.chartXScale(domain: domain).chartXAxis(.hidden).chartYAxis(.hidden).accessibilityLabel("Volume")
    }
    private func inspection(_ candle: PerpetualCandle) -> some View {
        HStack {
            Text(candle.date, format: .dateTime.month().day().hour().minute().second()).font(.caption).foregroundStyle(DSColor.textSecondary)
            Text(price(candle.close)).font(.caption.bold()).monospacedDigit()
            Spacer()
            Button("Latest") { selectedTime = nil }.font(.caption).buttonStyle(.borderless)
        }
    }
    private func price(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2...6)))
    }
}
