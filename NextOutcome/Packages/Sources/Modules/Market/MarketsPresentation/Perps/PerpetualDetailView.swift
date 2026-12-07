import SwiftUI
import MarketsDomain
import DesignSystem
import TradingPresentation
import TradingDomain

struct PerpetualDetailView: View {
    let initial: PerpetualMarket
    let fetchCandles: (Int, PerpetualChartRange) async throws -> [PerpetualCandle]
    var fetchMarkHistory: ((Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint])? = nil
    var relatedMarkets: [PerpetualMarket] = []
    @State private var selectedID: Int?
    @State private var quote: PerpetualQuote?
    @State private var showsSimulatedTrade = false
    @State private var tradeDirection: PaperPerpetualSide = .long
    @State private var showsOverview = false
    @AppStorage(PerpetualWatchlist.storageKey) private var savedAssetIDs = ""
    @Environment(\.perpetualStream) private var stream
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.paperAccount) private var paperAccount
    private var base: PerpetualMarket { relatedMarkets.first { $0.id == selectedID } ?? initial }
    private var market: PerpetualMarket { base.repriced(quote) }
    private var instruments: [PerpetualMarket] { [initial] + relatedMarkets.filter { $0.id != initial.id } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    HStack(spacing: 4) {
                        Text("Perps")
                        Text("·")
                        Text(PerpetualAssetIdentity.name(market.symbol))
                    }.font(.subheadline).foregroundStyle(DSColor.textSecondary)
                    Spacer()
                    let saved = PerpetualWatchlist.ids(in: savedAssetIDs).contains(market.id)
                    Button {
                        savedAssetIDs = PerpetualWatchlist.toggled(market.id, in: savedAssetIDs)
                    } label: { Image(systemName: saved ? "star.fill" : "star") }
                    .buttonStyle(.borderless).accessibilityLabel(saved ? "Remove from watchlist" : "Add to watchlist")
                }
                header
                PerpetualChartView(instrumentId: base.id, fetch: fetchCandles, fetchMarks: fetchMarkHistory)
                    .id(base.id)
                DisclosureGroup("Overview", isExpanded: $showsOverview) {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 14) {
                        metric("Mark", price(market.markPrice))
                        metric("Oracle", price(market.indexPrice))
                        metric("24h volume", price(market.volume24h))
                        metric("Funding", market.fundingRate?.formatted(.percent.precision(.fractionLength(4))) ?? "—")
                        metric("Open interest (units)", market.openInterest?.formatted() ?? "—")
                        if let updated = market.updatedAt { metric("Quote time", updated.formatted(date: .omitted, time: .standard)) }
                    }.padding(.top, 16)
                }
                .font(.headline).tint(DSColor.textPrimary).padding(16)
                .background(RoundedRectangle(cornerRadius: 14).stroke(DSColor.separator, lineWidth: 1))
                if !relatedMarkets.isEmpty {
                    Text("More perps").font(.title3.bold())
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(relatedMarkets.filter { $0.id != market.id }.prefix(8)) { related in
                                NavigationLink {
                                    PerpetualDetailView(initial: related, fetchCandles: fetchCandles, fetchMarkHistory: fetchMarkHistory,
                                                       relatedMarkets: instruments.filter { $0.id != related.id })
                                } label: { PerpetualSummaryCard(market: related).frame(width: 190) }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                PaperPositionsView(marketID: "perp:\(market.id)")
                PerpetualTopHoldersView(instrumentID: market.id, symbol: market.symbol)
            }.padding(18)
        }
        .background(DSColor.background)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    tradeButton("Long", direction: .long, color: DSColor.positive)
                    tradeButton("Short", direction: .short, color: DSColor.negative)
                }
                Text("Simulated trading").font(.caption2).foregroundStyle(DSColor.textSecondary)
            }.padding(.horizontal, 16).padding(.vertical, 10)
                .background(DSColor.background.overlay(alignment: .top) { Divider() })
        }
        .tradeSheet(isPresented: $showsSimulatedTrade) { PerpetualPaperTradeSheet(market: market, initialDirection: tradeDirection) }
        .detailToolbar(title: "Perps", actions: [])
        .hidesTabBar()
        .task(id: "\(scenePhase == .active)-\(base.id)") {
            if quote?.instrumentID != base.id { quote = nil }
            guard scenePhase == .active, let stream else { return }
            let capturedID = base.id
            for await quotes in stream.updates() {
                guard !Task.isCancelled, capturedID == base.id else { return }
                if let next = quotes.first(where: { $0.instrumentID == capturedID }) {
                    if let previous = quote?.timestamp, let time = next.timestamp, time < previous { continue }
                    quote = next
                    if let price = next.markPrice, let timestamp = next.timestamp {
                        await paperAccount?.processPerpetualMarks([.init(assetID: String(capturedID), price: price, timestamp: timestamp)])
                    }
                }
            }
        }
    }

    private func metric(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(DSColor.textSecondary)
            Text(value).font(.subheadline.bold()).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private func tradeButton(_ label: LocalizedStringKey, direction: PaperPerpetualSide, color: Color) -> some View {
        ProbabilityActionButton(label, color: color) {
            tradeDirection = direction
            showsSimulatedTrade = true
        }
    }
    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            PerpetualAssetIcon(instrumentID: market.id, symbol: market.symbol, lightURL: market.logoLightURL, darkURL: market.logoDarkURL, size: 48)
            VStack(alignment: .leading, spacing: 8) {
                FilterDropdown("Contract", options: instruments.map { .init(id: $0.id, title: PerpetualAssetIdentity.ticker($0.symbol)) }, selected: [market.id], showsTitle: false) { selectedID = $0 }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) { currentPrice; change }
                    VStack(alignment: .leading, spacing: 5) { currentPrice; change }
                }
            }
        }
    }
    private var currentPrice: some View {
        Text(price(market.markPrice)).font(.system(size: 29, weight: .semibold)).monospacedDigit().rollingNumber(market.markPrice ?? 0)
    }
    @ViewBuilder private var change: some View {
        if let rate = market.change24h, let mark = market.markPrice, rate != -1 {
            let amount = mark - mark / (1 + rate)
            HStack(spacing: 4) {
                Image(systemName: rate >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.caption2)
                Text("\(price(abs(amount))) (\(abs(rate).formatted(.percent.precision(.fractionLength(2)))))")
            }.font(.subheadline.weight(.medium)).foregroundStyle(rate >= 0 ? DSColor.positive : DSColor.negative).monospacedDigit()
        }
    }
    private func price(_ value: Decimal?) -> String {
        guard let value else { return "—" }
        if let digits = market.priceDecimals {
            return value.formatted(.currency(code: "USD").precision(.fractionLength(min(10, max(0, digits)))))
        }
        return value.formatted(.currency(code: "USD").precision(.fractionLength(2...6)))
    }
}
