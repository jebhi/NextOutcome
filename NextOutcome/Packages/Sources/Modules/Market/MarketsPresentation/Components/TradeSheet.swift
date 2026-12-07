import SwiftUI
import DesignSystem
import MarketsDomain
import TradingDomain
import TradingPresentation
#if os(iOS)
import UIKit
#endif

/// The market purchase flow follows the reference: amount, depth-based payout and a reversible slide.
public struct TradeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tradeSheetDismiss) private var tradeSheetDismiss
    @Environment(\.paperAccount) private var account
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: TradeSheetViewModel
    @ScaledMetric(relativeTo: .largeTitle) private var amountFont: CGFloat = 72
    @ScaledMetric(relativeTo: .title3) private var payoutFont: CGFloat = 20

    public init(viewModel: TradeSheetViewModel) { self._viewModel = State(initialValue: viewModel) }

    public var body: some View {
        VStack(spacing: 0) {
            navigationRow
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 12)
                .accessibilityIdentifier("trade.navigation")
            ScrollView {
                VStack(spacing: 18) {
                    marketHeader
                    if viewModel.phase == .success, let fill = viewModel.fill { receipt(fill) }
                    else { purchaseEntry }
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(DSColor.background)
        #if os(iOS)
        .background(TradeSheetVisibilityObserver(onChange: viewModel.setPresentationActive,
                                                canDismiss: { viewModel.phase != .submitting }))
        #endif
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .tradeSheetDismissDisabled(viewModel.phase == .submitting)
        .task(id: "\(viewModel.instrument?.id ?? "")-\(viewModel.action.rawValue)-\(viewModel.phase)-\(scenePhase == .active)") {
            viewModel.prepare(account)
            guard scenePhase == .active, viewModel.phase == .entering else { return }
            await account?.reload()
            while !Task.isCancelled && viewModel.phase == .entering {
                await viewModel.refreshQuote()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }

    private var navigationRow: some View {
        HStack {
            Button { close() } label: { Image(systemName: "xmark").frame(width: 24, height: 24) }
                .buttonStyle(.glass).accessibilityLabel("Close")
                .disabled(viewModel.phase == .submitting)
            Spacer()
            Menu {
                Button {} label: { Label("Market", systemImage: "checkmark.square.fill") }
                if viewModel.heldQuantity > 0 {
                    Button { viewModel.setAction(viewModel.action == .buy ? .sell : .buy) } label: {
                        Text(LocalizedStringKey(viewModel.action == .buy ? "Sell current position" : "Buy"))
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text("Market").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }.frame(minHeight: 32)
            }.buttonStyle(.glass).disabled(viewModel.phase != .entering)
        }
    }

    private var marketHeader: some View {
        HStack(spacing: 12) {
            CardIcon(url: viewModel.market.imageURL)
            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.market.question).font(.subheadline.weight(.medium))
                    .foregroundStyle(DSColor.textSecondary).lineLimit(2)
                Text(viewModel.market.groupItemTitle ?? viewModel.outcomeTitle)
                    .font(.headline).foregroundStyle(DSColor.textPrimary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var purchaseEntry: some View {
        let payout = viewModel.payoutValue
        return VStack(spacing: 16) {
            VStack(spacing: 6) {
                CurrencyInputNumber(input: viewModel.entryInput, prefix: viewModel.entryPrefix,
                    maxDecimals: viewModel.entryMaxDecimals, pointSize: amountFont,
                    isActive: viewModel.phase == .entering, expands: true)
                    .zIndex(2)
                    .accessibilityLabel(viewModel.action == .buy ? "Virtual dollars" : "Quantity to sell")
                    .accessibilityIdentifier("trade.amount")
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(viewModel.action == .buy ? "to win" : "Estimated proceeds"))
                        .foregroundStyle(DSColor.textSecondary)
                    GlyphMotionNumber(value: payout, pointSize: payoutFont, role: .payout, alignment: .leading)
                        .foregroundStyle(payout == nil ? DSColor.textSecondary : DSColor.positive)
                        .accessibilityLabel(viewModel.action == .buy ? "To win" : "Estimated proceeds")
                        .accessibilityIdentifier("trade.payout")
                    Image(systemName: "info.circle.fill").font(.caption).foregroundStyle(DSColor.textSecondary)
                        .accessibilityLabel("Based on the current public order book. A winning share pays $1.")
                }.font(.title3.weight(.semibold)).lineLimit(1)
                Picker("Outcome", selection: Binding(get: { viewModel.side }, set: viewModel.setSide)) {
                    Text(LocalizedStringKey(viewModel.firstOutcomeTitle)).tag(Side.yes)
                    Text(LocalizedStringKey(viewModel.secondOutcomeTitle)).tag(Side.no)
                }.pickerStyle(.segmented).frame(maxWidth: 280)
                    .disabled(viewModel.phase != .entering)
            }.padding(.top, 24).padding(.bottom, 12)

            HStack(spacing: 10) {
                if let cash = viewModel.cashUSD { Text("\(cash, format: .currency(code: "USD")) available") }
                else { Text("Simulated cash") }
                Text("|").accessibilityHidden(true)
                if let price = viewModel.executionPrice {
                    HStack(spacing: 6) {
                        Text("Odds")
                        ProbabilityReadout(price: price, size: .compact, showsMultiplier: false, continuous: true)
                    }
                } else { Text("Waiting for current quotes") }
            }.font(.caption.weight(.medium)).foregroundStyle(DSColor.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.65)

            if let message = entryMessage {
                Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(DSColor.negative)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            if viewModel.action == .buy {
                HStack(spacing: 14) {
                    ForEach([5, 10, 25], id: \.self) { amount in
                        Button("+$\(amount)") { viewModel.addAmount(amount) }
                            .font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                            .buttonStyle(.plain).foregroundStyle(DSColor.textSecondary)
                    }
                }
            } else {
                Button("Sell all") { viewModel.sellAll() }.buttonStyle(.glass)
            }

            DSNumberPad(secondaryKey: .decimal, appearance: .plain, onDigit: viewModel.appendDigit,
                        onSecondary: viewModel.appendDecimal, onBackspace: viewModel.backspace, onClear: viewModel.clear)
                .disabled(viewModel.phase != .entering)
            SlideToConfirm(slideTitle, amountText: viewModel.entryDisplay,
                           amountInput: viewModel.entryInput, amountPrefix: viewModel.entryPrefix,
                           amountMaxDecimals: viewModel.entryMaxDecimals,
                           isEnabled: viewModel.isConfirmEnabled, isBusy: viewModel.phase == .submitting,
                           hasEmptyAmount: viewModel.phase == .entering && viewModel.amountUSD == 0 && !viewModel.sellsAll,
                           validate: { viewModel.isConfirmEnabled }) {
                Task { await viewModel.confirm() }
            }.id("\(viewModel.instrument?.id ?? "")-\(viewModel.action.rawValue)")
            Text("Final cost may vary").font(.caption).foregroundStyle(DSColor.textSecondary)
        }
    }

    private var slideTitle: LocalizedStringKey {
        viewModel.action == .buy ? "Slide to simulate buy" : "Slide to simulate sell"
    }

    private var entryMessage: String? {
        if let error = viewModel.errorMessage { return error }
        guard viewModel.amountUSD > 0, viewModel.quoteIsFresh else { return nil }
        if viewModel.action == .buy, viewModel.amountUSD > (viewModel.cashUSD ?? 0) { return "Not enough simulated cash." }
        if viewModel.estimatedFill == nil { return "There is not enough current public liquidity for this simulated fill." }
        return nil
    }

    private func receipt(_ fill: PaperFill) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(DSColor.positive)
            Text("Simulated fill saved").font(.title2.bold())
            Text(LocalizedStringKey(viewModel.successCaption)).font(.caption).foregroundStyle(DSColor.textSecondary)
            LabeledContent("Quantity", value: fill.quantity.formatted(.number.precision(.fractionLength(0...8))))
            LabeledContent(LocalizedStringKey(fill.action == .buy ? "Virtual cash spent" : "Virtual cash received"), value: currency(fill.amountUSD))
            LabeledContent("Average execution price", value: currency(fill.averagePrice))
            if fill.action == .sell { LabeledContent("Realized P&L", value: currency(fill.realizedPnL)) }
            Button("Done") { close() }.buttonStyle(.glassProminent)
        }.padding(.top, 60)
    }

    private func currency(_ value: Decimal) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    private func close() {
        guard viewModel.phase != .submitting else { return }
        if tradeSheetDismiss.isPresented { tradeSheetDismiss() }
        else { dismiss() }
    }
    private static func oddsColor(_ percentage: Double) -> Color {
        // A continuous band matches the supplied yellow 44/69/95 and gray 33 reference.
        let blend = min(1, max(0, (percentage - 34) / 10))
        return Color(red: 0.55 + 0.43 * blend, green: 0.56 + 0.24 * blend, blue: 0.58 - 0.33 * blend)
    }
}

#if os(iOS)
/// Native appearance and the custom driver's cancellation callback share the
/// view model's idempotent visibility gate.
struct TradeSheetVisibilityObserver: UIViewControllerRepresentable {
    let onChange: (Bool) -> Void
    let canDismiss: () -> Bool
    @Environment(\.tradeSheetPresentationControl) private var control

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onChange = onChange
        updateControl()
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onChange = onChange
        updateControl()
    }

    private func updateControl() {
        control?.condition = canDismiss
        control?.presentationActiveChanged = onChange
    }

    final class Controller: UIViewController {
        var onChange: ((Bool) -> Void)?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onChange?(true)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            onChange?(false)
        }
    }
}
#endif
