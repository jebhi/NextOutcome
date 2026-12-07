//
//  MarketLiveView.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import SwiftUI
import OrderbookDomain
import DesignSystem

/// Probability chart with explicit Realtime and fixed historical snapshots.
public struct MarketLiveView: View {
    /// The view model driving the chart and connection status.
    @State private var viewModel: MarketLiveViewModel
    @Environment(\.probabilityStream) private var probabilityStream
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    private var canObserve: Bool { scenePhase == .active && isHomeFeedActive }

    /// Creates the view.
    /// - Parameter viewModel: The live-market view model (usually from `marketLiveFactory`).
    public init(viewModel: MarketLiveViewModel) {
        self._viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        chartSection
            .task(id: canObserve) {
                if canObserve { viewModel.start(probabilityStream: probabilityStream) }
                else { viewModel.stop() }
            }
            .onDisappear { viewModel.stop() }
    }

    // MARK: Chart

    /// The chart card: title, connection badge, the price chart (or an empty state), and
    /// the interval picker.
    private var chartSection: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                HStack {
                    Text("Probability")
                        .font(DSFont.headline)
                        .foregroundStyle(DSColor.textPrimary)
                    Spacer()
                    connectionBadge
                }
                if viewModel.history.isEmpty {
                    Text(viewModel.failed ? "Chart unavailable" : "Waiting for price data")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                        .frame(height: 160)
                        .frame(maxWidth: .infinity)
                } else {
                    probabilityChart
                        .frame(height: 200)
                }
                intervalPicker
            }
        }
    }

    private var probabilityChart: some View {
        let samples = viewModel.history.compactMap { point -> RealtimeChartSample? in
            let value = NSDecimalNumber(decimal: point.price).doubleValue
            guard value.isFinite, (0...1).contains(value) else { return nil }
            return .init(timestamp: point.date.timeIntervalSince1970, value: value)
        }
        let first = samples.first?.timestamp ?? 0
        let last = samples.last?.timestamp ?? first
        return RealtimeLineChart(series: [.init(id: viewModel.chartAssetID, name: "Chance", samples: samples)],
            configuration: .probabilityDetail(window: viewModel.range == .realtime ? .rolling(duration: 60)
                                    : .fixed(start: first, end: max(first + 1, last)),
                                 isLive: viewModel.range == .realtime && viewModel.connection == .live),
            contextID: "market-probability:\(viewModel.chartAssetID):\(viewModel.range)", time: last,
            isActive: canObserve, colors: [viewModel.chartAssetID: DSColor.chartPrimary],
            accessibilityIdentifier: "market.realtimeProbabilityChart",
            axisValueFormatter: { value, _ in PredictionProbabilityQuote(value).percentText },
            tooltipValueFormatter: { value in PredictionProbabilityQuote(value).percentText },
            inspectionNumberFormat: .probability)
    }

    /// The row of chips that let the user switch the chart's time window.
    private var intervalPicker: some View {
        FilterDropdown("Time range", options: viewModel.availableRanges.map { .init(id: $0, title: $0.title) },
                       selected: [viewModel.range]) { viewModel.range = $0 }
    }

    /// A small coloured dot + label showing the live/connecting/offline status.
    private var connectionBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(connectionColor)
                .frame(width: 8, height: 8)
            Text(connectionLabel)
                .font(DSFont.caption2)
                .foregroundStyle(DSColor.textSecondary)
        }
    }

    /// The dot colour for the current connection status.
    private var connectionColor: Color {
        guard viewModel.range == .realtime else { return DSColor.textSecondary }
        switch viewModel.connection {
        case .live: return DSColor.positive
        case .connecting: return DSColor.textSecondary
        case .offline: return DSColor.negative
        }
    }

    /// The text label for the current connection status.
    private var connectionLabel: String {
        guard viewModel.range == .realtime else { return "History" }
        switch viewModel.connection {
        case .live: return "Live"
        case .connecting: return "Connecting…"
        case .offline: return "Offline"
        }
    }

}
