import SwiftUI
import TradingDomain
import DesignSystem

public struct PaperPositionsView: View {
    private let marketID: String?
    private let refreshesMarks: Bool
    @Environment(\.paperAccount) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var closing: String?
    @State private var message: String?
    public init(marketID: String? = nil, refreshesMarks: Bool = true) {
        self.marketID = marketID
        self.refreshesMarks = refreshesMarks
    }
    private var positions: [PaperPosition] {
        (model?.account?.positions ?? []).filter { marketID == nil || $0.instrument.marketID == marketID }
    }
    public var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            Text("Simulated positions").font(.headline)
            if positions.isEmpty {
                Text("No simulated positions yet.").font(.caption).foregroundStyle(DSColor.textSecondary)
            }
            ForEach(positions) { position in
                VStack(alignment: .leading, spacing: 6) {
                    Text(position.instrument.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(LocalizedStringKey(position.instrument.outcome)).font(.caption).foregroundStyle(DSColor.textSecondary)
                    if let perpetual = position.perpetual {
                        PerpetualPositionMetrics(position: perpetual)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(quantity(position.quantity)) units · average \(money(position.averagePrice))")
                            if let mark = model?.currentMark(position.id) {
                                Text("Value \(money(position.equity(at: mark))) · P&L \(money(position.unrealizedPnL(at: mark)))")
                            } else { Text("Waiting for current quotes") }
                        }.font(.caption).foregroundStyle(DSColor.textSecondary)
                        Button { closing = position.id } label: {
                            Text("Close position")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                            .buttonStyle(.bordered)
                            .tint(DSColor.textPrimary)
                            .accessibilityIdentifier("paper.close.\(position.id)")
                            .disabled(model?.isBusy == true)
                    }
                }.padding(.vertical, 8)
                Divider()
            }
            if let message { Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(DSColor.negative) }
        }
        .confirmationDialog("Close this simulated position?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }), titleVisibility: .visible, presenting: closing) { id in
            Button("Close position") {
                closing = nil
                Task {
                    do { _ = try await model?.sell(id); message = nil }
                    catch { message = error.localizedDescription }
                }
            }
        } message: { _ in Text("A new public quote is fetched before filling the simulated sale.") }
        .task(id: refreshesMarks && scenePhase == .active) {
            guard refreshesMarks, scenePhase == .active else { return }
            await model?.reload()
            while !Task.isCancelled {
                await model?.refreshMarks()
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
            }
        }
    }
}
public struct PaperHistoryView: View {
    @Environment(\.paperAccount) private var model
    public init() {}
    public var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text("Simulated trade history").font(.headline)
            if model?.account?.fills.isEmpty != false {
                Text("No simulated fills yet.").font(.caption).foregroundStyle(DSColor.textSecondary)
            }
            ForEach(Array((model?.account?.fills ?? []).prefix(100))) { fill in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(LocalizedStringKey(fill.settlement ? "Settlement" : fill.action == .buy ? "Buy" : "Sell")).fontWeight(.semibold)
                        Text(LocalizedStringKey(fill.instrument.outcome)).lineLimit(1)
                        Spacer()
                        Text(money(fill.amountUSD)).monospacedDigit()
                    }
                    Text(fill.instrument.title).lineLimit(1)
                    if let perpetual = fill.perpetual {
                        HStack(spacing: 6) {
                            Text(LocalizedStringKey(perpetual.side == .long ? "Long" : "Short"))
                            Text("\(perpetual.leverage)×")
                            Spacer()
                            Text("Fee \(money(perpetual.feeUSD))")
                        }
                        if let trigger = perpetual.riskTrigger {
                            Text(LocalizedStringKey(trigger == .liquidation ? "Liquidation" : trigger == .takeProfit ? "Take profit" : "Stop loss"))
                            if let price = perpetual.triggerPrice {
                                Text("Trigger \(money(price)) · Executed \(money(fill.averagePrice))")
                            }
                        }
                    }
                    Text("\(quantity(fill.quantity)) units · \(fill.date.formatted(date: .abbreviated, time: .shortened))")
                    if fill.action == .sell { Text("Realized P&L \(money(fill.realizedPnL))") }
                }.font(.caption).foregroundStyle(DSColor.textSecondary)
                Divider()
            }
        }
    }
}
private struct PerpetualPositionMetrics: View {
    let position: PaperPerpetualPosition
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(LocalizedStringKey(position.side == .long ? "Long" : "Short"))
                    .foregroundStyle(position.side == .long ? DSColor.positive : DSColor.negative)
                Text("\(position.leverage)×")
                Text("Isolated")
                Spacer()
            }
            LabeledContent("Margin", value: money(position.marginUSD))
            LabeledContent("Liquidation price", value: position.liquidationPrice.map(money) ?? "—")
            if let takeProfit = position.takeProfitPrice { LabeledContent("Take profit", value: money(takeProfit)) }
            if let stopLoss = position.stopLossPrice { LabeledContent("Stop loss", value: money(stopLoss)) }
        }.font(.caption).foregroundStyle(DSColor.textSecondary)
    }
}
private func money(_ value: Decimal) -> String { value.formatted(.currency(code: "USD").precision(.fractionLength(2...4))) }
private func quantity(_ value: Decimal) -> String { value.formatted(.number.precision(.fractionLength(0...6))) }
