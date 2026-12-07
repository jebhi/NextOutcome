import SwiftUI
import MarketsDomain
import DesignSystem

struct PerpetualHotCarousel: View {
    let markets: [PerpetualMarket]
    let allMarkets: [PerpetualMarket]
    let fetchCandles: (Int, PerpetualChartRange) async throws -> [PerpetualCandle]
    var fetchMarkHistory: ((Int, PerpetualChartRange) async throws -> [PerpetualMarkPoint])? = nil
    @State private var selectedID: Int?
    @State private var isInteracting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    private var ids: [Int] { markets.map(\.id) }
    private var canAdvance: Bool { !reduceMotion && !voiceOver && !isInteracting && scenePhase == .active && ids.count > 1 }
    var body: some View {
        if !markets.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("24hr Volume").font(.caption).foregroundStyle(DSColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityLabel(Text("Hot perps") + Text(", ") + Text("24hr Volume"))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(markets) { market in
                            NavigationLink {
                                PerpetualDetailView(initial: market, fetchCandles: fetchCandles, fetchMarkHistory: fetchMarkHistory,
                                                   relatedMarkets: allMarkets.filter { $0.id != market.id })
                            } label: {
                                PerpetualSummaryCard(market: market, showsBackground: false)
                                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(DSColor.separator, lineWidth: 1))
                                    .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                                    .containerRelativeFrame(.horizontal)
                            }
                                .buttonStyle(.plain).id(market.id)
                        }
                    }.scrollTargetLayout()
                }
                .frame(height: 145).scrollTargetBehavior(.viewAligned).scrollPosition(id: $selectedID)
                .onScrollPhaseChange { _, phase in isInteracting = phase == .tracking || phase == .interacting || phase == .decelerating }
                HStack(spacing: 5) {
                    ForEach(ids, id: \.self) { id in
                        Capsule().fill(id == (selectedID ?? ids.first) ? DSColor.accent : DSColor.textSecondary.opacity(0.3))
                            .frame(width: id == (selectedID ?? ids.first) ? 16 : 5, height: 5)
                    }
                }.frame(maxWidth: .infinity).accessibilityHidden(true)
            }
            .padding(.vertical, 16)
            .onChange(of: ids, initial: true) { _, new in if selectedID == nil || !new.contains(selectedID!) { selectedID = new.first } }
            .task(id: "\(canAdvance)-\(ids)") {
                guard canAdvance else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
                    guard canAdvance, !ids.isEmpty, !Task.isCancelled else { return }
                    let index = ids.firstIndex(of: selectedID ?? ids[0]) ?? 0
                    withAnimation(.smooth(duration: 0.4)) { selectedID = ids[(index + 1) % ids.count] }
                }
            }
        }
    }
}
