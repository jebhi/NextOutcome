import Foundation

/// A source observation, not an animation sample. Zero is valid (including 0% probability).
public struct RealtimeChartSample: Equatable, Sendable {
    public var timestamp: TimeInterval
    public var value: Double
    public var startsNewSegment: Bool

    public init(timestamp: TimeInterval, value: Double, startsNewSegment: Bool = false) {
        self.timestamp = timestamp
        self.value = value
        self.startsNewSegment = startsNewSegment
    }
}

public struct RealtimeChartSeries: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Source observations. These remain suitable for inspection and quote reporting.
    public var samples: [RealtimeChartSample]
    /// Optional one-time path projection derived from source observations.
    /// It never becomes the stored source history or the live-price target.
    public var penTraceSamples: [RealtimeChartSample]?
    /// Increment for source edits, including historical corrections. Identity is independent of rank.
    public var pointsVersion: UInt64

    public init(id: String, name: String, samples: [RealtimeChartSample], pointsVersion: UInt64 = 0,
                penTraceSamples: [RealtimeChartSample]? = nil) {
        self.id = id
        self.name = name
        self.samples = samples
        self.pointsVersion = pointsVersion
        self.penTraceSamples = penTraceSamples
    }
}

public enum RealtimeChartWindow: Equatable, Sendable {
    case fixed(start: TimeInterval, end: TimeInterval)
    case rolling(duration: TimeInterval)
    /// Expands from an explicit start to the live cursor until the round ends.
    case since(start: TimeInterval)

    var followsCursor: Bool {
        if case .fixed = self { return false }
        return true
    }
}

public struct RealtimeChartAutoAxis: Equatable, Sendable {
    public var paddingFraction: Double
    public var minimumSpan: Double
    public var minimumRelativeSpan: Double
    public var includesBaseline: Bool

    public init(paddingFraction: Double = 0.12, minimumSpan: Double = 1e-12,
                minimumRelativeSpan: Double = 0.002, includesBaseline: Bool = true) {
        self.paddingFraction = max(0, paddingFraction)
        self.minimumSpan = max(1e-12, minimumSpan)
        self.minimumRelativeSpan = max(0, minimumRelativeSpan)
        self.includesBaseline = includesBaseline
    }
}

public enum RealtimeChartAxis: Equatable, Sendable {
    case fixed(min: Double, max: Double)
    case automatic(RealtimeChartAutoAxis = .init())
    case spotPriceUSD
}

public typealias RealtimeChartAxisPolicy = RealtimeChartAxis

/// Coefficients for the per-boundary spot price axis update.
public struct RealtimeChartLiveAxis: Equatable, Sendable {
    public var headroom: Double
    public var expandRate: Double
    public var contractRate: Double
    public var snap: Double
    public var minimumSpan: Double

    public init(headroom: Double, expandRate: Double, contractRate: Double, snap: Double, minimumSpan: Double) {
        self.headroom = Self.nonnegative(headroom)
        self.expandRate = Self.unitInterval(expandRate)
        self.contractRate = Self.unitInterval(contractRate)
        self.snap = Self.nonnegative(snap)
        self.minimumSpan = Self.nonnegative(minimumSpan)
    }

    private static func nonnegative(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }

    private static func unitInterval(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }
}

/// Settings for the raw USD price axis. Defaults match the recovered no-LiveAxis path.
public struct RealtimeChartSpotAxisConfiguration: Equatable, Sendable {
    public enum Tracking: Equatable, Sendable {
        case adaptive
        /// Track the extrema of the visible curve and select a single decimal tick grid.
        case visibleExtrema(minimumTickSpacingToWidth: Double)
    }

    public var axisPaddingRatio: Double?
    public var extraPadding: Double
    public var minimumVisualRange: Double?
    public var liveAxis: RealtimeChartLiveAxis?
    public var tracking: Tracking = .adaptive

    var tracksVisibleExtrema: Bool {
        if case .visibleExtrema = tracking { return true }
        return false
    }

    public init(axisPaddingRatio: Double? = nil, extraPadding: Double = 0,
                minimumVisualRange: Double? = nil, liveAxis: RealtimeChartLiveAxis? = nil) {
        self.axisPaddingRatio = axisPaddingRatio.flatMap { $0.isFinite ? max(0, $0) : nil }
        self.extraPadding = extraPadding.isFinite ? max(0, extraPadding) : 0
        self.minimumVisualRange = minimumVisualRange.flatMap { $0.isFinite ? max(0, $0) : nil }
        self.liveAxis = liveAxis
    }

    var effectivePaddingRatio: Double {
        axisPaddingRatio ?? liveAxis?.headroom ?? 0.015
    }

    func effectiveMinimumVisualRange(latest: Double) -> Double {
        minimumVisualRange ?? liveAxis?.headroom ?? max(0, abs(latest) * 0.00004)
    }
}

public enum RealtimeChartLineStyle: Equatable, Sendable {
    case linear
    /// Cubic geometry joins the supplied points without generating observations.
    case smooth
    case spotPriceSpline
    case stepEnd
    case roundedStepEnd
}

/// The durations below are project tuning, not recovered official easing constants.
/// Geometry, body/head separation, >=1s folding and the 1% axis bake threshold follow
/// the bounded ARM64 evidence; all source/market semantics remain with the caller.
public enum RealtimeChartPresentation: Equatable, Sendable {
    case standard, probabilityHistory, perpetualLive
    /// Compact probability history with causal inspection and point-adjacent labels.
    case marketDetail
}

public struct RealtimeChartConfiguration: Equatable, Sendable {
    public var presentation: RealtimeChartPresentation = .standard
    public var playsIntroAnimation = false
    /// Explicit caller request to replay the intro for a newly submitted dataset.
    public var introReplayRevision: UInt64?
    /// A caller-defined line transition for an already committed dataset.
    public var dataUpdateAnimation: RealtimeChartDataUpdateAnimation?

    public var window: RealtimeChartWindow
    public var axis: RealtimeChartAxis
    public var isLive: Bool
    /// Optional authoritative live/round boundary. It does not manufacture a closing observation.
    public var liveEnd: TimeInterval?
    /// Enables the per-frame live-tip easing only for callers with a real live target.
    public var easesLiveTip: Bool
    public var showsArea: Bool
    public var lineStyle: RealtimeChartLineStyle
    /// Optional time bucket override; otherwise one bucket per horizontal plot point.
    public var bucketSeconds: TimeInterval?
    public var baseline: Double?
    public var baselineLabel: String
    /// In the rolling spot view the round target can sit outside the visible quote range.
    public var spotTargetAtPlotEdge = false
    /// Display time buffered behind the latest observation on a live spot series.
    public var spotPlaybackDelay: TimeInterval?
    public var showsAxes: Bool
    public var showsTimeLabels: Bool
    public var showsLegend: Bool
    public var showsInspectionReadout: Bool
    public var allowsInspection: Bool
    public var showsEndpointLabels: Bool
    public var showsEndpointEffects: Bool
    public var continuousLiveUpdates: Bool
    /// Optional plot fraction reserves stable space for the trailing price axis.
    public var plotWidthFraction: Double?
    public var lineWidth: Double
    public var verticalPadding: Double
    /// Limit the price drawing height relative to plot width, leaving ticks free to fill the canvas.
    public var maximumPriceHeightToWidth: Double?
    public var maximumGap: TimeInterval?
    public var staleAfter: TimeInterval?
    public var headDuration: TimeInterval
    public var tailTransitionDuration: TimeInterval
    public var axisTransitionDuration: TimeInterval
    public var viewportTransitionDuration: TimeInterval
    public var releaseTransitionDuration: TimeInterval
    /// Asset charts resume their held live clock with the recovered cubic timing.
    /// Other chart presentations keep their existing viewport transition.
    public var liveClockResumeDuration: TimeInterval?
    public var spotPriceAxis: RealtimeChartSpotAxisConfiguration

    public init(window: RealtimeChartWindow, axis: RealtimeChartAxisPolicy = .automatic(), isLive: Bool = true,
                liveEnd: TimeInterval? = nil, easesLiveTip: Bool = false,
                showsArea: Bool = false, lineStyle: RealtimeChartLineStyle = .smooth,
                bucketSeconds: TimeInterval? = nil, baseline: Double? = nil, baselineLabel: String = "Baseline", showsAxes: Bool = true,
                showsTimeLabels: Bool = true, showsLegend: Bool = true, showsInspectionReadout: Bool = true,
                allowsInspection: Bool = true, showsEndpointLabels: Bool = true, lineWidth: Double = 2,
                verticalPadding: Double = 8, maximumGap: TimeInterval? = nil, staleAfter: TimeInterval? = 30,
                headDuration: TimeInterval = 1, tailTransitionDuration: TimeInterval = 0.22,
                axisTransitionDuration: TimeInterval = 0.28, viewportTransitionDuration: TimeInterval = 0.28,
                releaseTransitionDuration: TimeInterval = 0.32,
                showsEndpointEffects: Bool = false, plotWidthFraction: Double? = nil,
                continuousLiveUpdates: Bool = false, liveClockResumeDuration: TimeInterval? = nil,
                spotPriceAxis: RealtimeChartSpotAxisConfiguration = .init()) {
        self.window = window; self.axis = axis; self.isLive = isLive; self.liveEnd = liveEnd
        self.easesLiveTip = easesLiveTip
        self.showsArea = showsArea; self.lineStyle = lineStyle; self.bucketSeconds = bucketSeconds; self.baseline = baseline
        self.baselineLabel = baselineLabel; self.showsAxes = showsAxes; self.showsTimeLabels = showsTimeLabels
        self.showsLegend = showsLegend; self.showsInspectionReadout = showsInspectionReadout
        self.allowsInspection = allowsInspection; self.showsEndpointLabels = showsEndpointLabels
        self.showsEndpointEffects = showsEndpointEffects
        self.continuousLiveUpdates = continuousLiveUpdates
        self.plotWidthFraction = plotWidthFraction.flatMap { $0.isFinite ? min(1, max(0.5, $0)) : nil }
        self.lineWidth = max(1, lineWidth); self.verticalPadding = max(0, verticalPadding)
        self.maximumGap = maximumGap; self.staleAfter = staleAfter; self.headDuration = max(1, headDuration)
        self.tailTransitionDuration = max(0, tailTransitionDuration)
        self.axisTransitionDuration = max(0, axisTransitionDuration)
        self.viewportTransitionDuration = max(0, viewportTransitionDuration)
        self.releaseTransitionDuration = max(0, releaseTransitionDuration)
        self.liveClockResumeDuration = liveClockResumeDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.spotPriceAxis = spotPriceAxis
    }

    public static func probabilityDetail(window: RealtimeChartWindow, isLive: Bool,
                                         liveEnd: TimeInterval? = nil) -> Self {
        var configuration = Self(window: window, axis: .fixed(min: 0, max: 1), isLive: isLive,
                                 liveEnd: liveEnd, lineStyle: .stepEnd, showsAxes: false,
                                 showsTimeLabels: false, showsLegend: false, showsInspectionReadout: false,
                                 showsEndpointLabels: false, staleAfter: 15)
        configuration.presentation = .marketDetail
        return configuration
    }

    public static func sparkline(window: RealtimeChartWindow, axis: RealtimeChartAxis = .automatic(),
                                 isLive: Bool = false) -> Self {
        .init(window: window, axis: axis, isLive: isLive, showsAxes: false, showsTimeLabels: false,
              showsLegend: false, showsInspectionReadout: false, allowsInspection: false,
              showsEndpointLabels: false, verticalPadding: 4)
    }
}

public struct RealtimeChartDataUpdateAnimation: Equatable, Sendable {
    public let revision: UInt64
    public let duration: TimeInterval

    public init(revision: UInt64, duration: TimeInterval) {
        self.revision = revision
        self.duration = duration
    }
}

struct RealtimeChartIntroState {
    static let duration: TimeInterval = 0.5
    static let animationKey = "introStroke"
    private(set) var hasPlayedIntro = false
    private var replayRevision: UInt64?

    mutating func updateReplayRevision(_ revision: UInt64?) {
        defer { replayRevision = revision }
        if let revision, revision != replayRevision { hasPlayedIntro = false }
    }

    mutating func beginIfEligible(enabled: Bool, hasBounds: Bool, hasPreparedPath: Bool, reduceMotion: Bool) -> Bool {
        guard enabled, hasBounds, hasPreparedPath, !hasPlayedIntro else { return false }
        hasPlayedIntro = true
        return !reduceMotion
    }
}

public struct RealtimeChartRange: Equatable, Sendable {
    public var lower: Double
    public var upper: Double
    public var span: Double { max(upper - lower, 1e-12) }
    public init(lower: Double, upper: Double) { self.lower = lower; self.upper = upper }
}

public struct RealtimeChartPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var startsNewSegment: Bool
    public init(x: Double, y: Double, startsNewSegment: Bool = false) {
        self.x = x; self.y = y; self.startsNewSegment = startsNewSegment
    }
}

/// Resolves point-adjacent labels supplied in ascending vertical order.
/// The same geometry is used by the native chart and Foundation regression tests.
enum RealtimeChartInspectionLabelLayout {
    static func resolve(_ preferred: [CGRect], in bounds: CGRect, cursorX: CGFloat? = nil, gap: CGFloat = 4) -> [CGRect] {
        guard !preferred.isEmpty, bounds.width > 0, bounds.height > 0 else { return [] }
        let spacing = min(max(0, gap), bounds.height / CGFloat(preferred.count * 2))
        let maximumHeight = max(0, (bounds.height - spacing * CGFloat(preferred.count - 1)) / CGFloat(preferred.count))
        let cursorGap: CGFloat = 10
        let widest = min(bounds.width, preferred.map { max(0, $0.width) }.max() ?? 0)
        let leading = cursorX.map { $0 - bounds.minX >= widest + cursorGap } ?? false
        var resolved: [CGRect] = []
        var precedingBottom = bounds.minY
        for preferredRect in preferred {
            var rect = preferredRect
            rect.size.width = min(bounds.width, max(0, rect.width))
            rect.size.height = min(maximumHeight, max(0, rect.height))
            if let cursorX {
                let availableWidth = leading ? cursorX - bounds.minX - cursorGap : bounds.maxX - cursorX - cursorGap
                rect.size.width = min(rect.width, max(0, availableWidth))
                rect.origin.x = leading ? cursorX - cursorGap - rect.width : cursorX + cursorGap
            }
            rect.origin.x = min(max(bounds.minX, rect.minX), bounds.maxX - rect.width)
            let y = min(max(bounds.minY, rect.minY), bounds.maxY - rect.height)
            rect.origin.y = max(precedingBottom, y)
            resolved.append(rect)
            precedingBottom = rect.maxY + spacing
        }
        var bottom = bounds.maxY
        for index in resolved.indices.reversed() {
            resolved[index].origin.y = max(bounds.minY, min(resolved[index].minY, bottom - resolved[index].height))
            bottom = resolved[index].minY - spacing
        }
        return resolved
    }
}

public struct RealtimeChartTransform: Equatable, Sendable {
    public var scaleX: Double
    public var scaleY: Double
    public var translateX: Double
    public var translateY: Double
    public static let identity = Self(scaleX: 1, scaleY: 1, translateX: 0, translateY: 0)
    public func applying(to point: RealtimeChartPoint) -> RealtimeChartPoint {
        .init(x: point.x * scaleX + translateX, y: point.y * scaleY + translateY,
              startsNewSegment: point.startsNewSegment)
    }
}

public struct RealtimeChartMapping: Equatable, Sendable {
    public var time: RealtimeChartRange
    public var axis: RealtimeChartRange
    public var width: Double
    public var height: Double
    public var padding: Double
    public var clampsValuesToAxis: Bool
    public var innerHeight: Double { max(0, height - 2 * padding) }

    /// Grid lines can occupy the margins above and below the visible price extrema.
    public func tickY(for value: Double) -> Double {
        padding + innerHeight * (1 - (value - axis.lower) / axis.span)
    }

    public init(time: RealtimeChartRange, axis: RealtimeChartRange, width: Double, height: Double,
                padding: Double, clampsValuesToAxis: Bool = false) {
        self.time = time
        self.axis = axis
        self.width = width
        self.height = height
        self.padding = padding
        self.clampsValuesToAxis = clampsValuesToAxis
    }

    public func project(_ sample: RealtimeChartSample) -> RealtimeChartPoint {
        // Asset price axes clamp normalized y to 0…1 before converting it to pixels.
        let normalized = (sample.value - axis.lower) / axis.span
        let yNorm = clampsValuesToAxis ? min(1, max(0, normalized)) : normalized
        return .init(x: width * (sample.timestamp - time.lower) / time.span,
                     y: padding + innerHeight * (1 - yNorm),
                     startsNewSegment: sample.startsNewSegment)
    }

    func baselineY(for configuration: RealtimeChartConfiguration) -> Double? {
        guard let value = configuration.baseline, value.isFinite else { return nil }
        if configuration.spotTargetAtPlotEdge, value < axis.lower || value > axis.upper { return nil }
        let y = project(.init(timestamp: time.lower, value: value)).y
        return (0...height).contains(y) ? y : nil
    }

    public func transform(from reference: Self) -> RealtimeChartTransform {
        let sx = width / max(reference.width, 0.000001) * reference.time.span / time.span
        let sy = innerHeight / max(reference.innerHeight, 0.000001) * reference.axis.span / axis.span
        return .init(scaleX: sx, scaleY: sy,
                     translateX: width * (reference.time.lower - time.lower) / time.span,
                     translateY: padding + innerHeight - sy * (reference.padding + reference.innerHeight)
                        + innerHeight * (axis.lower - reference.axis.lower) / axis.span)
    }
}

public struct RealtimeChartTick: Equatable, Sendable {
    public var value: Double
    public var precision: Int
    public var opacity: Double = 1
}

/// Pure numeric ticks, independent of any candle/price module or formatter.
public enum RealtimeChartAxisCalculator {
    public static func automatic(values: [Double], baseline: Double?, policy: RealtimeChartAutoAxis) -> RealtimeChartRange? {
        let finite = values.filter(\.isFinite)
        guard var low = finite.min(), var high = finite.max() else { return nil }
        if policy.includesBaseline, let baseline, baseline.isFinite {
            low = min(low, baseline); high = max(high, baseline)
        }
        let center = low / 2 + high / 2
        let span = max(high - low, max(policy.minimumSpan, abs(center) * policy.minimumRelativeSpan))
        let padded = span * (1 + 2 * policy.paddingFraction)
        return .init(lower: center - padded / 2, upper: center + padded / 2)
    }

    public static func ticks(in range: RealtimeChartRange, count: Int = 4) -> [RealtimeChartTick] {
        guard range.lower.isFinite, range.upper.isFinite, range.upper >= range.lower else { return [] }
        let rough = range.span / Double(max(1, count - 1))
        let power = pow(10, floor(log10(rough)))
        guard power.isFinite, power > 0 else { return [] }
        let fraction = rough / power
        let nice = [1.0, 2, 2.5, 5, 10].first(where: { $0 >= fraction }) ?? 10
        let step = nice * power
        let precision = min(12, max(0, Int(-floor(log10(step))) + (nice == 2.5 ? 1 : 0)))
        var value = ceil(range.lower / step) * step
        var result: [RealtimeChartTick] = []
        while value <= range.upper + step * 0.000001, result.count < 100 {
            result.append(.init(value: abs(value) < step * 0.000001 ? 0 : value, precision: precision))
            value += step
        }
        return result
    }
}

/// Time/pixel buckets, not equal sample-count buckets. Every output is a real input.
/// Each bucket retains first, min, max, last in time order; explicit/time gaps split buckets.
public enum RealtimeChartReducer {
    public static func normalized(_ samples: [RealtimeChartSample], maximumGap: TimeInterval? = nil) -> [RealtimeChartSample] {
        var ordered = samples
        if zip(samples, samples.dropFirst()).contains(where: { $0.timestamp > $1.timestamp }) {
            ordered = samples.enumerated().sorted {
                $0.element.timestamp == $1.element.timestamp ? $0.offset < $1.offset : $0.element.timestamp < $1.element.timestamp
            }.map(\.element)
        }
        var result: [RealtimeChartSample] = []
        var broken = false
        for var sample in ordered {
            guard sample.timestamp.isFinite, sample.value.isFinite else { broken = true; continue }
            sample.startsNewSegment = sample.startsNewSegment || broken
            broken = false
            if let previous = result.last {
                if sample.timestamp == previous.timestamp {
                    sample.startsNewSegment = sample.startsNewSegment || previous.startsNewSegment
                    result[result.count - 1] = sample
                    continue
                }
                if let gap = maximumGap, gap > 0, sample.timestamp - previous.timestamp > gap {
                    sample.startsNewSegment = true
                }
            }
            result.append(sample)
        }
        return result
    }

    public static func reduce(_ samples: [RealtimeChartSample], in time: RealtimeChartRange,
                              pixelWidth: Double) -> [RealtimeChartSample] {
        guard samples.count > 2, pixelWidth > 0, pixelWidth.isFinite else { return samples }
        var output: [RealtimeChartSample] = []
        var bucket: [RealtimeChartSample] = []
        var key: Double?
        func flush() {
            guard let first = bucket.first, let last = bucket.last else { return }
            let low = bucket.min(by: { $0.value < $1.value })!
            let high = bucket.max(by: { $0.value < $1.value })!
            var seen = Set<TimeInterval>()
            for item in [first, low, high, last].sorted(by: { $0.timestamp < $1.timestamp }) {
                if seen.insert(item.timestamp).inserted { output.append(item) }
            }
            bucket.removeAll(keepingCapacity: true)
        }
        for sample in samples {
            let next = floor((sample.timestamp - time.lower) / time.span * pixelWidth)
            if sample.startsNewSegment || (key != nil && key != next) { flush() }
            key = next; bucket.append(sample)
        }
        flush()
        return output
    }

    /// Includes one genuine neighbor on either side for edge clipping; no interpolated observation.
    public static func visible(_ samples: [RealtimeChartSample], in time: RealtimeChartRange) -> [RealtimeChartSample] {
        guard !samples.isEmpty else { return [] }
        let first = lowerBound(samples, time.lower)
        let end = upperBound(samples, time.upper)
        let lower = max(0, first - 1)
        let upper = min(samples.count, end + 1)
        guard lower < upper else { return [] }
        return Array(samples[lower..<upper])
    }

    static func lowerBound(_ samples: [RealtimeChartSample], _ time: Double) -> Int {
        var lo = 0, hi = samples.count
        while lo < hi { let mid = (lo + hi) / 2; if samples[mid].timestamp < time { lo = mid + 1 } else { hi = mid } }
        return lo
    }
    static func upperBound(_ samples: [RealtimeChartSample], _ time: Double) -> Int {
        var lo = 0, hi = samples.count
        while lo < hi { let mid = (lo + hi) / 2; if samples[mid].timestamp <= time { lo = mid + 1 } else { hi = mid } }
        return lo
    }
}

/// Active elapsed drives transitions; display time never moves backwards under clock corrections.
/// Paused time is not consumed. A resume anchor is supplied by the owner, not guessed here.
public struct RealtimeChartClock: Sendable {
    public private(set) var elapsed: TimeInterval = 0
    public private(set) var displayTime: TimeInterval = 0
    public private(set) var isActive = false
    private var previousMonotonic: TimeInterval?
    private var suppliedTime: TimeInterval?

    public init() {}
    public mutating func reset(time: TimeInterval, monotonicTime: TimeInterval, isActive: Bool) {
        elapsed = 0; displayTime = time.isFinite ? time : 0
        previousMonotonic = monotonicTime.isFinite ? monotonicTime : nil
        suppliedTime = time; self.isActive = isActive
    }
    public mutating func advance(to monotonicTime: TimeInterval) {
        guard monotonicTime.isFinite else { return }
        if let previousMonotonic, monotonicTime >= previousMonotonic, isActive {
            let delta = monotonicTime - previousMonotonic
            elapsed += delta; displayTime += delta
        }
        previousMonotonic = max(previousMonotonic ?? monotonicTime, monotonicTime)
    }
    public mutating func update(time: TimeInterval, monotonicTime: TimeInterval, isActive: Bool) {
        advance(to: monotonicTime)
        if time.isFinite, time != suppliedTime { displayTime = max(displayTime, time); suppliedTime = time }
        self.isActive = isActive
    }
}

public struct RealtimeChartInspectionValue: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var sample: RealtimeChartSample?
}

public struct RealtimeChartInspection: Equatable, Sendable {
    public var timestamp: TimeInterval
    public var values: [RealtimeChartInspectionValue]
}

public enum RealtimeChartBodyUpdate: Equatable, Sendable { case rebuild, fold, bake, unchanged }

public struct RealtimeChartSeriesProjection: Sendable {
    public var id: String
    public var name: String
    public var bodyVersion: UInt64
    public var bodyBaseVersion: UInt64
    public var bodyUpdate: RealtimeChartBodyUpdate
    public var appendFromIndex: Int
    /// Coordinates in bodyReference, not the current mapping. Immutable unless version changes.
    public var body: [RealtimeChartPoint]
    public var bodyReference: RealtimeChartMapping
    public var bodyTransform: RealtimeChartTransform
    public var head: [RealtimeChartPoint]
    public var historicalPoints: [RealtimeChartSample]
    public var penTracePoints: [RealtimeChartSample]?
    public var liveTarget: RealtimeChartSample?
    /// Present only when this series has a valid target and the configuration enables easing.
    public var liveTip: RealtimeChartSample?
    public var visualTail: RealtimeChartSample?
    public var rawLatest: RealtimeChartSample?
    public var rawPointCount: Int

    var hasDrawableStroke: Bool {
        guard rawPointCount >= 2 else { return false }
        func containsSegment(_ points: [RealtimeChartPoint]) -> Bool {
            zip(points, points.dropFirst()).contains { a, b in
                !b.startsNewSegment && (a.x != b.x || a.y != b.y)
            }
        }
        return containsSegment(body) || containsSegment(head)
    }

    public var renderedPathPoints: [RealtimeChartPoint] {
        body.map(bodyTransform.applying) + head
    }
}

public enum RealtimeChartDriverMode: Equatable, Sendable { case stopped, transition, active, resting }

public struct RealtimeChartFrame: Sendable {
    public var mapping: RealtimeChartMapping
    public var series: [RealtimeChartSeriesProjection]
    public var ticks: [RealtimeChartTick]
    public var inspection: RealtimeChartInspection?
    public var driverMode: RealtimeChartDriverMode
    public var isStale: Bool
    public var cursor: TimeInterval { mapping.time.upper }
}

private struct ChartScalarTransition {
    var from: Double
    var target: Double
    var velocity: Double = 0
    var start: Double
    var duration: Double
    func sample(at time: Double) -> (value: Double, velocity: Double) {
        guard duration > 0, time < start + duration else { return (target, 0) }
        let u = min(1, max(0, (time - start) / duration)), u2 = u * u, u3 = u2 * u
        let value = (2 * u3 - 3 * u2 + 1) * from + (u3 - 2 * u2 + u) * duration * velocity
            + (-2 * u3 + 3 * u2) * target
        let speed = ((6 * u2 - 6 * u) * from + (3 * u2 - 4 * u + 1) * duration * velocity
            + (-6 * u2 + 6 * u) * target) / duration
        return (value, speed)
    }
    mutating func retarget(_ value: Double, at time: Double, duration: Double, preservingVelocity: Bool = false) {
        let current = sample(at: time)
        from = current.value; target = value; velocity = preservingVelocity ? current.velocity : 0
        start = time; self.duration = duration
    }
    func isRunning(at time: Double) -> Bool { duration > 0 && time < start + duration && (from != target || velocity != 0) }
    mutating func settle() { from = target; velocity = 0; duration = 0 }
}

private struct ChartTail {
    var timestamp: ChartScalarTransition
    var value: ChartScalarTransition
    var target: RealtimeChartSample
    private var spotValue: Double
    private var spotFrameTime: TimeInterval
    init(_ sample: RealtimeChartSample, at time: Double) {
        target = sample
        spotValue = sample.value
        spotFrameTime = time
        timestamp = .init(from: sample.timestamp, target: sample.timestamp, start: time, duration: 0)
        value = .init(from: sample.value, target: sample.value, start: time, duration: 0)
    }
    func sample(at time: Double) -> RealtimeChartSample {
        .init(timestamp: timestamp.sample(at: time).value, value: value.sample(at: time).value,
              startsNewSegment: target.startsNewSegment)
    }
    mutating func retarget(_ sample: RealtimeChartSample, at time: Double, duration: Double) {
        timestamp.retarget(sample.timestamp, at: time, duration: duration)
        value.retarget(sample.value, at: time, duration: duration, preservingVelocity: true)
        target = sample
    }
    mutating func spotSample(at time: TimeInterval, axisSpan: Double, immediate: Bool) -> RealtimeChartSample {
        let dt = max(0, time - spotFrameTime)
        let delta = target.value - spotValue
        if immediate || abs(delta) <= 0.0005 * axisSpan {
            spotValue = target.value
        } else {
            let fraction = dt <= 0 ? 0
                : (dt > 0.5654017914929218 ? 1 : 1 - exp(-dt / 0.12))
            spotValue += delta * fraction
        }
        spotFrameTime = time
        var sample = target
        sample.value = spotValue
        return sample
    }
    var isSpotMoving: Bool { spotValue != target.value }
    mutating func settle() { timestamp.settle(); value.settle(); spotValue = target.value }
    func isRunning(at time: Double) -> Bool { timestamp.isRunning(at: time) || value.isRunning(at: time) }
}

/// The live destination continues advancing throughout the 0.35-second return.
/// The held range and start time remain fixed even when new quotes arrive.
private struct ChartLiveClockResume {
    let held: RealtimeChartRange
    let start: Double
    let duration: Double

    func range(toward target: RealtimeChartRange, at time: Double) -> RealtimeChartRange {
        let progress = min(1, max(0, (time - start) / duration))
        let eased = progress < 0.5 ? 4 * pow(progress, 3) : 1 - pow(2 - 2 * progress, 3) / 2
        return .init(lower: held.lower + (target.lower - held.lower) * eased,
                     upper: held.upper + (target.upper - held.upper) * eased)
    }
}

private struct ChartSeriesState {
    var input: RealtimeChartSeries
    /// Real source observations. Inspection, freshness and live target use these.
    var raw: [RealtimeChartSample]
    /// Samples consumed by the path builder, optionally projected once from `raw`.
    var pathRaw: [RealtimeChartSample]
    var tail: ChartTail?
    var body: [RealtimeChartPoint] = []
    var bodyRaw: [RealtimeChartSample] = []
    var coveredCount = 0
    var coveredStart = 0
    var foldedThrough: Double = -.infinity
    var reference: RealtimeChartMapping?
    var bodyVersion: UInt64 = 0
    var bodyBaseVersion: UInt64 = 0
    var bodyUpdate: RealtimeChartBodyUpdate = .rebuild
    var appendFromIndex = 0
    var needsRebuild = true
}

/// Stateful production projection. Neither the model nor its renderer owns a network source.
/// Supply ordered source arrays and a version. Quotes validate the covered prefix; frames
/// touch only the bounded head and cached body, never reduce/rebuild all historical samples.
public final class RealtimeLineChartModel {
    public private(set) var configuration: RealtimeChartConfiguration
    public private(set) var contextID: String = ""
    public private(set) var clock = RealtimeChartClock()
    public private(set) var inspection: RealtimeChartInspection?
    private var states: [ChartSeriesState] = []
    private var width: Double = 1
    private var height: Double = 1
    private var active = false
    private var reduced = false
    private var initialized = false
    private var lowerTime: ChartScalarTransition?
    private var upperTime: ChartScalarTransition?
    private var lowerAxis: ChartScalarTransition?
    private var upperAxis: ChartScalarTransition?
    private var spotAxis = SpotPriceChartAxis()
    private var spotFitIndices: Range<Int>?
    private var playbackCursor: TimeInterval?
    private var playbackFrameTime: TimeInterval?
    private var lastAxisCalculation: Double = -.infinity
    private var axisDirty = true
    private var frozen: RealtimeChartFrame?
    private var frozenSeries: [RealtimeChartSeries] = []
    private var pendingSeries: [RealtimeChartSeries]?
    private var pendingTime: TimeInterval = 0
    private var releasing = false
    private var liveClockResume: ChartLiveClockResume?

    public init(configuration: RealtimeChartConfiguration) { self.configuration = configuration }

    public func layout(width: Double, height: Double) {
        let w = max(1, width.isFinite ? width : 1), h = max(1, height.isFinite ? height : 1)
        guard w != self.width || h != self.height else { return }
        self.width = w; self.height = h
        for index in states.indices { states[index].needsRebuild = true; states[index].reference = nil }
        if frozen != nil { cancelInspection() }
        axisDirty = true
    }

    public func update(series: [RealtimeChartSeries], configuration: RealtimeChartConfiguration,
                       contextID: String, time: TimeInterval, monotonicTime: TimeInterval,
                       isActive: Bool = true, reduceMotion: Bool = false) {
        let changedContext = !initialized || self.contextID != contextID
        if changedContext {
            self.configuration = configuration; self.contextID = contextID
            states.removeAll(); frozen = nil; frozenSeries.removeAll(); pendingSeries = nil; inspection = nil
            lowerTime = nil; upperTime = nil; lowerAxis = nil; upperAxis = nil; releasing = false
            spotAxis = SpotPriceChartAxis()
            spotFitIndices = nil
            playbackCursor = nil
            playbackFrameTime = nil
            liveClockResume = nil
            clock.reset(time: time, monotonicTime: monotonicTime, isActive: isActive && configuration.isLive)
            initialized = true; axisDirty = true; lastAxisCalculation = -.infinity
        } else {
            clock.update(time: time, monotonicTime: monotonicTime, isActive: isActive && configuration.isLive)
            if !self.configuration.window.preservesInspection(with: configuration.window) || self.configuration.axis != configuration.axis
                || self.configuration.presentation != configuration.presentation || !configuration.allowsInspection || !isActive {
                cancelInspection()
            }
            if self.configuration != configuration {
                if self.configuration.easesLiveTip != configuration.easesLiveTip {
                    for index in states.indices {
                        if let latest = states[index].raw.last {
                            states[index].tail = ChartTail(latest, at: clock.elapsed)
                        }
                    }
                }
                if self.configuration.axis != configuration.axis || self.configuration.spotTargetAtPlotEdge != configuration.spotTargetAtPlotEdge
                    || self.configuration.spotPriceAxis.tracking != configuration.spotPriceAxis.tracking {
                    spotAxis = SpotPriceChartAxis()
                    lowerAxis = nil
                    upperAxis = nil
                }
                if self.configuration.maximumGap != configuration.maximumGap
                    || self.configuration.window != configuration.window
                    || self.configuration.bucketSeconds != configuration.bucketSeconds
                    || self.configuration.lineStyle != configuration.lineStyle
                    || self.configuration.spotPriceAxis.tracking != configuration.spotPriceAxis.tracking
                    || self.configuration.presentation != configuration.presentation
                    || self.configuration.verticalPadding != configuration.verticalPadding {
                    for index in states.indices { states[index].needsRebuild = true }
                }
                axisDirty = true
            }
            self.configuration = configuration
        }
        active = isActive; reduced = reduceMotion
        if frozen != nil {
            pendingSeries = series; pendingTime = time
            if reduced { settleTransitions() }
            return
        }
        apply(series: series, immediate: changedContext || reduced || !configuration.isLive || !active)
        if reduced || !configuration.isLive { settleTransitions() }
    }

    private func apply(series: [RealtimeChartSeries], immediate: Bool) {
        var used = Set<String>()
        var next: [ChartSeriesState] = []
        for input in series where used.insert(input.id).inserted {
            if var state = states.first(where: { $0.input.id == input.id }) {
                let sourceChanged = state.input.pointsVersion != input.pointsVersion
                    || state.input.samples != input.samples
                    || state.input.penTraceSamples != input.penTraceSamples
                if sourceChanged || state.needsRebuild {
                    let raw = RealtimeChartReducer.normalized(input.samples, maximumGap: configuration.maximumGap)
                    let pathRaw = pathSamples(input, raw: raw)
                    // Validate the actual covered observations as well as first/last/count.
                    // A historical middle correction must not masquerade as an append.
                    let coveredEnd = state.coveredStart + state.coveredCount
                    let coveredValid = coveredEnd <= pathRaw.count && coveredEnd <= state.pathRaw.count
                        && Array(pathRaw[state.coveredStart..<coveredEnd]) == Array(state.pathRaw[state.coveredStart..<coveredEnd])
                    if !coveredValid { state.needsRebuild = true }
                    if let latest = raw.last {
                        if let tail = state.tail, tail.target != latest {
                            let previous = state.raw.last
                            let gap = latest.startsNewSegment || (configuration.maximumGap.map {
                                latest.timestamp - (previous?.timestamp ?? latest.timestamp) > $0
                            } ?? false)
                            if immediate || gap || (previous.map { latest.timestamp < $0.timestamp } ?? false)
                                || (configuration.axis == .spotPriceUSD
                                    && (!configuration.easesLiveTip || input.penTraceSamples != nil)) {
                                state.tail = ChartTail(latest, at: clock.elapsed)
                            } else {
                                state.tail?.retarget(latest, at: clock.elapsed, duration: configuration.tailTransitionDuration)
                            }
                        } else if state.tail == nil { state.tail = ChartTail(latest, at: clock.elapsed) }
                        if immediate { state.tail?.settle() }
                    } else { state.tail = nil }
                    state.raw = raw; state.pathRaw = pathRaw; axisDirty = true
                }
                state.input = input; next.append(state)
            } else {
                let raw = RealtimeChartReducer.normalized(input.samples, maximumGap: configuration.maximumGap)
                let pathRaw = pathSamples(input, raw: raw)
                next.append(.init(input: input, raw: raw, pathRaw: pathRaw,
                                  tail: raw.last.map { ChartTail($0, at: clock.elapsed) }))
                axisDirty = true
            }
        }
        if next.count != states.count { axisDirty = true }
        states = next
    }

    /// The spot spline draws, fits and plays back held-quote-bridged geometry; `raw`
    /// keeps every source observation for inspection, freshness and the live target.
    private func pathSamples(_ input: RealtimeChartSeries, raw: [RealtimeChartSample]) -> [RealtimeChartSample] {
        guard let projected = input.penTraceSamples else {
            return usesSpotSpline ? SpotPriceSpline.bridgingHeldQuotes(raw) : raw
        }
        return RealtimeChartReducer.normalized(projected, maximumGap: configuration.maximumGap)
    }

    private func geometry(_ state: ChartSeriesState) -> [RealtimeChartSample] {
        usesSpotSpline ? state.pathRaw : state.raw
    }

    public func frame(at monotonicTime: TimeInterval) -> RealtimeChartFrame {
        clock.advance(to: monotonicTime)
        if configuration.liveEnd.map({ clock.displayTime >= $0 }) ?? false { settleTransitions() }
        if var frozen {
            frozen.inspection = inspection; frozen.driverMode = .stopped
            return frozen
        }
        let latest = states.compactMap { $0.raw.last?.timestamp }.max()
        let isStale = latest.map { timestamp in configuration.staleAfter.map { clock.displayTime - timestamp > $0 } ?? false } ?? true
        advanceSpotPlayback()
        let time = targetTime(latest: latest)
        prepareTime(time)
        let elapsed = clock.elapsed
        let visibleTime = RealtimeChartRange(lower: lowerTime?.sample(at: elapsed).value ?? time.lower,
                                             upper: upperTime?.sample(at: elapsed).value ?? time.upper)
        let usesSpotAxis = configuration.axis == .spotPriceUSD
        if usesSpotAxis {
            prepareSpotAxis(in: visibleTime)
            axisDirty = false
        } else if axisDirty || elapsed - lastAxisCalculation >= 1 {
            prepareAxis(in: visibleTime); lastAxisCalculation = elapsed; axisDirty = false
        }
        let immediate = motionDuration(1) == 0
        let axis: RealtimeChartRange
        if usesSpotAxis {
            axis = spotAxis.frame(at: elapsed, immediate: immediate,
                                  followsVisibleRange: playbackCursor != nil && configuration.spotPriceAxis.liveAxis == nil)
                ?? .init(lower: 0, upper: 1)
        } else {
            axis = .init(lower: lowerAxis?.sample(at: elapsed).value ?? 0,
                         upper: upperAxis?.sample(at: elapsed).value ?? 1)
        }
        let fittedPadding = configuration.maximumPriceHeightToWidth.map { (height - width * $0) / 2 } ?? 0
        // The fitted window contains the visible curve. Its offscreen neighbors
        // keep their true slopes until the plot layer clips the path at the edge.
        let mapping = RealtimeChartMapping(time: visibleTime, axis: axis, width: width, height: height,
                                          padding: min(max(configuration.verticalPadding, fittedPadding), height / 2),
                                          clampsValuesToAxis: usesSpotAxis && !usesSpotSpline && !configuration.spotPriceAxis.tracksVisibleExtrema)
        var projections: [RealtimeChartSeriesProjection] = []
        for index in states.indices {
            updateBody(at: index, mapping: mapping)
            let state = states[index]
            let hasLiveTarget = state.raw.last != nil && state.tail != nil
            let easesTip = usesSpotAxis && !usesSpotSpline && configuration.easesLiveTip && hasLiveTarget
                && state.input.penTraceSamples == nil
            let visual: RealtimeChartSample?
            if usesSpotSpline || playbackCursor != nil {
                visual = visibleSpotSample(geometry(state), at: mapping.time.upper)
            } else if state.input.penTraceSamples != nil {
                visual = state.pathRaw.last
            } else if easesTip {
                visual = states[index].tail?.spotSample(at: elapsed, axisSpan: axis.span, immediate: immediate)
            } else if usesSpotAxis {
                visual = state.raw.last
            } else {
                visual = state.tail?.sample(at: elapsed)
            }
            let head = usesSpotSpline ? visual.map { [mapping.project($0)] } ?? []
                : headSamples(state, visual: visual, mapping: mapping).map(mapping.project)
            projections.append(.init(id: state.input.id, name: state.input.name,
                bodyVersion: state.bodyVersion, bodyBaseVersion: state.bodyBaseVersion,
                bodyUpdate: state.bodyUpdate, appendFromIndex: state.appendFromIndex,
                body: state.body, bodyReference: state.reference ?? mapping,
                bodyTransform: mapping.transform(from: state.reference ?? mapping), head: head,
                historicalPoints: state.raw, penTracePoints: state.input.penTraceSamples,
                liveTarget: state.raw.last, liveTip: easesTip ? visual : nil,
                visualTail: visual, rawLatest: state.raw.last, rawPointCount: state.raw.count))
        }
        let transitioning = transitionsRunning || (usesSpotAxis && spotAxis.isMoving) || states.contains {
            playbackCursor == nil && usesSpotAxis && !usesSpotSpline && configuration.easesLiveTip && $0.input.penTraceSamples == nil
                ? $0.tail?.isSpotMoving == true
                : (!usesSpotAxis && $0.tail?.isRunning(at: elapsed) == true)
        }
        if !transitioning { releasing = false }
        let mode: RealtimeChartDriverMode
        let ended = configuration.liveEnd.map { $0.isFinite && clock.displayTime >= $0 } ?? false
        if !active || reduced || !configuration.isLive || ended || (isStale && !transitioning) || states.allSatisfy({ $0.raw.isEmpty }) {
            mode = .stopped
        } else if transitioning { mode = .transition }
        else if latest.map({ clock.displayTime - $0 < 1 }) ?? false { mode = .active }
        else { mode = .resting }
        let tickCount = usesSpotAxis ? SpotPriceChartAxis.tickCount : (configuration.presentation == .perpetualLive ? 6 : 4)
        let ticks: [RealtimeChartTick]
        if usesSpotAxis, case let .visibleExtrema(spacing) = configuration.spotPriceAxis.tracking {
            ticks = latest == nil ? [] : SpotPriceChartAxis.windowTicks(mapping, minimumSpacingToWidth: spacing)
        } else if usesSpotAxis, configuration.spotTargetAtPlotEdge {
            ticks = SpotPriceChartAxis.displayTicks(mapping)
        } else {
            ticks = RealtimeChartAxisCalculator.ticks(in: axis, count: tickCount)
        }
        return .init(mapping: mapping, series: projections, ticks: ticks,
                     inspection: inspection, driverMode: mode, isStale: isStale)
    }

    private var transitionsRunning: Bool {
        liveClockResume != nil || [lowerTime, upperTime, lowerAxis, upperAxis].contains { $0?.isRunning(at: clock.elapsed) ?? false }
    }

    private var usesSpotSpline: Bool { configuration.lineStyle == .spotPriceSpline }

    private func targetTime(latest: Double?) -> RealtimeChartRange {
        switch configuration.window {
        case .fixed(let start, let end):
            return .init(lower: start.isFinite ? start : 0, upper: end.isFinite && end > start ? end : start + 1)
        case .rolling(let duration):
            let end = cursorEnd(latest: latest)
            return .init(lower: end - max(0.000001, duration.isFinite ? duration : 1), upper: end)
        case .since(let start):
            let end = cursorEnd(latest: latest)
            return .init(lower: start.isFinite ? min(start, end - 1) : end - 1, upper: end)
        }
    }

    private func cursorEnd(latest: TimeInterval?) -> TimeInterval {
        if let playbackCursor { return playbackCursor }
        if usesSpotSpline, let latest { return min(latest, configuration.liveEnd ?? latest) }
        var end = configuration.isLive ? clock.displayTime : (latest ?? clock.displayTime)
        if configuration.isLive, let latest, let stale = configuration.staleAfter, stale > 0 { end = min(end, latest + stale) }
        if let boundary = configuration.liveEnd, boundary.isFinite { end = min(end, boundary) }
        return end
    }

    private func advanceSpotPlayback() {
        guard let delay = configuration.spotPlaybackDelay, delay > 0, active, !reduced,
              configuration.isLive, case .rolling = configuration.window,
              let raw = states.first?.raw, let first = raw.first, let last = raw.last else {
            playbackCursor = nil
            playbackFrameTime = nil
            return
        }
        let latest = min(last.timestamp, configuration.liveEnd ?? last.timestamp)
        let elapsed = clock.elapsed
        defer { playbackFrameTime = elapsed }
        if let end = configuration.liveEnd, clock.displayTime >= end {
            playbackCursor = latest
            return
        }
        let limit = usesSpotSpline ? min(latest, SpotPriceSpline.playbackLimit(raw) ?? latest) : latest
        guard let cursor = playbackCursor, let previousFrame = playbackFrameTime,
              cursor >= first.timestamp, cursor <= latest,
              latest - cursor <= (configuration.staleAfter ?? .infinity) else {
            let start = min(limit, max(first.timestamp, latest - delay))
            let right = RealtimeChartReducer.upperBound(raw, start)
            playbackCursor = right < raw.count && raw[right].startsNewSegment && raw[right].timestamp <= latest
                ? raw[right].timestamp : start
            return
        }
        // Play at source speed. A late batch can catch up gradually without skipping its ticks.
        let speed = min(2, max(1, (latest - cursor) / (2 * delay)))
        playbackCursor = max(cursor, min(limit, cursor + max(0, elapsed - previousFrame) * speed))
    }

    private func visibleSpotSample(_ raw: [RealtimeChartSample], at time: TimeInterval) -> RealtimeChartSample? {
        let end = RealtimeChartReducer.upperBound(raw, time)
        guard end > 0 else { return nil }
        let left = raw[end - 1]
        guard end < raw.count, left.timestamp < time, !raw[end].startsNewSegment else { return left }
        if usesSpotSpline || configuration.spotPriceAxis.tracksVisibleExtrema {
            return SpotPriceSpline.sample(in: raw, endingAt: end, time: time)
        }
        let right = raw[end]
        let fraction = (time - left.timestamp) / (right.timestamp - left.timestamp)
        return .init(timestamp: time, value: left.value + (right.value - left.value) * fraction)
    }

    private func prepareTime(_ range: RealtimeChartRange) {
        let now = clock.elapsed
        if let resume = liveClockResume {
            let displayed = resume.range(toward: range, at: now)
            lowerTime = .init(from: displayed.lower, target: displayed.lower, start: now, duration: 0)
            upperTime = .init(from: displayed.upper, target: displayed.upper, start: now, duration: 0)
            if now >= resume.start + resume.duration { liveClockResume = nil }
            return
        }
        guard lowerTime != nil, upperTime != nil else {
            lowerTime = .init(from: range.lower, target: range.lower, start: now, duration: 0)
            upperTime = .init(from: range.upper, target: range.upper, start: now, duration: 0)
            return
        }
        let currentDuration = (upperTime?.target ?? range.upper) - (lowerTime?.target ?? range.lower)
        let durationChanged = abs(currentDuration - (range.upper - range.lower)) > 0.000001
        let jump = abs(range.upper - (upperTime?.target ?? range.upper)) > max(1, range.span * 0.05)
        if case .since = configuration.window {
            lowerTime = .init(from: range.lower, target: range.lower, start: now, duration: 0)
            upperTime = .init(from: range.upper, target: range.upper, start: now, duration: 0)
        } else if durationChanged || jump {
            if lowerTime?.target != range.lower { lowerTime?.retarget(range.lower, at: now, duration: motionDuration(configuration.viewportTransitionDuration)) }
            if upperTime?.target != range.upper { upperTime?.retarget(range.upper, at: now, duration: motionDuration(configuration.viewportTransitionDuration)) }
        } else if [lowerTime, upperTime].contains(where: { $0?.isRunning(at: now) ?? false }) {
            // Follow the genuine moving live target without restarting the release/zoom tween.
            lowerTime?.target = range.lower; upperTime?.target = range.upper
        } else {
            // Normal live scrolling is a mapping translation, not a retargeted tween every frame.
            lowerTime = .init(from: range.lower, target: range.lower, start: now, duration: 0)
            upperTime = .init(from: range.upper, target: range.upper, start: now, duration: 0)
        }
    }

    private func prepareAxis(in time: RealtimeChartRange) {
        let target: RealtimeChartRange
        switch configuration.axis {
        case .spotPriceUSD:
            return
        case .fixed(let low, let high):
            target = .init(lower: low.isFinite ? low : 0, upper: high.isFinite && high > low ? high : low + 0.000001)
        case .automatic(let policy):
            let values = states.flatMap { RealtimeChartReducer.visible($0.raw, in: time).map(\.value) }
            guard let computed = RealtimeChartAxisCalculator.automatic(values: values, baseline: configuration.baseline, policy: policy) else { return }
            target = computed
        }
        let now = clock.elapsed
        if lowerAxis == nil || upperAxis == nil {
            lowerAxis = .init(from: target.lower, target: target.lower, start: now, duration: 0)
            upperAxis = .init(from: target.upper, target: target.upper, start: now, duration: 0)
        } else {
            if lowerAxis?.target != target.lower { lowerAxis?.retarget(target.lower, at: now, duration: motionDuration(configuration.axisTransitionDuration)) }
            if upperAxis?.target != target.upper { upperAxis?.retarget(target.upper, at: now, duration: motionDuration(configuration.axisTransitionDuration)) }
        }
    }

    private func prepareSpotAxis(in time: RealtimeChartRange) {
        // Bounds follow the cursor, including when a prior extreme leaves without a new quote.
        guard let raw = states.first.map({ geometry($0) }), !raw.isEmpty else {
            spotFitIndices = nil
            spotAxis = SpotPriceChartAxis()
            return
        }
        let end = RealtimeChartReducer.upperBound(raw, time.upper)
        guard end > 0 else { return }
        let start = configuration.spotTargetAtPlotEdge
            ? RealtimeChartReducer.lowerBound(raw, time.lower)
            : RealtimeChartReducer.upperBound(raw, time.lower)
        let indices = start..<end
        let includeCurveEdges = playbackCursor != nil || configuration.spotPriceAxis.tracksVisibleExtrema
        guard axisDirty || indices != spotFitIndices || includeCurveEdges else { return }
        spotFitIndices = indices
        let latest = includeCurveEdges ? visibleSpotSample(raw, at: time.upper)?.value ?? raw[end - 1].value
            : raw[end - 1].value
        var low = latest
        var high = latest
        for point in raw[indices] {
            low = min(low, point.value)
            high = max(high, point.value)
        }
        if includeCurveEdges, start > 0, start < raw.count, !raw[start].startsNewSegment,
           let edge = visibleSpotSample(raw, at: time.lower) {
            low = min(low, edge.value)
            high = max(high, edge.value)
        }
        if !configuration.spotTargetAtPlotEdge, let baseline = configuration.baseline, baseline.isFinite {
            low = min(low, baseline)
            high = max(high, baseline)
        }
        spotAxis.fit(low: low, high: high, latest: latest, configuration: configuration.spotPriceAxis)
    }

    private func motionDuration(_ duration: Double) -> Double {
        let ended = configuration.liveEnd.map { clock.displayTime >= $0 } ?? false
        return reduced || !configuration.isLive || !active || ended ? 0 : duration
    }

    private func updateBody(at index: Int, mapping: RealtimeChartMapping) {
        var state = states[index]
        state.bodyUpdate = .unchanged
        let bucket = max(0.000001, configuration.bucketSeconds ?? mapping.time.span / max(1, mapping.width))
        let clockTime = playbackCursor == nil ? min(clock.displayTime, configuration.liveEnd ?? .infinity) : mapping.time.upper
        let lastBucket = state.pathRaw.last.map { floor($0.timestamp / bucket) * bucket } ?? clockTime
        let frontier = configuration.isLive ? min(clockTime - max(1, configuration.headDuration), lastBucket) : .infinity
        // The plot clips the complete spot spline at the playback cursor. Revealing
        // a quote interval never refits its controls to a moving partial endpoint.
        let end = usesSpotSpline ? state.pathRaw.count : min(configuration.isLive ? max(0, state.pathRaw.count - 1) : state.pathRaw.count,
                      RealtimeChartReducer.upperBound(state.pathRaw, frontier))
        let desiredTime = targetTime(latest: states.compactMap { $0.raw.last?.timestamp }.max())
        let visibleStart = min(mapping.time.lower, desiredTime.lower)
        let wantedStart = max(0, RealtimeChartReducer.lowerBound(state.pathRaw, visibleStart) - (usesSpotSpline ? 2 : 1))
        // A zoom-out prepares newly revealed history before it enters the viewport.
        // Prune only after viewport transitions and a whole margin, not per tween frame.
        let timeTransitioning = liveClockResume != nil || [lowerTime, upperTime].contains { $0?.isRunning(at: clock.elapsed) ?? false }
        let needsPrune = !timeTransitioning && (state.bodyRaw.first.map {
            $0.timestamp < visibleStart - mapping.time.span * 0.25
        } ?? false)
        if state.needsRebuild || state.reference == nil || needsPrune || end < state.coveredStart + state.coveredCount {
            state.bodyBaseVersion = state.bodyVersion; state.bodyVersion &+= 1
            state.coveredStart = min(wantedStart, end); state.coveredCount = end - state.coveredStart
            let raw = Array(state.pathRaw[state.coveredStart..<end])
            state.bodyRaw = usesSpotSpline ? raw : RealtimeChartReducer.reduce(raw, in: mapping.time, pixelWidth: mapping.width)
            state.body = state.bodyRaw.map(mapping.project); state.reference = mapping
            state.bodyUpdate = .rebuild; state.appendFromIndex = 0; state.needsRebuild = false
            state.foldedThrough = frontier
        } else if end > state.coveredStart + state.coveredCount
            && (usesSpotSpline || !configuration.isLive || frontier - state.foldedThrough >= 1) {
            let from = state.coveredStart + state.coveredCount
            let raw = Array(state.pathRaw[from..<end])
            let folded = usesSpotSpline ? raw : RealtimeChartReducer.reduce(raw, in: mapping.time, pixelWidth: mapping.width)
            state.bodyBaseVersion = state.bodyVersion; state.bodyVersion &+= 1
            state.appendFromIndex = state.body.count; state.bodyUpdate = .fold
            state.bodyRaw.append(contentsOf: folded)
            state.body.append(contentsOf: folded.map((state.reference ?? mapping).project))
            state.coveredCount = end - state.coveredStart; state.foldedThrough = frontier
        }
        if let reference = state.reference, !state.body.isEmpty, reference.axis != mapping.axis {
            // Clamping is nonlinear. Scaling an already clipped vertex can keep a
            // real peak flat even after the new price axis brings it back on screen.
            let needsReprojection = configuration.spotTargetAtPlotEdge && mapping.clampsValuesToAxis && state.bodyRaw.contains { sample in
                (reference.axis.lower != mapping.axis.lower && sample.value < max(reference.axis.lower, mapping.axis.lower))
                    || (reference.axis.upper != mapping.axis.upper && sample.value > min(reference.axis.upper, mapping.axis.upper))
            }
            if needsReprojection || abs(reference.axis.span / mapping.axis.span - 1) > 0.01 {
                state.bodyBaseVersion = state.bodyVersion; state.bodyVersion &+= 1
                if needsReprojection {
                    state.body = state.bodyRaw.map(mapping.project)
                    state.bodyUpdate = .rebuild
                } else {
                    state.body = state.body.map(mapping.transform(from: reference).applying)
                    state.bodyUpdate = .bake
                }
                state.reference = mapping; state.appendFromIndex = 0
            }
        }
        states[index] = state
    }

    private func headSamples(_ state: ChartSeriesState, visual: RealtimeChartSample?, mapping: RealtimeChartMapping) -> [RealtimeChartSample] {
        guard configuration.isLive, let visual else { return [] }
        let end = state.coveredStart + state.coveredCount
        let headEnd = playbackCursor != nil ? RealtimeChartReducer.lowerBound(state.pathRaw, visual.timestamp)
            : max(0, state.pathRaw.count - 1)
        var samples = end < headEnd ? Array(state.pathRaw[end..<headEnd]) : []
        if let anchor = state.bodyRaw.last, samples.first?.startsNewSegment != true { samples.insert(anchor, at: 0) }
        // Do not draw the tail backwards past its already committed neighbor during retarget.
        var tail = visual
        if configuration.continuousLiveUpdates, configuration.window.followsCursor,
           configuration.axis == .spotPriceUSD, configuration.easesLiveTip,
           state.input.penTraceSamples == nil, playbackCursor == nil {
            // Only the displayed head follows the viewport clock. Raw observations and
            // inspection values keep their server timestamps; the clock already stops
            // at the caller's stale/round boundary.
            tail.timestamp = max(tail.timestamp, mapping.time.upper)
        }
        if let previous = samples.last { tail.timestamp = max(tail.timestamp, previous.timestamp) }
        samples.append(tail)
        return RealtimeChartReducer.reduce(samples, in: mapping.time, pixelWidth: mapping.width)
    }

    public func beginInspection(fraction: Double, at monotonicTime: TimeInterval) -> RealtimeChartInspection? {
        guard configuration.allowsInspection else { return nil }
        if frozen == nil {
            frozen = frame(at: monotonicTime)
            liveClockResume = nil
            frozenSeries = states.map { .init(id: $0.input.id, name: $0.input.name, samples: $0.raw, pointsVersion: $0.input.pointsVersion) }
        }
        return inspect(fraction: fraction)
    }

    @discardableResult public func inspect(fraction: Double) -> RealtimeChartInspection? {
        guard let frozen else { return nil }
        let timestamp = frozen.mapping.time.lower + min(1, max(0, fraction)) * frozen.mapping.time.span
        let values = frozenSeries.map { series -> RealtimeChartInspectionValue in
            let samples = series.samples
            let right = RealtimeChartReducer.lowerBound(samples, timestamp)
            let sample: RealtimeChartSample?
            if samples.isEmpty { sample = nil }
            else if configuration.presentation == .marketDetail {
                let preceding = RealtimeChartReducer.upperBound(samples, timestamp) - 1
                if preceding < 0 {
                    sample = nil
                } else if right < samples.count, samples[right].startsNewSegment,
                          timestamp > samples[preceding].timestamp, timestamp < samples[right].timestamp {
                    sample = nil
                } else {
                    sample = samples[preceding]
                }
            }
            else if right == 0 { sample = samples[0] }
            else if right == samples.count { sample = samples.last }
            else if samples[right].startsNewSegment && timestamp > samples[right - 1].timestamp && timestamp < samples[right].timestamp {
                sample = nil // A source gap is unavailable, not a fabricated interpolated quote.
            } else {
                sample = timestamp - samples[right - 1].timestamp <= samples[right].timestamp - timestamp ? samples[right - 1] : samples[right]
            }
            return .init(id: series.id, name: series.name, sample: sample)
        }
        inspection = .init(timestamp: timestamp, values: values)
        return inspection
    }

    public func endInspection(at monotonicTime: TimeInterval) {
        guard let frozen else { inspection = nil; return }
        clock.advance(to: monotonicTime)
        self.frozen = nil; frozenSeries.removeAll(); inspection = nil
        let now = clock.elapsed
        spotAxis.resume(at: now)
        lowerTime = .init(from: frozen.mapping.time.lower, target: frozen.mapping.time.lower, start: now, duration: 0)
        upperTime = .init(from: frozen.mapping.time.upper, target: frozen.mapping.time.upper, start: now, duration: 0)
        lowerAxis = .init(from: frozen.mapping.axis.lower, target: frozen.mapping.axis.lower, start: now, duration: 0)
        upperAxis = .init(from: frozen.mapping.axis.upper, target: frozen.mapping.axis.upper, start: now, duration: 0)
        // The live clock kept receiving time while inspecting, but the displayed tail did not.
        // Resume from that exact frozen visual, not from a tween that completed offscreen.
        for index in states.indices {
            if let visual = frozen.series.first(where: { $0.id == states[index].input.id })?.visualTail {
                states[index].tail = ChartTail(visual, at: now)
                if let latest = states[index].raw.last {
                    if configuration.axis == .spotPriceUSD
                        && (!configuration.easesLiveTip || states[index].input.penTraceSamples != nil) {
                        states[index].tail = ChartTail(latest, at: now)
                    } else {
                        states[index].tail?.retarget(latest, at: now, duration: motionDuration(configuration.tailTransitionDuration))
                    }
                }
            }
        }
        if let pendingSeries { apply(series: pendingSeries, immediate: reduced || !active || !configuration.isLive) }
        pendingSeries = nil; axisDirty = true; releasing = true
        let target = targetTime(latest: states.compactMap { $0.raw.last?.timestamp }.max())
        if configuration.window.followsCursor,
           let duration = configuration.liveClockResumeDuration, motionDuration(duration) > 0 {
            liveClockResume = .init(held: frozen.mapping.time, start: now, duration: duration)
        } else {
            lowerTime?.retarget(target.lower, at: now, duration: motionDuration(configuration.releaseTransitionDuration))
            upperTime?.retarget(target.upper, at: now, duration: motionDuration(configuration.releaseTransitionDuration))
        }
    }

    public func cancelInspection() {
        liveClockResume = nil
        frozen = nil; frozenSeries.removeAll(); inspection = nil
        if let pendingSeries { apply(series: pendingSeries, immediate: true) }
        pendingSeries = nil; axisDirty = true
    }

    public func pause(at monotonicTime: TimeInterval) {
        playbackCursor = nil
        playbackFrameTime = nil
        cancelInspection(); clock.update(time: clock.displayTime, monotonicTime: monotonicTime, isActive: false); active = false
    }

    public func settleTransitions() {
        liveClockResume = nil
        lowerTime?.settle(); upperTime?.settle(); lowerAxis?.settle(); upperAxis?.settle()
        for index in states.indices { states[index].tail?.settle() }
        releasing = false
    }
}
