import Foundation
import OrderbookDomain

/// Keep authoritative seconds across preparation, foreground changes and explicit retries.
actor USBitcoinRoundCache {
    private var current: (start: Int64, series: USBitcoinRoundSeries)?

    func series(start: Int64, end: Int64) -> USBitcoinRoundSeries {
        if let current, current.start == start { return current.series }
        let series = USBitcoinRoundSeries(start: start, end: end)
        current = (start, series)
        return series
    }
}

actor USBitcoinRoundSeries {
    typealias Output = AsyncStream<CryptoSpotPriceSnapshot>.Continuation
    private let start: Int64
    private let end: Int64
    private var points: [Int64: CryptoSpotPricePoint] = [:]
    private var liveSeconds = Set<Int64>()
    private var latestLiveSecond: Int64?
    private var preOpen: CryptoSpotPricePoint?
    private var observers: [UUID: Output] = [:]
    private var previous: CryptoSpotPriceSnapshot?

    init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }

    func observe(_ output: Output) -> UUID {
        let id = UUID()
        observers[id] = output
        if let previous { output.yield(previous) }
        return id
    }

    func remove(_ id: UUID) { observers.removeValue(forKey: id) }

    func receiveHistory(_ rows: [CryptoSpotPricePoint]) {
        for point in rows {
            let second = Int64(point.date.timeIntervalSince1970)
            if second < start {
                if preOpen.map({ point.date > $0.date }) ?? true { preOpen = point }
            } else if second < end, !liveSeconds.contains(second) {
                points[second] = point
            }
        }
        publish()
    }

    func receiveLive(_ point: CryptoSpotPricePoint) {
        let second = Int64(point.date.timeIntervalSince1970)
        guard second >= start, second < end else { return }
        if liveSeconds.contains(second), let old = points[second], old.date > point.date { return }
        liveSeconds.insert(second)
        points[second] = point
        latestLiveSecond = max(second, latestLiveSecond ?? second)
        publish()
    }

    func hasRecentTick(now: Int64) -> Bool {
        guard let latestLiveSecond else { return false }
        return abs(now - latestLiveSecond) < 4
    }

    func hasFinalSecond() -> Bool { points[end - 1] != nil }

    private func publish() {
        let sorted = points.values.sorted { $0.date < $1.date }
        let snapshot = CryptoSpotPriceSnapshot(points: sorted, latest: sorted.last ?? preOpen)
        guard snapshot != previous else { return }
        previous = snapshot
        for output in observers.values { output.yield(snapshot) }
    }
}
