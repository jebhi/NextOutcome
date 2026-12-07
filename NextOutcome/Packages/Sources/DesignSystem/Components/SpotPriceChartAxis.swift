import Foundation

/// Stateful raw-price axis fit and display transition for live USD charts.
struct SpotPriceChartAxis {
    static let tickCount = 10

    static func windowTicks(_ mapping: RealtimeChartMapping, minimumSpacingToWidth: Double) -> [RealtimeChartTick] {
        guard mapping.innerHeight > 0 else { return [] }
        let unitsPerPoint = mapping.axis.span / mapping.innerHeight
        let minimumStep = unitsPerPoint * mapping.width * minimumSpacingToWidth
        guard minimumStep.isFinite, minimumStep > 0 else { return [] }
        let decade = pow(10, floor(log10(minimumStep)))
        guard decade > 0 else { return [] }
        let step = [1.0, 2, 5, 10].map { $0 * decade }.first { $0 >= minimumStep } ?? 10 * decade
        guard step.isFinite else { return [] }
        let margin = mapping.padding * unitsPerPoint
        let first = ceil((mapping.axis.lower - margin) / step)
        let last = floor((mapping.axis.upper + margin) / step)
        guard first.isFinite, last.isFinite, first <= last else { return [] }
        let precision = max(0, min(12, -Int(floor(log10(step)))))
        return (0...Int(min(last - first, 99))).map { offset in
            .init(value: (first + Double(offset)) * step, precision: precision)
        }
    }

    /// Blend adjacent decimal grids by their spacing on screen. This is a
    /// presentation choice and does not participate in fitting the price axis.
    static func displayTicks(_ mapping: RealtimeChartMapping) -> [RealtimeChartTick] {
        let span = mapping.axis.span
        let rough = span * 60 / max(1, mapping.innerHeight)
        guard rough.isFinite, rough > 0 else { return [] }
        let unit = pow(10, floor(log10(rough)))
        guard unit > 0 else { return [] }
        let fraction = rough / unit
        let fine = (fraction < 2 ? 1.0 : fraction < 5 ? 2 : 5) * unit
        let coarse = (fraction < 2 ? 2.0 : fraction < 5 ? 5 : 10) * unit
        let blend = min(1, max(0, log(rough / fine) / log(coarse / fine)))
        var ticks: [Double: RealtimeChartTick] = [:]
        // An integer index on the common decimal grid gives repeated prices stable keys.
        for (step, weight) in [(fine, 1 - blend), (coarse, blend)] {
            guard weight > 0 else { continue }
            let first = floor(mapping.axis.lower / step)
            let precision = max(0, min(12, -Int(floor(log10(step)))))
            for offset in 0..<100 {
                let index = first + Double(offset)
                let key = (index * (step / unit).rounded()).rounded()
                let value = key * unit
                if value > mapping.axis.upper + step { break }
                guard value.isFinite else { continue }
                let previous = ticks[key]?.opacity ?? 0
                ticks[key] = .init(value: value, precision: precision, opacity: min(1, previous + weight))
            }
        }
        return ticks.values.sorted { $0.value < $1.value }
    }

    private var candidate: RealtimeChartRange?
    private var currentPrice: Double?
    private var target: RealtimeChartRange?
    private var displayed: RealtimeChartRange?
    private var narrowSince: TimeInterval?
    private var lastFrameTime: TimeInterval?
    private var configuration = RealtimeChartSpotAxisConfiguration()

    mutating func fit(low: Double, high: Double, latest: Double,
                      configuration: RealtimeChartSpotAxisConfiguration = .init()) {
        guard low.isFinite, high.isFinite, latest.isFinite, high >= low else { return }

        let rawSpan = high - low
        let priceScale = max(abs(latest), abs(high), abs(low))
        let paddingFit = configuration.effectivePaddingRatio + configuration.extraPadding
        let fitted: RealtimeChartRange

        if let liveAxis = configuration.liveAxis {
            let scaledMinimum = priceScale > 0 && priceScale < 100
                ? min(liveAxis.minimumSpan, max(priceScale * 0.00002, 1e-12))
                : liveAxis.minimumSpan
            let base = max(rawSpan, scaledMinimum, 1e-12)
            let span = base * (1 + 2 * liveAxis.headroom)
            let center = low / 2 + high / 2
            fitted = .init(lower: center - span / 2, upper: center + span / 2)
        } else {
            // Scale-invariant minimum span so low-price coins (XRP, DOGE, HBAR, micro-caps)
            // display the same proportional price movement amplitude as high-price assets.
            let scaleFloor = priceScale > 0 ? min(0.01, max(priceScale * 0.00002, 1e-12)) : 0.01
            let minimumSpan = max(0.1 * rawSpan, scaleFloor)
            let base = max(rawSpan, minimumSpan)
            let gap = max(minimumSpan - rawSpan, 0) / 2
            let padding = max(paddingFit, 0) * base
            var lower = low - gap - padding
            var upper = high + gap + padding

            let candidateRange = upper - lower
            let minimumVisualRange = configuration.effectiveMinimumVisualRange(latest: latest)
            let wanted = minimumVisualRange * (1 + 2 * paddingFit)
            if wanted.isFinite, wanted > candidateRange, wanted > 0 {
                let center = lower / 2 + upper / 2
                lower = center - wanted / 2
                upper = center + wanted / 2
            }
            fitted = .init(lower: lower, upper: upper)
        }

        guard fitted.lower.isFinite, fitted.upper.isFinite, fitted.upper > fitted.lower else { return }
        candidate = fitted
        currentPrice = latest
        self.configuration = configuration
    }

    mutating func frame(at time: TimeInterval, immediate: Bool, followsVisibleRange: Bool = false) -> RealtimeChartRange? {
        guard let candidate else { return displayed }
        let elapsed = max(0, time - (lastFrameTime ?? time))
        let dt = configuration.tracksVisibleExtrema ? elapsed : min(0.1, elapsed)
        lastFrameTime = time
        guard !immediate, let oldTarget = target, var range = displayed else {
            target = candidate
            displayed = candidate
            narrowSince = nil
            return candidate
        }

        let extendsOldTarget = candidate.lower < oldTarget.lower || candidate.upper > oldTarget.upper
        if extendsOldTarget || followsVisibleRange || configuration.tracksVisibleExtrema {
            target = candidate
            narrowSince = nil
        } else if candidate.span < 0.6 * oldTarget.span {
            if narrowSince == nil { narrowSince = time }
            if let narrowSince, time - narrowSince >= 4 {
                target = candidate
                self.narrowSince = nil
            }
        } else {
            narrowSince = nil
        }

        let goal = target ?? oldTarget
        range.lower = advance(range.lower, toward: goal.lower, expanding: goal.lower < range.lower,
                              duration: dt, targetSpan: goal.span)
        range.upper = advance(range.upper, toward: goal.upper, expanding: goal.upper > range.upper,
                              duration: dt, targetSpan: goal.span)

        if let price = currentPrice, price < range.lower || price > range.upper {
            let pad = configuration.effectivePaddingRatio * candidate.span
            if price < range.lower { range.lower = min(range.lower, price - pad) }
            if price > range.upper { range.upper = max(range.upper, price + pad) }
        }

        displayed = range
        return range
    }

    var isMoving: Bool { displayed != target || narrowSince != nil }

    mutating func resume(at time: TimeInterval) {
        lastFrameTime = time
        narrowSince = nil
    }

    private func advance(_ value: Double, toward bound: Double, expanding: Bool,
                         duration: TimeInterval, targetSpan: Double) -> Double {
        let delta = bound - value
        if let liveAxis = configuration.liveAxis {
            let snap = max(liveAxis.snap, 0.000000001) * targetSpan
            guard abs(delta) > snap else { return bound }
            let rate = expanding ? liveAxis.expandRate : liveAxis.contractRate
            if rate == 1 { return bound }
            let frameCount = max(0, duration) * 60
            let fraction = 1 - pow(1 - rate, frameCount)
            return value + delta * fraction
        }

        guard abs(delta) > 0.0005 * targetSpan else { return bound }
        let timeConstant = expanding ? 0.3 : 1.2
        return value + delta * (1 - exp(-duration / timeConstant))
    }
}
