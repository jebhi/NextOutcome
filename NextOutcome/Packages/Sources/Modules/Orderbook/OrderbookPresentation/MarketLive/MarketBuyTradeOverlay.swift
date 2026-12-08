import SwiftUI
import DesignSystem
import OrderbookDomain
import SharedDomain

private struct MarketExecutionsKey: EnvironmentKey {
    static let defaultValue: ObserveMarketExecutions? = nil
}

private struct RecentMarketTradesKey: EnvironmentKey {
    static let defaultValue: FetchRecentTradesUseCase? = nil
}

public extension EnvironmentValues {
    var marketExecutions: ObserveMarketExecutions? {
        get { self[MarketExecutionsKey.self] }
        set { self[MarketExecutionsKey.self] = newValue }
    }

    var recentMarketTrades: FetchRecentTradesUseCase? {
        get { self[RecentMarketTradesKey.self] }
        set { self[RecentMarketTradesKey.self] = newValue }
    }
}

/// Both sides of each displayed contract share one text overlay and the app's market socket.
public struct MarketBuyTradeOverlay: View {
    private let assets: Set<String>
    private let conditions: [String]
    private let contextID: String
    private let isActive: Bool
    private let snapshot: [RecentTrade]
    private let clockOffset: TimeInterval

    public init(assetIDs: [String], contextID: String, isActive: Bool,
                snapshot: [RecentTrade] = [], referenceTime: TimeInterval? = nil,
                conditionIDs: [String] = []) {
        assets = Set(assetIDs.filter { !$0.isEmpty })
        conditions = conditionIDs
        self.contextID = contextID
        self.isActive = isActive
        self.snapshot = snapshot
        clockOffset = referenceTime.map { $0 - Date().timeIntervalSince1970 } ?? 0
    }

    public var body: some View {
        Content(assets: assets, conditions: conditions, contextID: contextID, isActive: isActive,
                snapshot: snapshot, clockOffset: clockOffset)
            .id(contextID)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Content: View {
        let assets: Set<String>
        let conditions: [String]
        let contextID: String
        let isActive: Bool
        let snapshot: [RecentTrade]
        let clockOffset: TimeInterval
        @Environment(\.marketExecutions) private var stream
        @Environment(\.recentMarketTrades) private var fetch
        @Environment(\.scenePhase) private var scenePhase
        @State private var buffer = MarketBuyTradeBuffer()
        @State private var visible = false
        private var running: Bool { visible && isActive && scenePhase == .active && !assets.isEmpty }
        private var now: TimeInterval { Date().timeIntervalSince1970 + clockOffset }

        var body: some View {
            RealtimeTradeFlurry(events: buffer.events, contextID: contextID, referenceTime: now,
                                isActive: running, style: .text, showsRecentSnapshot: true)
                .onAppear { visible = true }
                .onDisappear { visible = false }
                .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
                .onChange(of: snapshot, initial: true) { _, rows in
                    buffer.ingest(rows, from: .snapshot, assets: assets, now: now)
                }
                .task(id: running) {
                    guard running, let stream else { return }
                    for await fill in stream.executions(assetIDs: assets) {
                        guard !Task.isCancelled else { return }
                        buffer.ingest([fill], from: .socket, assets: assets, now: now)
                    }
                }
                .task(id: running) {
                    guard running, !LowDataPolicy.disablesTradeOverlayPolling, let fetch, !conditions.isEmpty else { return }
                    while !Task.isCancelled {
                        if buffer.needsSnapshot(for: assets, at: now),
                           let rows = try? await fetch.execute(conditionIDs: conditions, limit: 50) {
                            guard !Task.isCancelled else { return }
                            buffer.ingest(rows, from: .snapshot, assets: assets, now: now)
                        }
                        do { try await Task.sleep(for: .seconds(20)) } catch { return }
                    }
                }
        }
    }
}
