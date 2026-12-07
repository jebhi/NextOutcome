import Foundation
import MarketsDomain
import DesignSystem

/// The browse chart keeps hourly REST observations and exactly one genuine latest
/// mark. It is not a live-day accumulator and never advances time on its own.
struct PerpetualPreviewSeries: Equatable {
    private(set) var history: [PerpetualMarkPoint] = []
    private(set) var endpoint: PerpetualMarkPoint?
    private(set) var samples: [RealtimeChartSample] = []
    private(set) var version: UInt64 = 0

    var time: TimeInterval { samples.last?.timestamp ?? 0 }

    mutating func setHistory(_ points: [PerpetualMarkPoint]) {
        let valid = RealtimeChartReducer.normalized(points.filter {
            $0.date.timeIntervalSince1970.isFinite && $0.price.isFinite && $0.price > 0
        }.map { .init(timestamp: $0.date.timeIntervalSince1970, value: $0.price) }).map {
            PerpetualMarkPoint(date: Date(timeIntervalSince1970: $0.timestamp), price: $0.value)
        }
        guard let last = valid.last else {
            if !history.isEmpty { history.removeAll(keepingCapacity: true); rebuild() }
            return
        }
        let cutoff = last.date.addingTimeInterval(-PerpetualChartRange.day.duration)
        var hourly: [PerpetualMarkPoint] = []
        var previousHour: Double?
        // The production endpoint requests 1h marks. Even a denser recovery response
        // cannot turn this preview into an accumulating tick series. Each retained
        // point (including the first-value baseline) is an actual server observation.
        for point in valid where point.date >= cutoff {
            let hour = floor(point.date.timeIntervalSince1970 / 3600)
            if hour != previousHour { hourly.append(point); previousHour = hour }
        }
        guard hourly != history else { return }
        history = hourly
        rebuild()
    }

    mutating func setEndpoint(price: Decimal?, timestamp: Date?) {
        guard let price, let timestamp else { return }
        let value = NSDecimalNumber(decimal: price).doubleValue
        guard value.isFinite, value > 0, timestamp.timeIntervalSince1970.isFinite else { return }
        let next = PerpetualMarkPoint(date: timestamp, price: value)
        if let last = history.last, next.date < last.date { return }
        if let endpoint, next.date < endpoint.date { return }
        guard endpoint != next else { return }
        endpoint = next
        rebuild()
    }

    func configuration(fillsArea: Bool) -> RealtimeChartConfiguration {
        var config = RealtimeChartConfiguration.sparkline(
            window: .fixed(start: time - PerpetualChartRange.day.duration, end: time),
            axis: .automatic(.init(paddingFraction: 0.16, minimumRelativeSpan: 0.00002)), isLive: false)
        config.showsArea = fillsArea
        config.baseline = history.first?.price ?? samples.first?.value
        config.lineWidth = 2
        config.tailTransitionDuration = 0
        config.axisTransitionDuration = 0
        config.viewportTransitionDuration = 0
        config.releaseTransitionDuration = 0
        config.staleAfter = nil
        return config
    }

    private mutating func rebuild() {
        var points = history
        if let endpoint, endpoint.date >= (history.last?.date ?? .distantPast) {
            if points.last?.date == endpoint.date { points[points.count - 1] = endpoint }
            else { points.append(endpoint) }
        }
        let next = points.map { RealtimeChartSample(timestamp: $0.date.timeIntervalSince1970, value: $0.price) }
        guard next != samples else { return }
        samples = next
        version &+= 1
    }
}
