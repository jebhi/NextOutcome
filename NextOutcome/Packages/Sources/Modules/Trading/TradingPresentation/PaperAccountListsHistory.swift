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
                PaperAccountHistoryRow(fill: fill, strings: strings)
            }
            historyFooter
        }
        .foregroundStyle(DSColor.textPrimary)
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
            PaperAccountListArtwork(size: 40,
                symbol: fill.settlement ? "checkmark.circle.fill" : (fill.action == .buy ? "arrow.down.left" : "arrow.up.right"),
                tint: fill.settlement ? DSColor.positive : (fill.action == .buy ? DSColor.positive : DSColor.textSecondary))
                .padding(.leading, 24)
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
            .padding(.trailing, 24)
            .layoutPriority(2)
        }
        .frame(minHeight: 68)
        .overlay(alignment: .bottom) { PaperAccountListLine().padding(.horizontal, 24) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        var detail = "\(fill.instrument.title), \(compactDetail), \(strings.money(fill.amountUSD)), \(fill.date.formatted(date: .long, time: .shortened))"
        if let perpetual = fill.perpetual, let triggerPrice = perpetual.triggerPrice {
            detail += ", \(strings.format("history.triggerPrice", strings.money(triggerPrice))), \(strings.format("history.executedPrice", strings.money(fill.averagePrice)) )"
        }
        return detail
    }
}
