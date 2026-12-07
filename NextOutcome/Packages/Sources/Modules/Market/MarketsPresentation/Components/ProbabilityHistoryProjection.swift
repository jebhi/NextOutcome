import Foundation
import DesignSystem
import MarketsDomain
import OrderbookDomain

/// Historical samples published together after all requests for one selection finish.
struct ProbabilityHistorySnapshot {
    var assets: [String] = []
    var range: ChartTimeRange?
    var points: [String: [PerpetualMarkPoint]] = [:]
    var failedAssets = Set<String>()

    func matches(assets: [String], range: ChartTimeRange) -> Bool {
        self.assets == assets && self.range == range
    }

    func chartHistories(assets: [String], range: ChartTimeRange,
                        recent: [String: [PerpetualMarkPoint]], end: Date) -> [String: [PerpetualMarkPoint]] {
        guard matches(assets: assets, range: range) else { return [:] }
        let start = range == .all ? Date.distantPast : end.addingTimeInterval(-range.duration)
        return Dictionary(uniqueKeysWithValues: assets.map { asset in
            guard let history = points[asset] else { return (asset, []) }
            return (asset, ProbabilityHistoryProjection.window(history + (recent[asset] ?? []), start: start, end: end))
        })
    }
}

/// Project defaults. The event instance's loading, replay and transition behavior is unverified.
struct EventProbabilityChartStrategy: Equatable {
    var playsIntroAnimation = true
    var retainsPreviousLineWhileLoading = true
    var showsWaitingHint = true
    var resetsIntroWhenRangeChanges = false
    var selectionAnimationDuration: TimeInterval = 0.18
}

struct ProbabilityHistorySelectionState: Equatable {
    private(set) var selectedRange: ChartTimeRange = .all
    private(set) var displayedRange: ChartTimeRange = .all
    private(set) var requestRevision: UInt64 = 0
    private(set) var dataRevision: UInt64 = 0
    private(set) var introReplayRevision: UInt64 = 0
    private var lastCommittedRange: ChartTimeRange?

    mutating func select(_ range: ChartTimeRange) {
        guard selectedRange != range else { return }
        selectedRange = range
        requestRevision &+= 1
    }

    mutating func invalidateCurrentRequest() { requestRevision &+= 1 }

    mutating func commit(range: ChartTimeRange, requestRevision: UInt64, hasRealData: Bool,
                         resetsIntro: Bool, refinesVisibleHistory: Bool = false) -> Bool {
        guard self.requestRevision == requestRevision, selectedRange == range else { return false }
        displayedRange = range
        guard hasRealData else { return true }
        let changesRange = lastCommittedRange.map { $0 != range } ?? false
        if changesRange || refinesVisibleHistory {
            dataRevision &+= 1
            if changesRange && resetsIntro { introReplayRevision &+= 1 }
        }
        lastCommittedRange = range
        return true
    }
}

enum ProbabilityHistoryProjection {
    static func normalized(_ points: [PriceHistoryPoint], start: Date, end: Date) -> [PerpetualMarkPoint] {
        let samples = points.compactMap { point -> PerpetualMarkPoint? in
            guard point.price >= 0, point.price <= 1 else { return nil }
            return .init(date: point.date, price: NSDecimalNumber(decimal: point.price).doubleValue)
        }
        return window(samples, start: start, end: end)
    }

    /// Retains the last real observation at or before the left edge for step-line clipping.
    static func window(_ points: [PerpetualMarkPoint], start: Date, end: Date) -> [PerpetualMarkPoint] {
        guard start.timeIntervalSince1970.isFinite, end.timeIntervalSince1970.isFinite, start <= end else { return [] }
        var byDate: [Date: PerpetualMarkPoint] = [:]
        for point in points where point.date.timeIntervalSince1970.isFinite
            && point.date <= end && point.price.isFinite && point.price >= 0 && point.price <= 1 {
            byDate[point.date] = point
        }
        let ordered = byDate.values.sorted { $0.date < $1.date }
        let firstInside = ordered.firstIndex { $0.date > start } ?? ordered.endIndex
        return Array(ordered[max(0, firstInside - 1)...])
    }
}
