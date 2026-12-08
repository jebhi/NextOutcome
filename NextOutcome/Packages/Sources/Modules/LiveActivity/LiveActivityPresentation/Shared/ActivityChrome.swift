import SwiftUI
import LiveActivityDomain

/// Type scale for activity surfaces. Numbers use tabular digits so updates do not shift
/// neighbouring text; sizes are fixed because the regions themselves are fixed.
public enum ActivityType {
    /// Expanded/lock-screen headline numbers (scores, chances, prices).
    public static let hero = Font.system(size: 30, weight: .bold).monospacedDigit()
    /// Secondary headline numbers beside a hero value.
    public static let heroSmall = Font.system(size: 22, weight: .bold).monospacedDigit()
    /// Team codes, tickers and outcome names on the main row.
    public static let code = Font.system(size: 17, weight: .heavy)
    /// Status sentences on the bottom row.
    public static let status = Font.system(size: 15, weight: .semibold).monospacedDigit()
    /// Small grey header text.
    public static let header = Font.system(size: 12, weight: .semibold).monospacedDigit()
    /// Captions under main-row values.
    public static let caption = Font.system(size: 13, weight: .semibold).monospacedDigit()
    /// Compact and minimal island text.
    public static let compact = Font.system(size: 15, weight: .bold).monospacedDigit()
    public static let pill = Font.system(size: 13, weight: .bold).monospacedDigit()
}

/// Amber used for "needs attention" states: stale data, awaiting result, postponed.
/// Mirrors `DSColor.categoryGold` (dark).
public extension ActivityPalette {
    static let caution = Color(hex: 0xE5A93C)
}

/// Header row: small grey context on the left (no brand wordmark).
public struct ActivityHeaderRow<Leading: View>: View {
    private let leading: Leading

    public init(showsWordmark: Bool = false, @ViewBuilder leading: () -> Leading) {
        _ = showsWordmark
        self.leading = leading()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 6) {
            leading
                .font(ActivityType.header)
                .foregroundStyle(ActivityPalette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

/// Red dot + "LIVE"; grey while the content is stale so a frozen match never looks live.
public struct ActivityLiveBadge: View {
    private let language: ActivityLanguage
    private let isStale: Bool

    public init(language: ActivityLanguage, isStale: Bool) {
        self.language = language
        self.isStale = isStale
    }

    public var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isStale ? ActivityPalette.textSecondary : ActivityPalette.live)
                .frame(width: 6, height: 6)
            Text(verbatim: language.text("LIVE", "直播"))
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(isStale ? ActivityPalette.textSecondary : ActivityPalette.live)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Filled capsule on the right of the status row, like Flighty's gate pill.
public struct ActivityPill<Content: View>: View {
    private let fill: Color
    private let foreground: Color
    private let content: Content

    public init(fill: Color, foreground: Color = .white, @ViewBuilder content: () -> Content) {
        self.fill = fill
        self.foreground = foreground
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 4) { content }
            .font(ActivityType.pill)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: 24)
            .background(Capsule().fill(fill))
    }
}

/// Hairline between the main row and the status row.
public struct ActivityDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(ActivityPalette.separator)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// "▲6" / "▼6" / "0" in trend colours. The arrow carries the direction for readers who
/// cannot tell the colours apart.
public struct ActivityTrendText: View {
    private let change: (text: String, trend: ActivityFormat.Trend)?
    private let font: Font

    public init(current: Double?, baseline: Double?, font: Font = ActivityType.caption) {
        change = ActivityFormat.pointChange(current: current, baseline: baseline)
        self.font = font
    }

    public var body: some View {
        if let change {
            let arrow = change.trend == .up ? "▲" : change.trend == .down ? "▼" : ""
            Text(verbatim: arrow + change.text)
                .font(font)
                .foregroundStyle(ActivityPalette.trend(change.trend))
                .contentTransition(.numericText())
        }
    }
}

/// Ring gauge for the minimal presentation and compact slots, echoing the app's ChanceGauge.
public struct ActivityChanceRing: View {
    private let probability: Double?
    private let tint: Color
    private let lineWidth: CGFloat
    private let showsNumber: Bool

    public init(probability: Double?, tint: Color, lineWidth: CGFloat = 2.5, showsNumber: Bool = true) {
        self.probability = probability
        self.tint = tint
        self.lineWidth = lineWidth
        self.showsNumber = showsNumber
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(ActivityPalette.raised, lineWidth: lineWidth)
                .padding(lineWidth / 2)
            if let probability, probability.isFinite {
                Circle()
                    .trim(from: 0, to: max(0, min(1, probability)))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(lineWidth / 2)
            }
            if showsNumber {
                Text(verbatim: ActivityFormat.percentNumber(probability) ?? "—")
                    .font(.system(size: 10, weight: .heavy).monospacedDigit())
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(ActivityPalette.textPrimary)
                    .contentTransition(.numericText())
                    .padding(lineWidth + 1.5)
            }
        }
    }
}

/// Horizontal bar split into proportional coloured segments (odds bar, Up/Down split).
/// Missing values leave the bar as an empty track.
public struct ActivitySegmentBar: View {
    public struct Segment {
        public let value: Double
        public let color: Color

        public init(value: Double, color: Color) {
            self.value = value
            self.color = color
        }
    }

    private let segments: [Segment]
    private let height: CGFloat
    private let gap: CGFloat

    public init(_ segments: [Segment], height: CGFloat = 6, gap: CGFloat = 2) {
        self.segments = segments.filter { $0.value.isFinite && $0.value > 0 }
        self.height = height
        self.gap = gap
    }

    public var body: some View {
        let total = segments.reduce(0) { $0 + $1.value }
        Group {
            if total > 0 {
                ProportionalSegmentLayout(
                    fractions: segments.map { $0.value / total },
                    gap: gap
                ) {
                    ForEach(segments.indices, id: \.self) { index in
                        Capsule().fill(segments[index].color)
                    }
                }
            } else {
                Capsule().fill(ActivityPalette.raised)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private struct ProportionalSegmentLayout: Layout {
    let fractions: [Double]
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 120
        let height = proposal.height ?? 6
        return CGSize(width: max(0, width), height: max(0, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let totalGap = gap * CGFloat(max(0, subviews.count - 1))
        let usable = max(0, bounds.width - totalGap)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            let fraction = index < fractions.count ? max(0, min(1, fractions[index])) : 0
            let segWidth = usable * CGFloat(fraction)
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: segWidth, height: bounds.height)
            )
            x += segWidth + gap
        }
    }
}

/// Full-row proportional background fill (`0...1`) built with a custom `Layout`
/// (zero `GeometryReader`) for deterministic first-frame WidgetKit archiving.
public struct ActivityProportionalFill: View {
    private let fraction: Double
    private let fillColor: Color
    private let trackColor: Color
    private let cornerRadius: CGFloat

    public init(
        fraction: Double,
        fillColor: Color,
        trackColor: Color = Color.white.opacity(0.045),
        cornerRadius: CGFloat = 7
    ) {
        self.fraction = fraction.isFinite ? max(0, min(1, fraction)) : 0
        self.fillColor = fillColor
        self.trackColor = trackColor
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(trackColor)
            if fraction > 0.005 {
                ProportionalFillLayout(fraction: fraction) {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fillColor)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ProportionalFillLayout: Layout {
    let fraction: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: max(0, proposal.width ?? 0), height: max(0, proposal.height ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let width = max(bounds.height * 0.45, bounds.width * CGFloat(fraction))
        subview.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: min(bounds.width, width), height: bounds.height)
        )
    }
}

/// Polyline of evenly spaced samples. An optional reference value (the price to beat)
/// is included in the vertical range and drawn as a dashed line.
public struct ActivitySparkline: View {
    private let values: [Double]
    private let reference: Double?
    private let color: Color
    private let lineWidth: CGFloat

    public init(values: [Double], reference: Double? = nil, color: Color, lineWidth: CGFloat = 2) {
        self.values = values.filter(\.isFinite)
        self.reference = reference.flatMap { $0.isFinite ? $0 : nil }
        self.color = color
        self.lineWidth = lineWidth
    }

    public var body: some View {
        GeometryReader { proxy in
            let range = Self.range(values + (reference.map { [$0] } ?? []))
            ZStack {
                if let reference {
                    let y = Self.y(reference, range: range, height: proxy.size.height)
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                    .stroke(ActivityPalette.textSecondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if values.count >= 2 {
                    Path { path in
                        let step = proxy.size.width / CGFloat(values.count - 1)
                        for (index, value) in values.enumerated() {
                            let point = CGPoint(x: CGFloat(index) * step, y: Self.y(value, range: range, height: proxy.size.height))
                            index == 0 ? path.move(to: point) : path.addLine(to: point)
                        }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                    Circle()
                        .fill(color)
                        .frame(width: lineWidth * 3, height: lineWidth * 3)
                        .position(x: proxy.size.width,
                                  y: Self.y(values[values.count - 1], range: range, height: proxy.size.height))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private static func range(_ values: [Double]) -> ClosedRange<Double> {
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        if high - low < .ulpOfOne {
            let pad = max(abs(high) * 0.0005, 0.005)
            return (low - pad)...(high + pad)
        }
        return low...high
    }

    private static func y(_ value: Double, range: ClosedRange<Double>, height: CGFloat) -> CGFloat {
        let inset: CGFloat = 3
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? (value - range.lowerBound) / span : 0.5
        return inset + (height - inset * 2) * CGFloat(1 - fraction)
    }
}

/// Bottom-row note shown once `context.isStale` is true. It replaces live wording so a
/// frozen number is never presented as current.
public struct ActivityStaleNote: View {
    private let language: ActivityLanguage
    private let updatedAt: Date

    public init(language: ActivityLanguage, updatedAt: Date) {
        self.language = language
        self.updatedAt = updatedAt
    }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.circle.fill")
            Text(verbatim: language.text("Not updated since ", "停在 ")) + Text(updatedAt, style: .time)
        }
        .font(ActivityType.caption)
        .foregroundStyle(ActivityPalette.caution)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .environment(\.locale, language.locale)
    }
}

/// Primary text colour that steps back to secondary when stale or in Always-On dimming.
public struct ActivityValueStyle: ViewModifier {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    private let isStale: Bool
    private let color: Color

    public init(isStale: Bool, color: Color = ActivityPalette.textPrimary) {
        self.isStale = isStale
        self.color = color
    }

    public func body(content: Content) -> some View {
        content.foregroundStyle(isStale ? ActivityPalette.textSecondary : color)
            .opacity(isLuminanceReduced ? 0.85 : 1)
    }
}

public extension View {
    /// Applies `ActivityValueStyle`.
    func activityValue(isStale: Bool, color: Color = ActivityPalette.textPrimary) -> some View {
        modifier(ActivityValueStyle(isStale: isStale, color: color))
    }
}
