//
//  BTCLiveView.swift
//  NextOutcome
//
//  Created by Sok Pich on 03/07/2026.
//

import SwiftUI
import OrderbookDomain
import DesignSystem

/// The crypto Up/Down detail screen with a price chart, countdown, and quick-bet controls.
public struct BTCLiveView<Footer: View>: View {
    /// The view model driving the whole screen.
    @State private var viewModel: BTCLiveViewModel
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var headerCollapsed = false
    private var canRunLiveTasks: Bool { isHomeFeedActive && scenePhase == .active }

    /// Moves the user on once this window has closed. `nil` leaves the closed state as a
    /// dead end with an explanatory label rather than a button that goes nowhere.
    ///
    /// Injected rather than resolved here: finding the next window is a Markets concern
    /// (`ClockGriddedSeries`), and this screen lives in the Orderbook slice, which has no
    /// business depending on it.
    private let onNextWindow: (() -> Void)?
    private let onCountdownEnded: (() -> Void)?

    /// Optional footer view rendered at the bottom of the scroll content (e.g. Comments/Top Holders/Positions/Activity strip).
    private let footer: Footer

    /// Creates the view with a custom footer.
    /// - Parameters:
    ///   - viewModel: The BTC-live view model (usually from `btcLiveFactory`).
    ///   - onNextWindow: Invoked when the user taps through from a closed window.
    ///   - footer: Trailing content at the bottom of the detail page.
    public init(
        viewModel: BTCLiveViewModel,
        onNextWindow: (() -> Void)? = nil,
        onCountdownEnded: (() -> Void)? = nil,
        @ViewBuilder footer: () -> Footer
    ) {
        self._viewModel = State(initialValue: viewModel)
        self.onNextWindow = onNextWindow
        self.onCountdownEnded = onCountdownEnded
        self.footer = footer()
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BTCLiveHeaderSection(viewModel: viewModel, collapseProgress: headerCollapsed ? 1 : 0)
                    .visualEffect { content, geometry in
                        content.offset(y: max(0, -geometry.frame(in: .scrollView(axis: .vertical)).minY))
                    }
                    .zIndex(1)
                VStack(alignment: .leading, spacing: DSLayout.spacingLarge) {
                    // Each section owns its observations so countdown and order-book
                    // changes do not invalidate the chart. See `BTCLiveSections.swift`.
                    BTCSpotRangeChart(model: viewModel)
                    if viewModel.windowInterval != 300 {
                        BTCLiveTradesTicker(viewModel: viewModel)
                    }
                    footer
                }
                .padding(.horizontal, DSLayout.margin)
                .padding(.top, DSLayout.spacingLarge)
                .padding(.bottom, DSLayout.spacing)
            }
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .onScrollGeometryChange(for: Int.self) { geometry in
            CryptoHeaderMotion.band(for: geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, band in
            guard canRunLiveTasks, band != 0 else { return }
            let collapsed = band > 0
            guard collapsed != headerCollapsed else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.1)) {
                headerCollapsed = collapsed
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { betBar }
        .hidesTabBar()
        .onChange(of: canRunLiveTasks, initial: true) { _, active in
            if active {
                viewModel.onCountdownEnded = onCountdownEnded
                viewModel.start()
            }
            else { viewModel.stop() }
        }
        .onAppear {
            viewModel.onCountdownEnded = onCountdownEnded
            if canRunLiveTasks { viewModel.start() }
        }
        .onDisappear {
            viewModel.onCountdownEnded = nil
            viewModel.stop()
        }
    }

    /// Pins the bet controls and the settled round's next-window action below the scroll content.
    private var betBar: some View {
        BTCLiveQuickBetSection(viewModel: viewModel, onNextWindow: onNextWindow)
            .padding(.horizontal, DSLayout.margin)
            .padding(.vertical, DSLayout.spacing)
            .background(DSColor.background.opacity(0.96).ignoresSafeArea(edges: .bottom))
    }

}

public extension BTCLiveView where Footer == EmptyView {
    /// Creates the view without a custom footer.
    init(viewModel: BTCLiveViewModel, onNextWindow: (() -> Void)? = nil, onCountdownEnded: (() -> Void)? = nil) {
        self.init(viewModel: viewModel, onNextWindow: onNextWindow, onCountdownEnded: onCountdownEnded, footer: { EmptyView() })
    }
}
