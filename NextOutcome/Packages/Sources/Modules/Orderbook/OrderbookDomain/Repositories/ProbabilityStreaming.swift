import Foundation

public protocol ProbabilityStreaming: Sendable {
    func prices(assetID: String) -> AsyncStream<Decimal>
    /// Only quotes observed on the live endpoint, never REST seeds or cache replays.
    func liveUpdates(assetID: String) -> AsyncStream<ProbabilityLiveEvent>
}

public enum ProbabilityLiveEvent: Sendable {
    case quote(PriceHistoryPoint)
    /// Connecting a shared socket alone does not prove this token has a live feed.
    case connection(ConnectionState)
}

public extension ProbabilityStreaming {
    /// Legacy providers cannot claim realtime capability without implementing the live channel.
    func liveUpdates(assetID: String) -> AsyncStream<ProbabilityLiveEvent> {
        AsyncStream { $0.finish() }
    }
}

public extension OrderBook {
    /// Polymarket display price: midpoint for a narrow book, last trade for a wide book.
    /// A crossed/empty book without a trade provides no new quote.
    var displayProbability: Decimal? {
        let candidate: Decimal?
        if let spread, spread >= 0, spread <= Decimal(string: "0.10")! {
            candidate = midpoint
        } else { candidate = lastTradePrice }
        guard let candidate, candidate >= 0, candidate <= 1 else { return nil }
        return candidate
    }
}
