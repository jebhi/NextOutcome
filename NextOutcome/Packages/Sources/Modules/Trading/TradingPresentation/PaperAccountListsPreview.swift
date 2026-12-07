#if DEBUG
import SwiftUI
import TradingDomain
import DesignSystem

private enum PaperAccountListsPreviewScenario: String, CaseIterable, Identifiable {
    case loading, error, retained, orderGroups, empty, loaded
    var id: String { rawValue }
}

private enum PaperAccountListsPreviewTab: String, CaseIterable, Identifiable {
    case positions, orders, history
    var id: String { rawValue }
}

private struct PaperAccountListsPreview: View {
    @Environment(\.locale) private var locale
    @State private var scenario: PaperAccountListsPreviewScenario = .loaded
    @State private var tab: PaperAccountListsPreviewTab = .positions
    @State private var cancelledOrders: Set<String> = []

    private var strings: PaperAccountListStrings { PaperAccountListStrings(locale) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker(strings["preview.list"], selection: $tab) {
                    ForEach(PaperAccountListsPreviewTab.allCases) { option in
                        Text(strings["preview.\(option.rawValue)"]).tag(option)
                    }
                }
                Picker(strings["preview.state"], selection: $scenario) {
                    ForEach(PaperAccountListsPreviewScenario.allCases) { option in
                        Text(strings["preview.\(option.rawValue)"]).tag(option)
                    }
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 16)
            .frame(height: 48)
            PaperAccountListLine()
            ScrollView {
                list
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(DSColor.background)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var list: some View {
        switch tab {
        case .positions:
            PaperAccountPositionsList(previewItems: positions,
                previewFooter: positionsFooter)
        case .orders:
            PaperAccountOrdersList(previewGroups: scenario == .orderGroups ? orderGroups : [],
                previewFooter: ordersFooter, onCancelOrder: { cancelledOrders.insert($0) },
                onCancelAll: { groupID in
                    if let orders = orderGroups.first(where: { $0.id == groupID })?.orders {
                        cancelledOrders.formUnion(orders.map(\.id))
                    }
                })
        case .history:
            PaperAccountHistoryList(previewFills: historyFills, previewFooter: historyFooter)
        }
    }

    private var positions: [PaperAccountPositionPreviewItem] {
        guard scenario == .loaded || scenario == .retained || scenario == .orderGroups else { return [] }
        return [
            PaperAccountPositionPreviewItem(position: position("election-a", "Will Candidate A win?", "Yes", 42, 0.63),
                mark: 0.63, lastActivity: .now.addingTimeInterval(-900), endDate: .now.addingTimeInterval(86_400)),
            PaperAccountPositionPreviewItem(position: position("election-b", "Will Candidate B win?", "No", 35, 0.51),
                mark: 0.51, lastActivity: .now.addingTimeInterval(-7_200), comboID: "election-combo", comboTitle: "Election outcome"),
            PaperAccountPositionPreviewItem(position: position("rates-c", "Will the target rate fall?", "Yes", 80, 0.28),
                mark: 0.24, lastActivity: .now.addingTimeInterval(-1_800))
        ]
    }

    private var positionsFooter: PaperAccountListStatus {
        switch scenario {
        case .loading: .loading
        case .error: .error(strings["preview.error.message"])
        case .retained: .retained(strings["preview.retained.message"])
        case .empty: .empty
        case .orderGroups, .loaded: .none
        }
    }

    private var ordersFooter: PaperAccountListStatus {
        switch scenario {
        case .loading: .loading
        case .error: .error(strings["preview.error.message"])
        case .retained: .retained(strings["preview.retained.message"])
        case .orderGroups: orderGroups.isEmpty ? .empty : .none
        case .loaded, .empty: .empty
        }
    }

    private var historyFooter: PaperAccountHistoryFooter {
        switch scenario {
        case .loading: .loading
        case .error: .error(strings["preview.error.message"])
        case .retained: .retained(strings["preview.retained.message"])
        case .orderGroups, .loaded: .none
        case .empty: .empty
        }
    }

    private var historyFills: [PaperFill] {
        guard scenario == .loaded || scenario == .retained || scenario == .orderGroups else { return [] }
        return [
            PaperFill(id: UUID(), instrument: instrument("election-a", "Will Candidate A win?", "Yes"),
                action: .buy, quantity: 42, amountUSD: 26.46, averagePrice: 0.63,
                realizedPnL: 0, date: .now.addingTimeInterval(-900), settlement: false),
            PaperFill(id: UUID(), instrument: instrument("perp-btc", "Bitcoin above $100,000?", "Long", kind: .perpetual),
                action: .sell, quantity: 0.018, amountUSD: 126.40, averagePrice: 70_222,
                realizedPnL: 18.60, date: .now.addingTimeInterval(-8_200), settlement: false)
        ]
    }

    private var orderGroups: [PaperAccountOrderListGroup] {
        [
            PaperAccountOrderListGroup(id: "election", title: strings["preview.group.first"], orders: [
                PaperAccountOrderListItem(id: "order-a", title: strings["preview.order.first"],
                    detail: strings["preview.order.detail"], amount: 42, status: strings["preview.order.open"], canCancel: true)
            ]),
            PaperAccountOrderListGroup(id: "rates", title: strings["preview.group.second"], orders: [
                PaperAccountOrderListItem(id: "order-b", title: strings["preview.order.second"],
                    detail: strings["preview.order.detail"], amount: 25, status: strings["preview.order.open"], canCancel: true)
            ])
        ].compactMap { group in
            let orders = group.orders.filter { !cancelledOrders.contains($0.id) }
            return orders.isEmpty ? nil : PaperAccountOrderListGroup(id: group.id, title: group.title, orders: orders)
        }
    }

    private func position(_ asset: String, _ title: String, _ outcome: String,
                         _ quantity: Decimal, _ costPerShare: Decimal) -> PaperPosition {
        PaperPosition(instrument: instrument(asset, title, outcome), quantity: quantity,
            costUSD: quantity * costPerShare)
    }

    private func instrument(_ asset: String, _ title: String, _ outcome: String,
                           kind: PaperInstrumentKind = .prediction) -> PaperInstrument {
        PaperInstrument(marketID: asset, assetID: asset, title: title, outcome: outcome, kind: kind)
    }
}

private struct PaperAccountListsPreviewProvider: PreviewProvider {
    static var previews: some View {
        Group {
            PaperAccountListsPreview()
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                .previewDisplayName("简体中文账户列表 · 状态可切换")
            PaperAccountListsPreview()
                .environment(\.locale, Locale(identifier: "en"))
                .previewDisplayName("Account lists · switchable states")
        }
        .previewDevice("iPhone 16 Pro")
    }
}
#endif
