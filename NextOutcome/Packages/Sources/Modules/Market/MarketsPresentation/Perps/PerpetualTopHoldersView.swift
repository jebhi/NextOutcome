import SwiftUI
import MarketsDomain
import DesignSystem

public struct PerpetualTopHoldersView: View {
    private let instrumentID: Int
    private let symbol: String
    @Environment(\.perpetualHoldersFactory) private var factory
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: PerpetualHoldersViewModel?
    @State private var modelInstrumentID: Int?
    public init(instrumentID: Int, symbol: String) { self.instrumentID = instrumentID; self.symbol = symbol }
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
                case .idle, .loading: ProgressView().frame(maxWidth: .infinity)
                case .empty: Text("No public positions are reported for this contract.").font(.caption).foregroundStyle(DSColor.textSecondary)
                case .failed(let message):
                    Text(LocalizedStringKey(message)).font(.caption).foregroundStyle(DSColor.textSecondary)
                    Button("Retry") { Task { await model.load() } }.buttonStyle(.glass)
                case .loaded(let snapshot):
                    Text("\(snapshot.holders.count) of \(snapshot.total) public positions").font(.caption).foregroundStyle(DSColor.textSecondary)
                    Text("Updated \(snapshot.timestamp.formatted(date: .omitted, time: .standard))").font(.caption2).foregroundStyle(DSColor.textSecondary)
                    ForEach(snapshot.holders) { holder in PerpetualPublicHolderRow(holder: holder, symbol: symbol) }
                }
            } else if factory == nil {
                Text("Public holder data is unavailable.").font(.caption).foregroundStyle(DSColor.textSecondary)
            } else { ProgressView() }
        }
        .task(id: "\(instrumentID)-\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            if model == nil || modelInstrumentID != instrumentID {
                model = factory?(instrumentID); modelInstrumentID = instrumentID
            }
            while !Task.isCancelled {
                await model?.load()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }
    }
}
private struct PerpetualPublicHolderRow: View {
    let holder: PerpetualHolder
    let symbol: String
    private var sideColor: Color { holder.side == .long ? DSColor.positive : DSColor.negative }
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Average entry price", value: holder.entryPrice.formatted(.currency(code: "USD").precision(.fractionLength(2...6))))
                LabeledContent("Position size", value: abs(holder.size).formatted(.number.precision(.fractionLength(0...8))))
                LabeledContent("Unrealized P&L", value: holder.unrealizedPnL.formatted(.currency(code: "USD")))
                LabeledContent("Contract", value: symbol)
            }.font(.caption).foregroundStyle(DSColor.textSecondary).padding(.vertical, 6)
        } label: {
            HStack(spacing: 10) {
                Text("\(holder.rank)").font(.caption).foregroundStyle(DSColor.textSecondary).frame(width: 18)
                CachedRemoteImage(url: holder.profileImageURL, maxPointSize: 28) { image in image.resizable().scaledToFill() } placeholder: {
                    Image(systemName: "person.crop.circle.fill").foregroundStyle(DSColor.textSecondary)
                }.frame(width: 28, height: 28).clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(holder.name ?? String(localized: "Anonymous")).font(.subheadline.weight(.semibold))
                        .foregroundStyle(DSColor.textPrimary).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(LocalizedStringKey(holder.side == .long ? "Long" : "Short")).foregroundStyle(sideColor)
                        Text("\(holder.leverage.formatted(.number.precision(.fractionLength(0...2))))×").foregroundStyle(DSColor.textSecondary)
                    }.font(.caption)
                }
                Spacer(minLength: 4)
                Text(holder.notional.formatted(.currency(code: "USD"))).font(.subheadline.weight(.semibold)).foregroundStyle(DSColor.textPrimary).monospacedDigit()
            }
        }.padding(.vertical, 4)
    }
}
