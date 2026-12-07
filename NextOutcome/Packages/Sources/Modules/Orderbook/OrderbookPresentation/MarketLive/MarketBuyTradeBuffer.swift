import Foundation
import OrderbookDomain
import DesignSystem

/// The socket supplies individual fills. REST covers the initial view and gaps in that asset's stream.
struct MarketBuyTradeBuffer {
    enum Source { case socket, snapshot }

    private struct Receipt {
        let id: String
        let asset: String
        let transaction: String?
        let price: Decimal
        let size: Decimal
        let source: Source
        let time: Double
    }

    private var receipts: [Receipt] = []
    private struct SocketActivity {
        let execution: Double
        let received: Double
    }
    private var socketActivity: [String: SocketActivity] = [:]
    private var latestSnapshotTime: [String: Double] = [:]
    private(set) var events: [RealtimeTradeFlurryEvent] = []

    func needsSnapshot(for assets: Set<String>, at now: Double) -> Bool {
        assets.contains { now - (socketActivity[$0]?.received ?? 0) > 5 }
    }

    mutating func ingest(_ trades: [RecentTrade], from source: Source, assets: Set<String>, now: Double) {
        var accepted: [RecentTrade] = []
        for trade in trades {
            let time = trade.timestamp.timeIntervalSince1970
            guard let asset = trade.assetID, assets.contains(asset), !trade.id.isEmpty,
                  time.isFinite, now.isFinite, time >= now - 15, time <= now + 2,
                  trade.amountUSD != nil else { continue }
            if source == .socket {
                socketActivity[asset] = .init(execution: max(socketActivity[asset]?.execution ?? 0, time), received: now)
            }
            guard trade.side == .buy else { continue }
            let hash = trade.transactionHash.flatMap { $0.isEmpty ? nil : $0.lowercased() }
            if source == .snapshot, let last = socketActivity[asset],
               now - last.received <= 5 || time <= last.execution { continue }
            // Hashless socket frames and second-resolution REST rows cannot be joined
            // individually across the initial handoff. Begin at the next known second.
            if source == .socket, hash == nil, let last = latestSnapshotTime[asset],
               floor(time) <= floor(last) { continue }
            guard !receipts.contains(where: {
                $0.id == trade.id || (hash != nil && $0.transaction == hash && $0.asset == asset &&
                                      $0.price == trade.price && $0.size == trade.size && $0.source != source)
            }) else { continue }
            receipts.append(.init(id: trade.id, asset: asset, transaction: hash, price: trade.price,
                                  size: trade.size, source: source, time: time))
            if source == .snapshot {
                latestSnapshotTime[asset] = max(latestSnapshotTime[asset] ?? 0, time)
            }
            accepted.append(trade)
        }
        guard !accepted.isEmpty else { return }
        receipts.removeAll { $0.time < now - 17 }
        if receipts.count > 512 { receipts.removeFirst(receipts.count - 512) }
        let fresh = CryptoTradeFlurryProjection.events(accepted, style: .text)
        let ordered = fresh.sorted { ($0.timestamp, $0.id) < ($1.timestamp, $1.id) }
        events = Array((events + ordered).suffix(32))
    }
}
