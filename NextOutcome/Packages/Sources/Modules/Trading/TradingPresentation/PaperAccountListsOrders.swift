import SwiftUI
import DesignSystem

public struct PaperAccountOrderListItem: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let detail: String
    public let amount: Decimal?
    public let status: String?
    public let canCancel: Bool
    public let showsDivider: Bool

    public init(id: String, title: String, detail: String, amount: Decimal? = nil,
                status: String? = nil, canCancel: Bool = false, showsDivider: Bool = true) {
        self.id = id
        self.title = title
        self.detail = detail
        self.amount = amount
        self.status = status
        self.canCancel = canCancel
        self.showsDivider = showsDivider
    }
}

public struct PaperAccountOrderListGroup: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let orders: [PaperAccountOrderListItem]

    public init(id: String, title: String, orders: [PaperAccountOrderListItem]) {
        self.id = id
        self.title = title
        self.orders = orders
    }
}

public struct PaperAccountOrdersList: View {
    public var previewGroups: [PaperAccountOrderListGroup]?
    public var onCancelOrder: ((String) -> Void)?
    public var onCancelAll: ((String) -> Void)?
    public var previewFooter: PaperAccountListStatus?
    @Environment(\.paperAccount) private var model
    @Environment(\.locale) private var locale

    public init(previewGroups: [PaperAccountOrderListGroup]? = nil,
                previewFooter: PaperAccountListStatus? = nil,
                onCancelOrder: ((String) -> Void)? = nil,
                onCancelAll: ((String) -> Void)? = nil) {
        self.previewGroups = previewGroups
        self.previewFooter = previewFooter
        self.onCancelOrder = onCancelOrder
        self.onCancelAll = onCancelAll
    }

    private var strings: PaperAccountListStrings { PaperAccountListStrings(locale) }
    private var groups: [PaperAccountOrderListGroup] { previewGroups ?? [] }
    private var hasOrders: Bool { groups.contains { !$0.orders.isEmpty } }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
                orderGroup(group)
            }
            orderFooter
        }
        .foregroundStyle(DSColor.textPrimary)
    }

    @ViewBuilder private func orderGroup(_ group: PaperAccountOrderListGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PaperAccountListLine()
            Text(group.title)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(2)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 4)
            ForEach(group.orders) { order in
                orderRow(order)
            }
            if onCancelAll != nil, !group.orders.isEmpty {
                Button {
                    onCancelAll?(group.id)
                } label: {
                    Text(strings["orders.cancelAll"])
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
        }
    }

    private func orderRow(_ order: PaperAccountOrderListItem) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(order.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                    HStack(spacing: 6) {
                        Text(order.detail).lineLimit(1)
                        if let status = order.status {
                            Text("·")
                            Text(verbatim: status).lineLimit(1)
                        }
                    }
                    .font(.system(size: 12)).foregroundStyle(DSColor.textSecondary)
                    if let amount = order.amount {
                        Text(strings.money(amount)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if order.canCancel, let onCancelOrder {
                    Button {
                        onCancelOrder(order.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(strings["orders.cancel"])
                }
            }
            .padding(.horizontal, 20)
            .frame(minHeight: order.canCancel && onCancelOrder != nil ? 44 : 0)
            if order.showsDivider {
                PaperAccountListLine().padding(.horizontal, 20)
            }
        }
    }

    @ViewBuilder private var orderFooter: some View {
        let status = previewFooter ?? PaperAccountListStatus(model: model, hasRows: hasOrders)
        switch status {
        case .none:
            EmptyView()
        case .loading:
            VStack(spacing: 0) {
                PaperAccountListSkeleton(inset: 20, iconSize: 40, rowHeight: 68)
                PaperAccountListSkeleton(inset: 20, iconSize: 40, rowHeight: 68)
            }.padding(.top, 4)
        case .empty:
            PaperAccountListMessage(text: strings["orders.empty"], top: 32, bottom: 32)
        case .error(let message), .retained(let message), .retainedEmpty(let message):
            PaperAccountListMessage(text: strings.message(message),
                color: status.isFailure ? DSColor.negative : DSColor.textSecondary,
                top: 24, bottom: 24)
        }
    }
}

private extension PaperAccountListStatus {
    var isFailure: Bool {
        if case .error = self { return true }
        return false
    }
}
