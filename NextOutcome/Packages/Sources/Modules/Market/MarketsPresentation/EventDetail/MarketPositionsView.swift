import SwiftUI
import MarketsDomain
import SharedDomain
import DesignSystem

struct MarketPositionsView: View {
    let viewModel: SocialStripViewModel

    @State private var candidateID: String?
    @State private var filter: MarketPositionFilter = .all
    @State private var ascending = false
    @State private var retryCount = 0
    @State private var state: LoadState<[MarketPosition]> = .idle

    private struct Request: Equatable {
        let conditionId: String?
        let filter: MarketPositionFilter
        let ascending: Bool
        let retry: Int
    }

    var body: some View {
        let candidate = viewModel.candidates.first { $0.id == candidateID }
            ?? viewModel.candidates.first { $0.id == viewModel.selectedCandidateID }
        let request = Request(conditionId: candidate?.conditionId ?? viewModel.defaultPositionConditionId,
                              filter: filter, ascending: ascending, retry: retryCount)

        VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !viewModel.candidates.isEmpty {
                        FilterDropdown("Market", options: viewModel.candidates.map { .init(id: $0.id, title: $0.title) },
                                       selected: Set([candidate?.id].compactMap { $0 })) { candidateID = $0 }
                    }
                    FilterDropdown("Positions", options: MarketPositionFilter.allCases.map { .init(id: $0, title: $0.rawValue.capitalized) },
                                   selected: Set([filter])) { filter = $0 }
                    FilterDropdown("Sort", options: [.init(id: false, title: "Highest P&L"), .init(id: true, title: "Lowest P&L")],
                                   selected: Set([ascending])) { ascending = $0 }
                }
            }

            switch state {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity).padding()
            case .empty:
                Text("No positions match these filters.").foregroundStyle(DSColor.textSecondary).padding(.vertical)
            case .failed(let message):
                VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
                    Text(message).foregroundStyle(DSColor.textSecondary)
                    Button("Retry") { retryCount += 1 }
                }
                .padding(.vertical)
            case .loaded(let positions):
                Text("Public positions · \(positions.count) results")
                    .font(DSFont.caption2)
                    .foregroundStyle(DSColor.textSecondary)
                ForEach(positions) { position in
                    positionRow(position)
                    Divider()
                }
            }
        }
        .task(id: request) { await load(request) }
    }

    private func load(_ request: Request) async {
        guard let id = request.conditionId, !id.isEmpty else { state = .empty; return }
        state = .loading
        do {
            let positions = try await viewModel.positions(conditionId: id, filter: request.filter, ascending: request.ascending)
            guard !Task.isCancelled else { return }
            state = positions.isEmpty ? .empty : .loaded(positions)
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(message: "Couldn’t load positions.")
        }
    }

    private func positionRow(_ position: MarketPosition) -> some View {
        let wallet = "\(position.wallet.prefix(6))…\(position.wallet.suffix(4))"
        let displayName = position.name.flatMap { $0.isEmpty ? nil : $0 } ?? wallet
        let value = position.totalPnl.formatted(.currency(code: "USD"))
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: DSLayout.spacingXSmall) {
                LabeledContent("Status", value: position.status.replacingOccurrences(of: "_", with: " ").capitalized)
                LabeledContent("Current shares", value: position.currentSize.formatted())
                LabeledContent("Total shares", value: position.totalSize.formatted())
                LabeledContent("Average price", value: position.averagePrice.formatted(.currency(code: "USD")))
                LabeledContent("Current value", value: position.currentValue.formatted(.currency(code: "USD")))
                LabeledContent("Wallet", value: wallet)
            }
            .font(DSFont.caption)
            .foregroundStyle(DSColor.textSecondary)
            .padding(.vertical, DSLayout.spacingSmall)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName)
                        .font(DSFont.subheadline.bold()).foregroundStyle(DSColor.textPrimary)
                        .lineLimit(1)
                    Text(position.outcome).font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                }
                Spacer()
                Text(value)
                    .font(DSFont.subheadline.bold()).monospacedDigit()
                    .foregroundStyle(position.totalPnl < 0 ? DSColor.negative : DSColor.positive)
            }
        }
        .padding(.vertical, DSLayout.spacingXSmall)
    }
}
