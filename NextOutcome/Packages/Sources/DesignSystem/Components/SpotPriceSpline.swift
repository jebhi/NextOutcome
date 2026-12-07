import Foundation

/// Pixel-space rendering of the recovered time-domain Hermite quote interpolation.
enum SpotPriceSpline {
    static func controls(in points: [RealtimeChartPoint], endingAt i: Int) -> (RealtimeChartPoint, RealtimeChartPoint)? {
        let a = points[i - 1], b = points[i]
        let width = b.x - a.x
        guard width > 0, !b.startsNewSegment else { return nil }
        let slope = (b.y - a.y) / width
        var leftSlope = slope
        if i >= 2, !a.startsNewSegment, a.x > points[i - 2].x {
            let previous = points[i - 2]
            leftSlope = limited((a.y - previous.y) / (a.x - previous.x), against: slope)
        }
        let offset = width / 3
        return (.init(x: a.x + offset, y: a.y + offset * leftSlope),
                .init(x: b.x - offset, y: b.y - offset * slope))
    }

    /// Evaluate a known, unbroken quote interval at a viewport edge.
    static func sample(in points: [RealtimeChartSample], endingAt i: Int, time: TimeInterval) -> RealtimeChartSample {
        let a = points[i - 1], b = points[i]
        let duration = b.timestamp - a.timestamp
        let delta = b.value - a.value
        let slope = delta / duration
        var leftSlope = slope
        if i >= 2, !a.startsNewSegment {
            let previous = points[i - 2]
            leftSlope = limited((a.value - previous.value) / (a.timestamp - previous.timestamp), against: slope)
        }
        let u = (time - a.timestamp) / duration
        let value = a.value + delta * u * u * (2 - u) + leftSlope * duration * u * (1 - u) * (1 - u)
        return .init(timestamp: time, value: value)
    }

    /// The one-second TWAP topic republishes the previous value when no oracle report
    /// arrived (about a third of seconds in the captured feeds). A held run that a new
    /// value closes within this span carries no price of its own: up to two held reports.
    static let heldQuoteBridge: TimeInterval = 3.5

    /// Path geometry without bridged held copies. The first copy of every value and any
    /// trailing or long hold stay, so the curve passes only through observed prices.
    static func bridgingHeldQuotes(_ samples: [RealtimeChartSample]) -> [RealtimeChartSample] {
        var output: [RealtimeChartSample] = []
        output.reserveCapacity(samples.count)
        var start = 0
        while start < samples.count {
            let end = heldRunEnd(samples, from: start)
            output.append(samples[start])
            let closing = end + 1
            let bridged = end > start && closing < samples.count && !samples[closing].startsNewSegment
                && samples[closing].timestamp - samples[start].timestamp <= heldQuoteBridge
            if end > start && !bridged { output.append(contentsOf: samples[(start + 1)...end]) }
            start = end + 1
        }
        return output
    }

    /// While a trailing hold may still be bridged, playback waits at its first copy, so the
    /// bridge never redraws a curve the cursor already revealed.
    static func playbackLimit(_ samples: [RealtimeChartSample]) -> TimeInterval? {
        guard let last = samples.last else { return nil }
        var start = samples.count - 1
        while start > 0, !samples[start].startsNewSegment, samples[start - 1].value == last.value { start -= 1 }
        let held = samples[start]
        return start < samples.count - 1 && last.timestamp - held.timestamp < heldQuoteBridge ? held.timestamp : last.timestamp
    }

    private static func heldRunEnd(_ samples: [RealtimeChartSample], from start: Int) -> Int {
        var end = start
        while end + 1 < samples.count, !samples[end + 1].startsNewSegment,
              samples[end + 1].value == samples[start].value { end += 1 }
        return end
    }

    private static func limited(_ previousSlope: Double, against slope: Double) -> Double {
        guard slope != 0, previousSlope.sign == slope.sign else { return 0 }
        return slope < 0
            ? max(previousSlope, 3 * slope)
            : min(previousSlope, 3 * slope)
    }
}
