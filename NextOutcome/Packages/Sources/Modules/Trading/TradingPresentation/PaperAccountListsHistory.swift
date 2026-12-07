import SwiftUI
import TradingDomain
import DesignSystem

public enum PaperAccountHistoryFooter: Equatable {
    case automatic, none, loading, empty, error(String), message(String), retained(String), retainedEmpty(String)
}

public struct PaperAccountHistoryList: View {
    public var previewFills: [PaperFill]?
    public var previewFooter: PaperAccountHistoryFooter
    @Environment(\.paperAccount) private var model
    @Environment(\.locale) private var locale
    @State private var inspectedFill: PaperFill?

    public init(previewFills: [PaperFill]? = nil,
                previewFooter: PaperAccountHistoryFooter = .automatic) {
        self.previewFills = previewFills
        self.previewFooter = previewFooter
    }

    private var strings: PaperAccountListStrings { PaperAccountListStrings(locale) }
    private var fills: [PaperFill] {
        let source = previewFills ?? model?.account?.fills ?? []
        return source.enumerated().sorted {
            $0.element.date == $1.element.date ? $0.offset < $1.offset : $0.element.date > $1.element.date
        }.map(\.element)
    }

    public var body: some View {
        VStack(spacing: 0) {
            ForEach(fills) { fill in
                PaperAccountHistoryRow(fill: fill, strings: strings) {
                    inspectedFill = fill
                }
            }
            historyFooter
        }
        .foregroundStyle(DSColor.textPrimary)
        .sheet(item: $inspectedFill) { fill in
            PaperAccountHistoryDetailSheet(fill: fill, strings: strings)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder private var historyFooter: some View {
        if previewFooter != .automatic {
            switch previewFooter {
            case .automatic, .none:
                EmptyView()
            case .loading:
                PaperAccountListSkeleton(inset: 24, iconSize: 40, rowHeight: 68)
                PaperAccountListSkeleton(inset: 24, iconSize: 40, rowHeight: 68)
            case .empty:
                PaperAccountListMessage(text: strings["history.empty"])
            case .error(let message):
                PaperAccountListMessage(text: strings.message(message), color: DSColor.negative)
            case .message(let message):
                PaperAccountListMessage(text: strings.message(message))
            case .retained(let message):
                PaperAccountListMessage(text: strings.message(message))
            case .retainedEmpty(let message):
                PaperAccountListMessage(text: strings.message(message))
            }
        } else {
            let status = PaperAccountListStatus(model: model, hasRows: !fills.isEmpty)
            switch status {
            case .none, .retained:
                EmptyView()
            case .loading:
                PaperAccountListSkeleton(inset: 24, iconSize: 40, rowHeight: 68)
                PaperAccountListSkeleton(inset: 24, iconSize: 40, rowHeight: 68)
            case .empty:
                PaperAccountListMessage(text: strings["history.empty"])
            case .retainedEmpty(let message):
                PaperAccountListMessage(text: strings.message(message))
            case .error(let message):
                PaperAccountListMessage(text: strings.message(message), color: DSColor.negative)
            }
        }
    }
}

private struct PaperAccountHistoryRow: View {
    let fill: PaperFill
    let strings: PaperAccountListStrings
    let onInspect: () -> Void

    private var actionTitle: String {
        if fill.settlement { return strings["history.settlement"] }
        return strings[fill.action == .buy ? "history.buy" : "history.sell"]
    }

    private var compactDetail: String {
        var values = [actionTitle, strings.message(fill.instrument.outcome),
                      strings.format("history.units", strings.quantity(fill.quantity))]
        if let perpetual = fill.perpetual {
            values.append(strings.format("history.perpetual", perpetual.side == .long ? strings["history.long"] : strings["history.short"], perpetual.leverage))
            values.append(strings.format("history.fee", strings.money(perpetual.feeUSD)))
            if let trigger = perpetual.riskTrigger {
                values.append(strings["history.trigger.\(trigger.rawValue)"])
            }
        }
        if fill.action == .sell {
            values.append(strings.format("history.realized", strings.money(fill.realizedPnL, signed: true)))
        }
        return values.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onInspect) {
                HStack(spacing: 12) {
                    PaperAccountListArtwork(size: 40,
                        symbol: fill.settlement ? "checkmark.circle.fill" : (fill.action == .buy ? "arrow.down.left" : "arrow.up.right"),
                        tint: fill.settlement ? DSColor.positive : (fill.action == .buy ? DSColor.positive : DSColor.textSecondary))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(fill.instrument.title)
                            .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(compactDetail)
                            .font(.system(size: 11)).foregroundStyle(DSColor.textSecondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(0)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(strings.money(fill.amountUSD))
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(fill.date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(strings.locale)))
                            .font(.system(size: 11)).foregroundStyle(DSColor.textSecondary).monospacedDigit().lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .layoutPriority(2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onInspect) {
                Image(systemName: "info.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(DSColor.surface, in: Circle())
                    .overlay { Circle().strokeBorder(DSColor.separator, lineWidth: 0.75) }
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings["history.inspect"])
            .accessibilityIdentifier("account.history.info.\(fill.id.uuidString)")
        }
        .padding(.leading, 24)
        .padding(.trailing, 18)
        .frame(minHeight: 68)
        .overlay(alignment: .bottom) { PaperAccountListLine().padding(.horizontal, 24) }
        .accessibilityElement(children: .contain)
    }
}

private struct PaperAccountHistoryDetailSheet: View {
    let fill: PaperFill
    let strings: PaperAccountListStrings
    @Environment(\.dismiss) private var dismiss

    private var actionTitle: String {
        if fill.settlement { return strings["history.settlement"] }
        return strings[fill.action == .buy ? "history.buy" : "history.sell"]
    }

    private var actionTint: Color {
        if fill.settlement { return DSColor.positive }
        return fill.action == .buy ? DSColor.positive : DSColor.accent
    }

    private var marketKindLabel: String {
        strings[fill.instrument.kind == .perpetual ? "positions.perpetual" : "positions.prediction"]
    }

    private var formattedAveragePrice: String {
        if fill.instrument.kind == .prediction {
            let pctStyle = Decimal.FormatStyle.Percent(locale: strings.locale).precision(.fractionLength(0...1))
            return "\(strings.money(fill.averagePrice)) (\(fill.averagePrice.formatted(pctStyle)))"
        }
        return strings.money(fill.averagePrice)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(strings["history.detail.title"])
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DSColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(DSColor.surface, in: Circle())
                        .overlay { Circle().strokeBorder(DSColor.separator, lineWidth: 0.75) }
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings["history.detail.done"])
                .accessibilityIdentifier("account.history.detail.close")
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summaryCard
                    executionCard
                    if let perpetual = fill.perpetual {
                        perpetualCard(perpetual)
                    }
                    recordCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .background(DSColor.background)
        .foregroundStyle(DSColor.textPrimary)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                PaperAccountListArtwork(
                    size: 44,
                    symbol: fill.settlement ? "checkmark.circle.fill" : (fill.action == .buy ? "arrow.down.left" : "arrow.up.right"),
                    tint: actionTint
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: fill.instrument.title)
                        .font(.system(size: 15, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        badge(actionTitle, tint: actionTint)
                        badge(marketKindLabel, tint: DSColor.textSecondary)
                        if let perpetual = fill.perpetual {
                            let sideLabel = perpetual.side == .long ? strings["history.long"] : strings["history.short"]
                            badge(strings.format("history.perpetual", sideLabel, perpetual.leverage), tint: DSColor.accent)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            PaperAccountListLine()

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings["history.detail.amount"])
                        .font(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                    Text(strings.money(fill.amountUSD))
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                }
                Spacer(minLength: 12)
                if fill.action == .sell || fill.settlement || fill.realizedPnL != 0 {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(strings["history.detail.realizedPnL"])
                            .font(.caption)
                            .foregroundStyle(DSColor.textSecondary)
                        Text(strings.money(fill.realizedPnL, signed: true))
                            .font(.headline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(fill.realizedPnL > 0 ? DSColor.positive : (fill.realizedPnL < 0 ? DSColor.negative : DSColor.textPrimary))
                    }
                }
            }
        }
        .padding(16)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(DSColor.separator, lineWidth: 0.75) }
    }

    private var executionCard: some View {
        detailCard(title: strings["history.detail.execution"]) {
            detailRow(strings["history.detail.outcome"], value: strings.message(fill.instrument.outcome))
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(strings["history.detail.avgPrice"], value: formattedAveragePrice, monospaced: true)
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(strings["history.detail.quantity"], value: strings.format("history.units", strings.quantity(fill.quantity)), monospaced: true)
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(
                strings["history.detail.time"],
                value: fill.date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().second().locale(strings.locale)),
                monospaced: true
            )
        }
    }

    private func perpetualCard(_ perpetual: PaperPerpetualFill) -> some View {
        let sideLabel = perpetual.side == .long ? strings["history.long"] : strings["history.short"]
        return detailCard(title: strings["positions.perpetual"]) {
            detailRow(strings["history.detail.type"], value: strings.format("history.perpetual", sideLabel, perpetual.leverage))
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(strings["history.detail.margin"], value: strings.money(perpetual.marginUSD), monospaced: true)
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(
                strings["history.detail.grossPnL"],
                value: strings.money(perpetual.grossPnLUSD, signed: true),
                valueColor: perpetual.grossPnLUSD > 0 ? DSColor.positive : (perpetual.grossPnLUSD < 0 ? DSColor.negative : DSColor.textPrimary),
                monospaced: true
            )
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(strings["history.detail.fee"], value: strings.money(perpetual.feeUSD), monospaced: true)
            if let trigger = perpetual.riskTrigger {
                PaperAccountListLine().padding(.horizontal, 16)
                detailRow(strings["history.detail.riskTrigger"], value: strings["history.trigger.\(trigger.rawValue)"])
            }
            if let triggerPrice = perpetual.triggerPrice {
                PaperAccountListLine().padding(.horizontal, 16)
                detailRow(strings["history.detail.triggerPrice"], value: strings.money(triggerPrice), monospaced: true)
            }
        }
    }

    private var recordCard: some View {
        detailCard(title: strings["history.detail.record"]) {
            detailRow(strings["history.detail.marketKind"], value: marketKindLabel)
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(strings["history.detail.marketID"], value: fill.instrument.marketID, monospaced: true)
            PaperAccountListLine().padding(.horizontal, 16)
            detailRow(strings["history.detail.recordID"], value: String(fill.id.uuidString.prefix(8)).uppercased(), monospaced: true)
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(verbatim: text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(DSColor.surfaceElevated, in: Capsule())
            .lineLimit(1)
    }

    private func detailCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DSColor.textSecondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                content()
            }
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(DSColor.separator, lineWidth: 0.75) }
        }
    }

    private func detailRow(_ label: String, value: String, valueColor: Color = DSColor.textPrimary, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: label)
                .font(.subheadline)
                .foregroundStyle(DSColor.textSecondary)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(valueColor)
                .modifier(MonospacedDigitsModifier(enabled: monospaced))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

private struct MonospacedDigitsModifier: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.monospacedDigit() }
        else { content }
    }
}
