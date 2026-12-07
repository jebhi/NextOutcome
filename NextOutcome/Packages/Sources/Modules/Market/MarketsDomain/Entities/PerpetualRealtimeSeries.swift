import Foundation

/// Confirmed source observations, seed merging and feed/clock state. The chart owns
/// visual interpolation and pixel reduction; neither belongs in this source buffer.
public struct PerpetualRealtimeSeries: Sendable {
    public enum Status: Sendable, Equatable { case waiting, live, stale, disconnected }
    public private(set) var points: [PerpetualMarkPoint] = []
    public private(set) var lastReceipt: Date?
    public private(set) var lastServerTime: Date?
    public private(set) var isConnected = false
    public private(set) var hasLiveData = false
    private var frozenTime: Date?
    public let staleAfter: TimeInterval
    public let duration: TimeInterval
    private let allowsZero: Bool
    private let preservesWindowPredecessor: Bool
    public init(duration: TimeInterval = 120, staleAfter: TimeInterval = 3, allowsZero: Bool = false,
                preservesWindowPredecessor: Bool = false) {
        self.duration = duration; self.staleAfter = staleAfter; self.allowsZero = allowsZero
        self.preservesWindowPredecessor = preservesWindowPredecessor
    }
    public mutating func seed(_ history: [PerpetualMarkPoint], end: Date) {
        var byDate: [Date: PerpetualMarkPoint] = [:]
        for point in history where isValid(point.price) && point.date <= end { byDate[point.date] = point }
        for point in points { byDate[point.date] = point }
        points = byDate.values.sorted { $0.date < $1.date }
        // A resumed HTTP seed can be newer than the last pre-background tick.
        // Move the frozen viewport to the newest real sample without claiming live connectivity.
        if let latest = points.last?.date, latest > clockTime(at: end), status(at: end) != .live {
            frozenTime = latest
        }
        trim(reference: max(lastServerTime ?? .distantPast, points.last?.date ?? end))
    }
    public mutating func append(_ point: PerpetualMarkPoint, receivedAt: Date) {
        guard isValid(point.price), point.date.timeIntervalSince1970.isFinite,
              points.last.map({ point.date >= $0.date }) ?? true else { return }
        if points.last?.date == point.date { points[points.count - 1] = point }
        else { points.append(point) }
        noteLiveEvent(serverTime: point.date, receivedAt: receivedAt)
        trim(reference: point.date)
    }
    public mutating func noteLiveEvent(serverTime: Date, receivedAt: Date) {
        if let previous = lastServerTime, serverTime < previous { return }
        lastServerTime = serverTime; lastReceipt = receivedAt
        isConnected = true; hasLiveData = true; frozenTime = nil
    }
    public mutating func disconnected(at now: Date) {
        frozenTime = clockTime(at: now)
        isConnected = false
    }
    public func status(at now: Date) -> Status {
        guard hasLiveData, let lastReceipt else { return .waiting }
        guard isConnected else { return .disconnected }
        return now.timeIntervalSince(lastReceipt) <= staleAfter ? .live : .stale
    }
    public func clockTime(at now: Date) -> Date {
        if let frozenTime { return frozenTime }
        guard let lastReceipt, let lastServerTime else { return points.last?.date ?? now }
        return lastServerTime.addingTimeInterval(min(staleAfter, max(0, now.timeIntervalSince(lastReceipt))))
    }
    public func viewport(at now: Date, duration: TimeInterval? = nil) -> ClosedRange<Date> {
        let span = duration ?? self.duration
        let end = clockTime(at: now)
        return end.addingTimeInterval(-span)...end.addingTimeInterval(span * 0.08)
    }
    private mutating func trim(reference: Date) {
        let cutoff = reference.addingTimeInterval(-duration - 1)
        if preservesWindowPredecessor, let predecessor = points.lastIndex(where: { $0.date <= cutoff }) {
            points.removeFirst(predecessor)
        } else {
            points = points.filter { $0.date >= cutoff }
        }
    }
    private func isValid(_ price: Double) -> Bool { price.isFinite && (allowsZero ? price >= 0 : price > 0) }
}
