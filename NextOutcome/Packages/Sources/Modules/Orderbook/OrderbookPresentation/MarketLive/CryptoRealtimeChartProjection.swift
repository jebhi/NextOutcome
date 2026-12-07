import Foundation
import OrderbookDomain
import DesignSystem

/// Source-price validation stays in the asset adapter, not in the shared axis.
enum CryptoRealtimeChartProjection {
    // This is the app's existing feed-staleness policy, not a recovered path constant.
    static let staleAfter: TimeInterval = 15

    static func livePriceDuration(roundDuration: TimeInterval, symbol: String? = nil) -> TimeInterval {
        if roundDuration == 300, symbol?.uppercased() == "BTC" { return 29.94 }
        // Nov 28 Live recording: ~970 plot pixels, ~32 pixels/second on the BTC round.
        return roundDuration == 300 ? 30 : 60
    }

    static func priceConfiguration(start: Date, end: Date, liveDuration: TimeInterval?, isLive: Bool,
                                   baseline: Double?, baselineLabel: String, symbol: String? = nil) -> RealtimeChartConfiguration {
        let fiveMinutes = end.timeIntervalSince(start) == 300
        let window: RealtimeChartWindow
        if let liveDuration {
            window = .rolling(duration: liveDuration)
        } else if fiveMinutes {
            window = .since(start: start.timeIntervalSince1970)
        } else {
            window = .fixed(start: start.timeIntervalSince1970, end: end.timeIntervalSince1970)
        }
        // Current feeds omit the per-market axis payload. The BTC rolling view
        // has a measured profile; other spot views use the generic fallback.
        var configuration = RealtimeChartConfiguration(window: window,
                     axis: fiveMinutes ? .spotPriceUSD : .automatic(.init(paddingFraction: 0.14, minimumRelativeSpan: 0.00004)),
                     isLive: isLive, liveEnd: end.timeIntervalSince1970,
                     lineStyle: fiveMinutes && liveDuration != nil ? .spotPriceSpline : .smooth,
                     baseline: baseline, baselineLabel: baselineLabel, showsLegend: false, showsEndpointLabels: false,
                     staleAfter: staleAfter, showsEndpointEffects: true, plotWidthFraction: 0.8,
                     continuousLiveUpdates: true, liveClockResumeDuration: 0.35)
        configuration.spotTargetAtPlotEdge = fiveMinutes && liveDuration != nil
        if configuration.spotTargetAtPlotEdge {
            // One quote of presentation latency lets a frame interpolate between known prices.
            configuration.spotPlaybackDelay = 1
            configuration.maximumGap = staleAfter
            // Recording: stable peaks and troughs span ~505 px across a ~970 px plot.
            configuration.maximumPriceHeightToWidth = 0.54
            configuration.showsTimeLabels = false
            configuration.showsInspectionReadout = false
            if symbol?.uppercased() == "BTC" {
                // E5929DEE: effective geometry and time constant of the visible curve.
                // USD 0.01 keeps a single or flat quote centered at the header's precision.
                configuration.maximumPriceHeightToWidth = 404.08 / 776
                configuration.spotPriceAxis.liveAxis = .init(headroom: 0, expandRate: 1,
                    contractRate: -expm1(-1 / (60 * 0.725)), snap: 0, minimumSpan: 0.01)
                configuration.spotPriceAxis.tracking = .visibleExtrema(minimumTickSpacingToWidth: 92.0 / 776)
            }
        }
        return configuration
    }

    static func samples(_ points: [CryptoSpotPricePoint]) -> [RealtimeChartSample] {
        var byTime: [TimeInterval: Double] = [:]
        for point in points {
            let time = point.date.timeIntervalSince1970
            let value = NSDecimalNumber(decimal: point.price).doubleValue
            guard time.isFinite, value.isFinite, value > 0 else { continue }
            byTime[time] = value
        }
        let ordered = byTime.sorted { $0.key < $1.key }
        return ordered.map { point in
            .init(timestamp: point.key, value: point.value)
        }
    }

    static func penTraceProjection(_ samples: [RealtimeChartSample], liveWindow: TimeInterval?,
                                   liveStart: TimeInterval?, liveEnd: TimeInterval?,
                                   delay: TimeInterval? = nil) -> [RealtimeChartSample]? {
        guard liveWindow != nil, liveStart == nil, liveEnd == nil else { return nil }
        // A missing source delay follows the recovered caller fallback.
        return penTrace(samples, delay: delay ?? 1.25)
    }

    static func penTrace(_ samples: [RealtimeChartSample], delay: TimeInterval = 1.25) -> [RealtimeChartSample] {
        let ordered = samples.enumerated()
            .filter { $0.element.timestamp.isFinite && $0.element.value.isFinite }
            .sorted {
                $0.element.timestamp == $1.element.timestamp
                    ? $0.offset < $1.offset
                    : $0.element.timestamp < $1.element.timestamp
            }
        var points: [RealtimeChartSample] = []
        for (_, sample) in ordered {
            if points.last?.timestamp == sample.timestamp {
                points[points.count - 1] = sample
            } else {
                points.append(sample)
            }
        }
        guard let first = points.first else { return [] }
        let offset = delay.isFinite ? delay : 1.25
        guard points.count > 1 else {
            return [.init(timestamp: first.timestamp + offset, value: first.value,
                          startsNewSegment: first.startsNewSegment)]
        }

        var output: [RealtimeChartSample] = []
        var previousSlope: Double?
        for index in 0..<(points.count - 1) {
            let left = points[index]
            let right = points[index + 1]
            let dt = right.timestamp - left.timestamp
            guard dt > 0 else { continue }
            let slope = (right.value - left.value) / dt
            let tangent: Double
            if let previousSlope {
                if slope > 0 {
                    tangent = min(max(previousSlope, 0), 3 * slope)
                } else if slope < 0 {
                    tangent = max(min(previousSlope, 0), 3 * slope)
                } else {
                    tangent = 0
                }
            } else {
                tangent = slope
            }
            let count = max(1, Int(ceil(dt / 0.1)))
            for sampleIndex in 0..<count {
                let u = Double(sampleIndex) / Double(count)
                let u2 = u * u
                let u3 = u2 * u
                let h00 = 2 * u3 - 3 * u2 + 1
                let h10 = u3 - 2 * u2 + u
                let h01 = 3 * u2 - 2 * u3
                let h11 = u3 - u2
                let value = left.value * h00 + tangent * dt * h10
                    + right.value * h01 + slope * dt * h11
                output.append(.init(timestamp: left.timestamp + dt * u + offset, value: value,
                                    startsNewSegment: sampleIndex == 0 && left.startsNewSegment))
            }
            previousSlope = slope
        }
        if let last = points.last {
            output.append(.init(timestamp: last.timestamp + offset, value: last.value,
                                startsNewSegment: last.startsNewSegment))
        }
        return output
    }

    static func time(last: Date?, reference: Date?, end: Date, closed: Bool) -> TimeInterval {
        let latest = last ?? reference ?? end
        return (closed ? min(end, latest) : min(end, max(latest, reference ?? latest))).timeIntervalSince1970
    }

    static func isStale(last: Date?, reference: Date?) -> Bool {
        guard let last, let reference else { return false }
        return reference.timeIntervalSince(last) > staleAfter
    }
}
