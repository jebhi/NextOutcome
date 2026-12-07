import SwiftUI
import MarketsDomain
import DesignSystem

/// Public holdings are separate from the user's local simulated account.
public struct MarketTopHoldersView: View {
    private let market: Market
    @Environment(\.marketHoldersFactory) private var factory
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: HoldersViewModel?
    @State private var modelMarketID: String?
    public init(market: Market) { self.market = market }
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Top Holders").font(.headline)
                Spacer()
                Button { Task { await model?.load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.glass).accessibilityLabel("Refresh public holders")
            }
            if let model {
                switch model.state {
                case .loading: ProgressView().frame(maxWidth: .infinity)
                case .empty: Text("No public positions are reported for this market.").font(.caption).foregroundStyle(DSColor.textSecondary)
                case .failed:
                    Text("Couldn't load top holders. Check your connection and try again.").font(.caption).foregroundStyle(DSColor.textSecondary)
                    Button("Retry") { Task { await model.load() } }.buttonStyle(.glass)
                case .loaded(let holders):
                    ForEach(market.outcomes) { outcome in
                        let rows = holders.filter { $0.tokenID == outcome.id || ($0.tokenID == nil && $0.outcome == outcome.title) }
                        if !rows.isEmpty {
                            Text(LocalizedStringKey(outcome.title)).font(.subheadline.weight(.semibold)).padding(.top, 4)
                            ForEach(Array(rows.enumerated()), id: \.element.id) { rank, holder in
                                PublicHolderRankRow(rank: rank + 1, holder: holder)
                            }
                        }
                    }
                    if market.outcomes.isEmpty {
                        ForEach(Array(holders.enumerated()), id: \.element.id) { rank, holder in PublicHolderRankRow(rank: rank + 1, holder: holder) }
                    }
                }
            } else if factory == nil {
                Text("Public holder data is unavailable.").font(.caption).foregroundStyle(DSColor.textSecondary)
            } else { ProgressView() }
        }
        .task(id: "\(market.id)-\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            if model == nil || modelMarketID != market.id {
                model = factory?(market: market); modelMarketID = market.id
            }
            while !Task.isCancelled {
                await model?.load()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }
    }
}

public struct EventTopHoldersView: View {
    private let event: Event
    @State private var selectedMarketID: String?
    public init(event: Event) { self.event = event }
    private var markets: [Market] { event.markets.filter { !$0.conditionId.isEmpty } }
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let selected = markets.first { $0.id == selectedMarketID } ?? markets.first { $0.isActive && !$0.isResolved } ?? markets.first
            if markets.count > 1 {
                FilterDropdown("Market", options: markets.map { .init(id: $0.id, title: $0.groupItemTitle ?? $0.question) },
                    selected: Set([selected?.id].compactMap { $0 })) { selectedMarketID = $0 }
            }
            if let selected { MarketTopHoldersView(market: selected).id(selected.id) }
            else { Text("Public holder data is unavailable.").font(.caption).foregroundStyle(DSColor.textSecondary) }
        }
    }
}

struct PublicHolderRankRow: View {
    let rank: Int
    let holder: Holder
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                if let average = holder.averagePrice { LabeledContent("Average price", value: average.formatted(.currency(code: "USD").precision(.fractionLength(2...4)))) }
                if let pnl = holder.totalPnL { LabeledContent("Total P&L", value: pnl.formatted(.currency(code: "USD"))) }
            }.font(.caption).foregroundStyle(DSColor.textSecondary).padding(.vertical, 6)
        } label: {
            HStack(spacing: 10) {
                Text("\(rank)").font(.caption).foregroundStyle(DSColor.textSecondary).frame(width: 18)
                CachedRemoteImage(url: holder.profileImageURL, maxPointSize: 28) { image in image.resizable().scaledToFill() } placeholder: {
                    Image(systemName: "person.crop.circle.fill").foregroundStyle(DSColor.textSecondary)
                }.frame(width: 28, height: 28).clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(holder.name).font(.subheadline.weight(.semibold)).foregroundStyle(DSColor.textPrimary).lineLimit(1)
                    Text(LocalizedStringKey(holder.outcome)).font(.caption).foregroundStyle(DSColor.textSecondary)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(holder.shares.formatted(.number.precision(.fractionLength(0...4)))) shares").font(.caption.weight(.semibold))
                    if let value = holder.currentValue { Text(value.formatted(.currency(code: "USD"))).font(.caption).foregroundStyle(DSColor.textSecondary) }
                }.foregroundStyle(DSColor.textPrimary).monospacedDigit()
            }
        }.padding(.vertical, 4)
    }
}
