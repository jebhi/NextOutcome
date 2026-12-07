import SwiftUI
import Foundation
import MarketsDomain
import TradingDomain
import TradingPresentation
import DesignSystem

public struct PerpetualPaperTradeSheet: View {
    private let market: PerpetualMarket
    @Environment(\.paperAccount) private var account
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tradeSheetDismiss) private var dismissTradeSheet
    @Environment(\.scenePhase) private var scenePhase
    @State private var direction: PaperPerpetualSide
    @State private var amount = "100"
    @State private var leverage: Double = 1
    @State private var takeProfitEnabled = false
    @State private var stopLossEnabled = false
    @State private var takeProfitInput = ""
    @State private var stopLossInput = ""
    @State private var quote: PaperQuote?
    @State private var message: String?
    @State private var fill: PaperFill?
    @State private var isSubmitting = false
    @State private var presentationActive = false
    @State private var presentationGeneration = 0
    @ScaledMetric(relativeTo: .largeTitle) private var quoteFont: CGFloat = 32

    public init(market: PerpetualMarket, initialDirection: PaperPerpetualSide = .long) {
        self.market = market
        self._direction = State(initialValue: initialDirection)
    }

    private var instrument: PaperInstrument {
        PaperInstrument(marketID: "perp:\(market.id)", assetID: String(market.id),
                        title: market.symbol, outcome: direction == .long ? "Long" : "Short", kind: .perpetual)
    }
    private var margin: Decimal { parsed(amount) ?? 0 }
    private var multiplier: Int { Int(leverage.rounded()) }
    private var order: PaperPerpetualOrder {
        PaperPerpetualOrder(instrument: instrument, side: direction, marginUSD: margin, leverage: multiplier,
                            takeProfitPrice: takeProfitEnabled ? parsed(takeProfitInput) : nil,
                            stopLossPrice: stopLossEnabled ? parsed(stopLossInput) : nil)
    }
    private var currentPrice: Decimal? {
        guard let quote, quote.isFresh(), let price = quote.indicativePrice, price.isFinite, price > 0 else { return nil }
        return price
    }
    private var directionColor: Color { direction == .long ? DSColor.positive : DSColor.negative }
    private var openingFee: Decimal? { currentPrice.map { order.estimatedOpeningFee(markPrice: $0) } }
    private var liquidationPrice: Decimal? { currentPrice.flatMap { order.estimatedLiquidationPrice(markPrice: $0) } }
    private var estimatedQuantity: Decimal? {
        guard let currentPrice, margin > 0 else { return nil }
        var value = margin * Decimal(multiplier) / currentPrice, rounded = Decimal()
        NSDecimalRound(&rounded, &value, 8, .down)
        return rounded
    }
    private var notional: Decimal? {
        guard let quantity = estimatedQuantity, let currentPrice else { return nil }
        return quantity * currentPrice
    }
    private var validationMessage: String? {
        guard margin > 0, margin <= 100_000 else { return "Enter a valid perpetual margin amount and current mark price." }
        if takeProfitEnabled, parsed(takeProfitInput) == nil { return "Enter a take-profit trigger price." }
        if stopLossEnabled, parsed(stopLossInput) == nil { return "Enter a stop-loss trigger price." }
        guard let currentPrice else { return nil }
        do { try order.validate(markPrice: currentPrice) }
        catch { return error.localizedDescription }
        if margin + (openingFee ?? 0) > (account?.account?.cashUSD ?? 0) { return "Not enough simulated cash." }
        return nil
    }
    private var canSubmit: Bool {
        account != nil && currentPrice != nil && validationMessage == nil && !isSubmitting
            && account?.isBusy != true && fill == nil
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                navigationRow
                if let fill { receipt(fill) }
                else {
                    quoteHeader
                    directionPicker
                    marginEntry
                    leverageControl
                    riskControls
                    estimates
                    if let message = message ?? validationMessage {
                        Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(DSColor.negative)
                    }
                    Text("Isolated margin · 0.05% taker fee · No funding")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                    Text("Automatic exits run only while the app is active. In the background they pause; returning checks available price history.")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DSColor.background)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .tradeSheetDismissDisabled(isSubmitting)
        #if os(iOS)
        .background(TradeSheetVisibilityObserver(onChange: setPresentationActive,
                                                canDismiss: { !isSubmitting }))
        #else
        .onAppear { setPresentationActive(true) }
        .onDisappear { setPresentationActive(false) }
        #endif
        .safeAreaInset(edge: .bottom) {
            if fill == nil {
                SlideToConfirm(slideTitle, amountText: money(margin), isEnabled: canSubmit, isBusy: isSubmitting,
                               hasEmptyAmount: margin == 0, tint: directionColor,
                               validate: { canSubmit }) {
                    Task { await submit() }
                }
                .id(direction.rawValue)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(DSColor.background)
            }
        }
        .task(id: "\(scenePhase == .active)-\(fill != nil)-\(isSubmitting)-\(presentationGeneration)") {
            guard scenePhase == .active, presentationActive, fill == nil, !isSubmitting else { return }
            let generation = presentationGeneration
            await account?.reload()
            while !Task.isCancelled && presentationActive && generation == presentationGeneration && fill == nil && !isSubmitting {
                do {
                    guard let account else { message = "The simulated account is unavailable."; return }
                    let next = try await account.quote(instrument, action: .buy)
                    guard !Task.isCancelled, presentationActive, generation == presentationGeneration else { return }
                    quote = next; message = nil
                } catch {
                    guard !Task.isCancelled, presentationActive, generation == presentationGeneration else { return }
                    quote = nil; message = error.localizedDescription
                }
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }

    private func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        presentationGeneration += 1
    }

    private var navigationRow: some View {
        HStack {
            Button { close() } label: { Image(systemName: "xmark").frame(width: 24, height: 24) }
                .buttonStyle(.glass).accessibilityLabel("Close").disabled(isSubmitting)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(market.symbol).font(.headline)
                Text("Simulated perpetual").font(.caption).foregroundStyle(DSColor.textSecondary)
            }
        }
    }

    private var quoteHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Current mark price").font(.caption).foregroundStyle(DSColor.textSecondary)
            if let currentPrice {
                GlyphMotionNumber(value: currentPrice, pointSize: quoteFont, weight: .bold, role: .counter,
                                  format: .currencyPrecision(6), alignment: .leading)
            } else { Text("Waiting for current quotes").font(.headline).foregroundStyle(DSColor.textSecondary) }
            if let cash = account?.account?.cashUSD {
                Text("\(cash, format: .currency(code: "USD")) available").font(.caption).foregroundStyle(DSColor.textSecondary)
            }
        }
    }

    private var directionPicker: some View {
        Picker("Direction", selection: $direction) {
            Text("Long").tag(PaperPerpetualSide.long)
            Text("Short").tag(PaperPerpetualSide.short)
        }.pickerStyle(.segmented).tint(directionColor)
            .disabled(isSubmitting).onChange(of: direction) { _, _ in message = nil }
    }

    private var marginEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Margin (USD)").font(.subheadline.weight(.semibold))
            HStack(spacing: 6) {
                Text("$").font(.title2.weight(.bold)).foregroundStyle(DSColor.textSecondary)
                TextField("100", text: $amount)
                    .font(.title2.weight(.bold)).monospacedDigit()
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
            }
            .padding(14)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(isSubmitting).onChange(of: amount) { _, _ in message = nil }
        }
    }

    private var leverageControl: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Leverage").font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 1) {
                    GlyphMotionNumber(value: Decimal(multiplier), pointSize: 17, role: .odds, format: .integer, width: 32)
                    Text("×").font(.headline)
                }.foregroundStyle(directionColor)
            }
            Slider(value: $leverage, in: 1...100, step: 1).tint(directionColor)
                .accessibilityLabel("Leverage").accessibilityValue("\(multiplier)×")
                .disabled(isSubmitting).onChange(of: leverage) { _, _ in message = nil }
            HStack {
                Text("1×"); Spacer(); Text("25×"); Spacer(); Text("50×"); Spacer(); Text("100×")
            }.font(.caption).foregroundStyle(DSColor.textSecondary).accessibilityHidden(true)
        }
    }

    private var riskControls: some View {
        VStack(spacing: 16) {
            riskInput("Take profit", enabled: $takeProfitEnabled, value: $takeProfitInput)
            riskInput("Stop loss", enabled: $stopLossEnabled, value: $stopLossInput)
        }
        .disabled(isSubmitting)
    }

    private func riskInput(_ title: LocalizedStringKey, enabled: Binding<Bool>, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: enabled) { Text(title).font(.subheadline.weight(.semibold)) }.tint(DSColor.accent)
            if enabled.wrappedValue {
                HStack {
                    Text("$").foregroundStyle(DSColor.textSecondary)
                    TextField("Trigger price", text: value)
                        .monospacedDigit()
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                }
                .padding(12).background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .onChange(of: enabled.wrappedValue) { _, _ in message = nil }
        .onChange(of: value.wrappedValue) { _, _ in message = nil }
    }

    private var estimates: some View {
        VStack(spacing: 12) {
            animatedEstimate("Estimated position value", value: notional)
            animatedEstimate("Estimated quantity", value: estimatedQuantity, format: .decimalPrecision(8))
            animatedEstimate("Opening fee", value: openingFee)
            animatedEstimate("Margin + opening fee", value: openingFee.map { margin + $0 })
            HStack(alignment: .firstTextBaseline) {
                Text("Estimated liquidation price")
                Spacer()
                if let liquidationPrice {
                    GlyphMotionNumber(value: liquidationPrice, pointSize: 13, role: .counter,
                                      format: .currencyPrecision(6), width: 170, alignment: .trailing)
                        .foregroundStyle(DSColor.negative)
                } else {
                    Text(LocalizedStringKey(currentPrice != nil && margin > 0 && direction == .long && multiplier == 1 ? "None at 1× long" : "—"))
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
        }.font(.subheadline)
    }

    private var slideTitle: LocalizedStringKey {
        direction == .long ? "Slide to simulate long" : "Slide to simulate short"
    }

    private func submit() async {
        guard canSubmit, let account else { return }
        let requested = order
        isSubmitting = true; message = nil
        defer { isSubmitting = false }
        do { fill = try await account.openPerpetual(requested) }
        catch { message = error.localizedDescription; quote = nil }
    }

    private func receipt(_ fill: PaperFill) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(DSColor.positive)
                .frame(maxWidth: .infinity)
            Text("Simulated fill saved").font(.title2.bold()).frame(maxWidth: .infinity)
            Text("Simulated fill saved on this device.").font(.caption).foregroundStyle(DSColor.textSecondary)
            if let terms = fill.perpetual {
                LabeledContent("Direction", value: String(localized: terms.side == .long ? "Long" : "Short"))
                LabeledContent("Leverage", value: "\(terms.leverage)×")
                LabeledContent("Margin (USD)", value: money(terms.marginUSD))
                LabeledContent("Opening fee", value: money(terms.feeUSD))
            }
            LabeledContent("Quantity", value: quantity(fill.quantity))
            LabeledContent("Average execution price", value: money(fill.averagePrice))
            LabeledContent("Virtual cash spent", value: money(fill.amountUSD))
            if let position = account?.account?.positions.first(where: { $0.id == fill.instrument.id })?.perpetual {
                LabeledContent("Estimated liquidation price", value: position.liquidationPrice.map(money) ?? String(localized: "None at 1× long"))
                if let tp = position.takeProfitPrice { LabeledContent("Take profit", value: money(tp)) }
                if let sl = position.stopLossPrice { LabeledContent("Stop loss", value: money(sl)) }
            }
            Button("Done") { close() }.buttonStyle(.glassProminent).frame(maxWidth: .infinity)
        }.padding(.top, 16)
    }

    private func close() {
        guard !isSubmitting else { return }
        if dismissTradeSheet.isPresented { dismissTradeSheet() }
        else { dismiss() }
    }

    private func parsed(_ text: String) -> Decimal? {
        let separator = Locale.current.decimalSeparator ?? "."
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: separator, with: ".")
        guard normalized.range(of: "^-?[0-9]+(?:\\.[0-9]*)?$", options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")), value.isFinite else { return nil }
        return value
    }
    private func animatedEstimate(_ title: LocalizedStringKey, value: Decimal?,
                                  format: GlyphNumberFormat = .currencyPrecision(6)) -> some View {
        LabeledContent {
            if let value {
                GlyphMotionNumber(value: value, pointSize: 13, role: .counter, format: format,
                                  width: 170, alignment: .trailing)
            } else { Text("—") }
        } label: { Text(title) }
    }
    private func money(_ value: Decimal) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2...6)))
    }
    private func quantity(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(0...8)))
    }
}
