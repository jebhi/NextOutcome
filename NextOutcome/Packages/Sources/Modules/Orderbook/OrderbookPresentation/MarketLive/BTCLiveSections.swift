//
//  BTCLiveSections.swift
//  NextOutcome
//
//  Created by Sok Pich on 04/08/2026.
//

import SwiftUI
import OrderbookDomain
import DesignSystem

/// The non-chart sections of `BTCLiveView`, each its own `View` struct.
///
/// This split is a performance fix, not cosmetics. `@Observable` tracks reads per view
/// body, so while the header, the quick-bet buttons and the trades ticker all lived in
/// `BTCLiveView.body`, a change to *any* of their properties re-ran the whole body —
/// including the `Chart` builder. The countdown alone invalidated the candle chart once a
/// second, and the order book did it on every socket frame. Each section now reads only
/// its own properties, inside its own tracking scope, so the chart is invalidated by
/// candle data and nothing else.

// MARK: - Header

/// Market identity above two price columns and a trailing window status.
struct BTCLiveHeaderSection: View, Animatable {
    let viewModel: BTCLiveViewModel
    var collapseProgress: Double = 0
    var animatableData: Double {
        get { collapseProgress }
        set { collapseProgress = newValue }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isHomeFeedActive) private var isActive
    @ScaledMetric(relativeTo: .title2) private var priceSize: CGFloat = 24
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 22

    var body: some View {
        CryptoPriceHeaderLayout(progress: CryptoHeaderMotion.progress(collapseProgress), hasIcon: viewModel.iconURL != nil) {
            identityRow.opacity(CryptoHeaderMotion.expandedOpacity(collapseProgress))
                .accessibilityHidden(collapseProgress >= 0.5)
                .allowsHitTesting(collapseProgress < 0.5)
            Text(verbatim: viewModel.title).font(.system(size: 13, weight: .bold))
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(CryptoHeaderMotion.compactOpacity(collapseProgress))
                .accessibilityHidden(collapseProgress < 0.5)
            targetPrice.opacity(CryptoHeaderMotion.targetOpacity(collapseProgress))
                .accessibilityHidden(collapseProgress >= 0.3)
                .allowsHitTesting(collapseProgress < 0.3)
            currentPrice
            windowStatus
            marketIcon
            VStack(spacing: 0) {
                if let message = viewModel.clockFailure {
                    HStack {
                        Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(DSColor.textSecondary)
                        Button("Retry") { Task { await viewModel.retry() } }.buttonStyle(.glass)
                    }
                }
            }
            DSColor.background.zIndex(-1)
            Rectangle().fill(DSColor.separator.opacity(CryptoHeaderMotion.progress(collapseProgress)))
                .allowsHitTesting(false)
        }
    }

    private var identityRow: some View {
        HStack(alignment: .top, spacing: DSLayout.spacing) {
            VStack(alignment: .leading, spacing: DSLayout.spacingMedium) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DSLayout.spacingSmall) {
                        cadenceLabel
                        windowLabel
                    }
                    VStack(alignment: .leading, spacing: DSLayout.spacingXSmall) {
                        cadenceLabel
                        windowLabel
                    }
                }
                Text(verbatim: viewModel.title)
                    .font(.system(size: titleSize, weight: .heavy)).fontWidth(.condensed)
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var marketIcon: some View {
        Group {
            if let iconURL = viewModel.iconURL {
                CachedRemoteImage(url: iconURL, maxPointSize: 56) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    DSColor.surfaceElevated
                }
            } else { Color.clear }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityHidden(true)
    }

    private var cadenceLabel: some View {
        Text("Up/Down \u{00B7} \(BTCLiveViewModel.cadenceLabel(viewModel.windowInterval))")
            .font(.subheadline.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
            .fixedSize()
    }

    private var windowLabel: some View {
        Text(viewModel.windowRange)
            .font(.caption.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
            .padding(.horizontal, DSLayout.spacingSmall).padding(.vertical, 3)
            .background(DSColor.surfaceElevated, in: Capsule())
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var windowStatus: some View {
        if let settlement = viewModel.settlement {
            settlementLabel(settlement)
        } else if !viewModel.isClockSynchronized {
            Text("Syncing time...").font(.caption2).foregroundStyle(DSColor.textSecondary)
        } else {
            VStack(spacing: 3) {
                if viewModel.isPending {
                    Text("Starts in").font(.caption2).foregroundStyle(DSColor.textSecondary)
                }
                #if canImport(UIKit)
                CryptoCountdownPill(text: countdownText,
                                    progress: viewModel.isPending ? 1 : viewModel.countdownProgress,
                                    predictedProgress: viewModel.isPending ? 1 : viewModel.countdownPredictedProgress,
                                    showsRing: viewModel.showsCountdownRing, color: countdownColor)
                #else
                Text(countdownText)
                    .font(.subheadline.bold()).monospacedDigit().foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal, DSLayout.spacingSmall).frame(minHeight: 28)
                    .background { Capsule().strokeBorder(DSColor.separator, lineWidth: 2) }
                    .overlay {
                        Capsule().trim(from: 1 - viewModel.countdownProgress, to: 1)
                            .stroke(viewModel.isCountdownUrgent ? DSColor.cryptoDown : DSColor.textSecondary,
                                    style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                #endif
            }
        }
    }

    private var countdownText: String {
        guard let now = viewModel.estimatedServerTime else { return "--:--" }
        if viewModel.isPending {
            return BTCLiveCountdown(start: viewModel.windowStart.addingTimeInterval(-viewModel.windowInterval),
                                    end: viewModel.windowStart, now: now).text
        }
        return viewModel.countdownPillText == "Ended" ? String(localized: "Ended") : viewModel.countdownPillText
    }

    private var countdownColor: Color {
        switch viewModel.countdownPhase {
        case .warning: .orange
        case .critical: DSColor.cryptoDown
        default: DSColor.textSecondary
        }
    }

    private var targetPrice: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingXSmall) {
            Text("Target").font(.caption.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
            CryptoTargetPrice(value: viewModel.priceToBeat, pointSize: priceSize)
        }
    }

    private var currentPrice: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingXSmall) {
            HStack(spacing: 4) {
                Text(LocalizedStringKey(currentPriceLabel)).foregroundStyle(DSColor.textSecondary)
                if let delta = viewModel.priceDelta {
                    Text(LiveFormat.delta(delta))
                        .foregroundStyle(delta >= 0 ? DSColor.cryptoUp : DSColor.cryptoDown)
                        .rollingNumber(delta, animation: DSAnimation.liveNumber)
                }
            }
            .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .opacity(1 - CryptoHeaderMotion.progress(collapseProgress))
            .frame(height: 16 * (1 - CryptoHeaderMotion.progress(collapseProgress)), alignment: .top)
            .clipped()
            GlyphMotionNumber(value: viewModel.inspectedSpotPrice ?? viewModel.currentPrice, pointSize: priceSize,
                              weight: .heavy, role: .assetPrice, format: .assetPrice)
                .environment(\.glyphNumberReduceMotionOverride, !isActive)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { value in
                    value.foregroundStyle(currentPriceColor)
                }
            if viewModel.needsSpotPriceRetry {
                HStack(spacing: 6) {
                    if let quote = viewModel.spotQuote {
                        Text(quote.date, style: .time).foregroundStyle(DSColor.textSecondary)
                    }
                    Button("Retry") { Task { await viewModel.retry() } }
                        .accessibilityIdentifier("crypto.spot.retry")
                }
                .font(.caption2)
            }
        }
    }

    private var currentPriceLabel: String {
        if viewModel.usesUSReferencePrice {
            return viewModel.hasWindowClosed || viewModel.isSpotPriceStale ? "Last US reference price" : "US reference price"
        }
        if viewModel.hasWindowClosed {
            return viewModel.priceWindow?.completed == true ? "Closing price" : "Last available price"
        }
        return viewModel.isSpotPriceStale ? "Last available price" : "Current"
    }

    /// The live price's colour: green while it's at or above the window's open, red once
    /// it falls below, using the window's opening price as the direction reference.
    private var currentPriceColor: Color {
        guard !viewModel.hasWindowClosed || viewModel.hasSettled, let priceIsUp else {
            return DSColor.textPrimary
        }
        return priceIsUp ? DSColor.cryptoUp : DSColor.cryptoDown
    }

    private var priceIsUp: Bool? {
        guard !viewModel.usesUSReferencePrice,
              let current = viewModel.inspectedSpotPrice ?? viewModel.currentPrice, let target = viewModel.priceToBeat else { return nil }
        return current >= target
    }

    /// The settled result in place of the countdown: which side the window finished on.
    @ViewBuilder
    private func settlementLabel(_ settlement: BTCLiveViewModel.Settlement) -> some View {
        switch settlement {
        case .up:
            Text("Up won").font(DSFont.headline).foregroundStyle(DSColor.cryptoUp)
        case .down:
            Text("Down won").font(DSFont.headline).foregroundStyle(DSColor.cryptoDown)
        case .undetermined:
            Text("Awaiting resolution").font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
        }
    }
}

// MARK: - Quick bet

/// All price/header children keep their identity while their measured frames interpolate.
/// Layout always reserves the current expanded measurements inside the scroll content.
/// Only the visible children and their background fold, preserving the scroll extent.
private struct CryptoPriceHeaderLayout: Layout {
    var progress: Double
    let hasIcon: Bool

    private func frames(width totalWidth: CGFloat, subviews: Subviews) -> (height: CGFloat, frames: [CGRect]) {
        let width = max(1, totalWidth - 2 * DSLayout.margin)
        let title = subviews[0].sizeThatFits(.init(width: max(1, width - (hasIcon ? 68 : 0)), height: nil))
        let compactTitle = subviews[1].sizeThatFits(.init(width: max(1, width - (hasIcon ? 56 : 0)), height: nil))
        let target = subviews[2].sizeThatFits(.init(width: width, height: nil))
        let current = subviews[3].sizeThatFits(.init(width: width, height: nil))
        let statusWidth = min(width / 2, max(58, subviews[4].sizeThatFits(.unspecified).width))
        let status = subviews[4].sizeThatFits(.init(width: statusWidth, height: nil))
        let visible = CryptoPriceHeaderGeometry.resolve(width: width, progress: progress, hasIcon: hasIcon,
                                                       identity: title, compactTitle: compactTitle,
                                                       target: target, current: current, status: status)
        // currentPrice hides its 16 pt caption as it folds. Recover its expanded
        // measurement without rendering another price/countdown view or caching old sizes.
        let expandedCurrent = CGSize(width: current.width, height: current.height + 16 * CGFloat(progress))
        let expanded = CryptoPriceHeaderGeometry.resolve(width: width, progress: 0, hasIcon: hasIcon,
                                                        identity: title, compactTitle: compactTitle,
                                                        target: target, current: expandedCurrent, status: status)
        let failure = subviews[6].sizeThatFits(.init(width: width, height: nil))
        let failureSpacing: CGFloat = failure.height > 0 ? 8 : 0
        let visibleHeight = visible.height + failureSpacing + failure.height + 16
        let reservedHeight = expanded.height + failureSpacing + failure.height + 16
        var rectangles = visible.frames.map { $0.offsetBy(dx: DSLayout.margin, dy: 8) }
        rectangles.append(CGRect(x: DSLayout.margin, y: 8 + visible.height + failureSpacing,
                                 width: width, height: failure.height))
        rectangles.append(CGRect(x: 0, y: 0, width: totalWidth, height: visibleHeight))
        rectangles.append(CGRect(x: DSLayout.margin, y: visibleHeight - 0.5, width: width, height: 0.5))
        return (reservedHeight, rectangles)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 350
        return .init(width: width, height: frames(width: width, subviews: subviews).0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rectangles = frames(width: bounds.width, subviews: subviews).1
        for (index, rect) in rectangles.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                                  anchor: .topLeading, proposal: .init(width: rect.width, height: rect.height))
        }
    }
}

private struct CryptoTargetPrice: View {
    let value: Decimal?
    let pointSize: CGFloat
    @State private var retainsPending: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(value: Decimal?, pointSize: CGFloat) {
        self.value = value
        self.pointSize = pointSize
        _retainsPending = State(initialValue: value == nil)
    }
    var body: some View {
        ZStack(alignment: .leading) {
            TargetPriceSlotRoller(value: value, pointSize: pointSize)
                .foregroundStyle(DSColor.textPrimary).opacity(value == nil ? 0 : 1)
            if retainsPending {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("Waiting for opening price").font(.caption2)
                        .foregroundStyle(DSColor.textSecondary).lineLimit(2)
                }
                .frame(maxWidth: 140, alignment: .leading)
                .opacity(value == nil ? 1 : 0)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: value == nil)
        .task(id: value == nil) {
            if value == nil { retainsPending = true; return }
            if !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            guard !Task.isCancelled, value != nil else { return }
            retainsPending = false
        }
    }
}

/// Two pinned direction keys open the amount-entry trade sheet.
struct BTCLiveQuickBetSection: View {
    let viewModel: BTCLiveViewModel
    let onNextWindow: (() -> Void)?

    var body: some View {
        if viewModel.hasWindowClosed {
            Button(action: { onNextWindow?() }) {
                Text(onNextWindow == nil ? "This window has closed" : "Next window \u{2192}")
                    .font(DSFont.headline)
                    .foregroundStyle(onNextWindow == nil ? DSColor.textSecondary : DSColor.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DSLayout.spacing)
            }
            .buttonStyle(DSRaisedButtonStyle(face: DSColor.surfaceElevated, lip: DSLip.surface,
                                            cornerRadius: DSLayout.cardRadius, depth: DSDepth.medium))
            .disabled(onNextWindow == nil)
        } else {
            HStack(spacing: 8) {
                sideButton(.up, title: "Up", probability: viewModel.upProbability, tint: DSColor.cryptoUp)
                sideButton(.down, title: "Down", probability: viewModel.downProbability, tint: DSColor.cryptoDown)
            }
        }
    }

    private func sideButton(_ side: BTCLiveViewModel.BetSide, title: String,
                            probability: Decimal?, tint: Color) -> some View {
        ProbabilityButton(price: probability, solidColor: tint,
                          solidLipColor: side == .up ? DSColor.cryptoUpLip : DSColor.cryptoDownLip, showsMultiplier: false,
                          title: title, layout: .trade) {
            viewModel.trade(side)
        }
        .frame(maxWidth: .infinity)
        .disabled(!viewModel.canTrade(side))
    }
}

// MARK: - Order book

/// The live order book section showing bid/ask depth and spread for the active asset.
struct BTCLiveOrderbookSection: View {
    let viewModel: BTCLiveViewModel
    @Environment(\.orderbookFactory) private var orderbookFactory

    var body: some View {
        if let factory = orderbookFactory {
            OrderbookView(viewModel: factory(viewModel.assetID))
        }
    }
}

// MARK: - Recent trades

/// The recent-trades list (up to 8 rows), hidden entirely when there are no trades.
/// Reads `recentTrades`, refreshed by a 5-second poll.
struct BTCLiveTradesTicker: View {
    let viewModel: BTCLiveViewModel

    var body: some View {
        if !viewModel.recentTrades.isEmpty {
            DSCard {
                VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
                    Text("Recent trades")
                        .font(DSFont.headline)
                        .foregroundStyle(DSColor.textPrimary)
                    ForEach(viewModel.recentTrades.prefix(8)) { trade in
                        HStack {
                            Text(trade.side == .buy ? "Buy" : "Sell")
                                .font(DSFont.caption)
                                .foregroundStyle(trade.side == .buy ? DSColor.positive : DSColor.negative)
                            Text(trade.outcome)
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.textSecondary)
                            Spacer()
                            Text(LiveFormat.cents(trade.price))
                                .font(DSFont.priceSmall)
                                .foregroundStyle(DSColor.textPrimary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Formatting

/// Display formatting for the BTC live screen. `Decimal` stays domain-side; `Double` and
/// label strings only exist here, shared by `BTCLiveView` and the section views above.
enum LiveFormat {
    /// Clamps a domain `Decimal` price into a 0…1 `Double` for the probability chart's axis.
    static func fraction(_ value: Decimal) -> Double {
        min(1, max(0, NSDecimalNumber(decimal: value).doubleValue))
    }

    /// Converts a dollar `Decimal` to an unclamped `Double` for the spot-price charts.
    static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    /// Formats a 0…1 price as a whole-cent label (e.g. "62¢").
    static func cents(_ value: Decimal) -> String {
        "\(Int((fraction(value) * 100).rounded()))¢"
    }

    /// Formats an optional cents value for a quick-bet button, showing "--" when unknown.
    static func centsButton(_ cents: Int?) -> String {
        cents.map { "\($0)¢" } ?? "--"
    }

    /// Formats a dollar `Decimal` as USD (e.g. "$63,945.94", "$0.048650").
    static func usd(_ value: Decimal) -> String {
        let magnitude = abs(value)
        let digits = magnitude >= 10 ? 2 : magnitude >= 1 ? 4 : magnitude >= Decimal(string: "0.001")! ? 6 : 8
        return value.formatted(.currency(code: "USD").precision(.fractionLength(digits)))
    }

    /// Formats a dollar `Decimal` as whole dollars (e.g. "$21") — the stake tiles' payout,
    /// where cents are noise on a number the user is only sizing up.
    static func wholeUSD(_ value: Decimal) -> String {
        wholeUSDFormatter.string(from: NSDecimalNumber(decimal: value)) ?? "$--"
    }

    /// Formats a signed dollar delta with an arrow (e.g. "▲$15", "▼$8").
    static func delta(_ value: Decimal) -> String {
        let magnitude = usd(abs(value))
        return value >= 0 ? "▲\(magnitude)" : "▼\(magnitude)"
    }

    /// A compact y-axis price label — grouped thousands, no currency symbol or cents, so it
    /// fits a fixed-width axis gutter at every band this chart will ever show.
    static func axis(_ value: Double?) -> String {
        guard let value else { return "" }
        return axisFormatter.string(from: NSNumber(value: value)) ?? ""
    }

    /// A shared USD currency formatter for `usd`/`delta`.
    private static let usdFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return formatter
    }()

    /// A shared whole-dollar currency formatter for `wholeUSD`.
    private static let wholeUSDFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    /// A shared grouped-decimal formatter for `axis`.
    private static let axisFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()
}
