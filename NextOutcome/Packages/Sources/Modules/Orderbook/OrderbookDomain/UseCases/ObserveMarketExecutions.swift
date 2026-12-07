import Foundation

/// Filters the existing multiplexed market socket before crossing to the UI.
public struct ObserveMarketExecutions: Sendable {
    private let stream: any MarketStreaming

    public init(stream: any MarketStreaming) {
        self.stream = stream
    }

    public func executions(assetIDs: Set<String>) -> AsyncStream<RecentTrade> {
        AsyncStream(bufferingPolicy: .bufferingNewest(128)) { continuation in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    for asset in assetIDs where !asset.isEmpty {
                        group.addTask {
                            for await event in stream.events(assetID: asset) {
                                guard !Task.isCancelled else { return }
                                if case let .lastTrade(_, fill?) = event, fill.assetID == asset {
                                    continuation.yield(fill)
                                }
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
