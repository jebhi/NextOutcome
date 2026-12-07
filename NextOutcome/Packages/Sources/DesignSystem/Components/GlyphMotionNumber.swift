import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum GlyphNumberInput: Equatable {
    case text(String), value(Double), nullable(Double?)

    var kind: Int {
        switch self { case .text: 0; case .value: 1; case .nullable: 2 }
    }
}

private struct GlyphNumberOverflowKey: EnvironmentKey { static let defaultValue = false }
private struct GlyphNumberReduceMotionOverrideKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}
#if canImport(UIKit)
private struct GlyphNumberDisplayClockKey: EnvironmentKey {
    static let defaultValue: GlyphNumberDisplayClock? = nil
}
#endif
extension EnvironmentValues {
    public var glyphNumberAllowsOverflow: Bool {
        get { self[GlyphNumberOverflowKey.self] }
        set { self[GlyphNumberOverflowKey.self] = newValue }
    }
    /// Explicit fixture override can only add reduced motion.
    public var glyphNumberReduceMotionOverride: Bool? {
        get { self[GlyphNumberReduceMotionOverrideKey.self] }
        set { self[GlyphNumberReduceMotionOverrideKey.self] = newValue }
    }
    #if canImport(UIKit)
    var glyphNumberDisplayClock: GlyphNumberDisplayClock? {
        get { self[GlyphNumberDisplayClockKey.self] }
        set { self[GlyphNumberDisplayClockKey.self] = newValue }
    }
    #endif
}

private final class GlyphMetricsBox: NSObject {
    let metrics: GlyphNumberMetrics
    init(_ metrics: GlyphNumberMetrics) { self.metrics = metrics }
}

/// UIKit owns character labels and frame sampling. The view supplies source values and style.
public struct GlyphMotionNumber: View {
    private let input: GlyphNumberInput
    private let role: GlyphNumberRole
    private let format: GlyphNumberFormat
    private let pointSize: CGFloat
    private let weight: Font.Weight
    private let fixedWidth: CGFloat?
    private let alignment: HorizontalAlignment
    private let valueColor: ((Double) -> Color)?
    @Environment(\.glyphNumberAllowsOverflow) private var allowsOverflow
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.glyphNumberReduceMotionOverride) private var motionOverride
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var feedActive
    @State private var isVisible = true
    #if canImport(UIKit)
    @Environment(\.glyphNumberDisplayClock) private var sharedClock
    #endif

    public init(text: String, pointSize: CGFloat, weight: Font.Weight = .bold,
                role: GlyphNumberRole = .amount, width: CGFloat? = nil, alignment: HorizontalAlignment = .center) {
        input = .text(text); self.role = role; format = .currency; self.pointSize = pointSize
        self.weight = weight; fixedWidth = width; self.alignment = alignment; valueColor = nil
    }

    public init(value: Decimal, pointSize: CGFloat, weight: Font.Weight = .semibold,
                role: GlyphNumberRole = .counter, format: GlyphNumberFormat = .currency,
                width: CGFloat? = nil, alignment: HorizontalAlignment = .center, valueColor: ((Double) -> Color)? = nil) {
        self.init(number: NSDecimalNumber(decimal: value).doubleValue, pointSize: pointSize, weight: weight,
                  role: role, format: format, width: width, alignment: alignment, valueColor: valueColor)
    }

    public init(value: Decimal?, pointSize: CGFloat, weight: Font.Weight = .semibold,
                role: GlyphNumberRole = .payout, format: GlyphNumberFormat = .currency,
                alignment: HorizontalAlignment = .leading) {
        self.init(number: value.map { NSDecimalNumber(decimal: $0).doubleValue }, pointSize: pointSize,
                  weight: weight, role: role, format: format, alignment: alignment)
    }

    public init(number value: Double?, pointSize: CGFloat, weight: Font.Weight = .semibold,
                role: GlyphNumberRole = .payout, format: GlyphNumberFormat = .currency,
                alignment: HorizontalAlignment = .leading) {
        input = .nullable(value.flatMap { $0.isFinite ? $0 : nil })
        self.role = role; self.format = format; self.pointSize = pointSize
        self.weight = weight; fixedWidth = nil; self.alignment = alignment; valueColor = nil
    }

    public init(number value: Double, pointSize: CGFloat, weight: Font.Weight = .semibold,
                role: GlyphNumberRole = .counter, format: GlyphNumberFormat = .currency,
                width: CGFloat? = nil, alignment: HorizontalAlignment = .center, valueColor: ((Double) -> Color)? = nil) {
        input = .value(value); self.role = role; self.format = format; self.pointSize = pointSize
        self.weight = weight; fixedWidth = width; self.alignment = alignment; self.valueColor = valueColor
    }

    public var body: some View {
        renderedNumber
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onScrollVisibilityChange(threshold: 0.01) { isVisible = $0 }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(targetText))
            .accessibilityValue(Text(targetText))
    }

    @ViewBuilder
    private var renderedNumber: some View {
        #if canImport(UIKit)
        let renderer = UIKitGlyphNumberRenderer(configuration: configuration, sharedClock: sharedClock)
        if valueColor != nil {
            renderer
        } else {
            // Source-atop applies the caller's complete foreground style to UIKit glyph alpha.
            // The larger fill also colors amount deletions outside the row's layout bounds.
            renderer.overlay {
                Rectangle().fill(.foreground).padding(-pointSize * 4).blendMode(.sourceAtop)
            }.compositingGroup()
        }
        #else
        SwiftUIGlyphNumberRenderer(input: input, role: role, format: format,
            metrics: Self.metrics(pointSize: pointSize, weight: weight, role: role, extraGlyphs: targetText),
            font: .system(size: pointSize, weight: weight, design: role == .amount ? .rounded : .default),
            pointSize: pointSize, layout: .number(width: fixedWidth, alignment: alignment),
            allowsOverflow: allowsOverflow, reduceMotion: systemReduceMotion || motionOverride == true,
            active: scenePhase == .active && feedActive && isVisible, valueColor: valueColor)
        #endif
    }

    #if canImport(UIKit)
    private var configuration: GlyphNumberViewConfiguration {
        var result = GlyphNumberViewConfiguration(input: input, role: role, format: format,
            metrics: Self.metrics(pointSize: pointSize, weight: weight, role: role, extraGlyphs: targetText),
            font: Self.platformFont(pointSize: pointSize, weight: weight, role: role),
            layout: .number(width: fixedWidth, alignment: alignment))
        result.allowsOverflow = allowsOverflow
        result.reduceMotion = systemReduceMotion || motionOverride == true
        result.active = scenePhase == .active && feedActive && isVisible
        if let valueColor { result.valueColor = { UIColor(valueColor($0)) } }
        return result
    }
    #endif

    private var targetText: String {
        switch input {
        case .text(let text): text
        case .value(let value): format.string(value)
        case .nullable(let value): value.map(format.string) ?? "—"
        }
    }
    static func measuredWidth(text: String, pointSize: CGFloat, weight: Font.Weight = .semibold,
                              role: GlyphNumberRole = .odds) -> CGFloat {
        let measurements = metrics(pointSize: pointSize, weight: weight, role: role)
        return CGFloat(text.map { measurements.width(String($0)) }.reduce(0, +))
    }
    private static let metricsCache: NSCache<NSString, GlyphMetricsBox> = {
        let cache = NSCache<NSString, GlyphMetricsBox>(); cache.countLimit = 96; return cache
    }()
    static func metrics(pointSize: CGFloat, weight: Font.Weight, role: GlyphNumberRole,
                        extraGlyphs: String = "") -> GlyphNumberMetrics {
        #if canImport(UIKit)
        let uiWeight: UIFont.Weight = weight == .heavy ? .heavy : weight == .black ? .black : weight == .bold ? .bold : weight == .semibold ? .semibold : .medium
        let glyphs = Set(["$", ",", ".", "-", "+", "%", "×", "e", "—", " ", "<", ">"]
            + "0123456789".map(String.init) + extraGlyphs.map(String.init))
        let key = "\(pointSize)|\(uiWeight.rawValue)|\(role == .amount)|\(glyphs.sorted().joined())" as NSString
        if let cached = metricsCache.object(forKey: key) { return cached.metrics }
        let font = platformFont(pointSize: pointSize, weight: weight, role: role)
        var advances: [String: Double] = [:]
        for glyph in glyphs {
            advances[glyph] = Double((glyph as NSString).size(withAttributes: [.font: font]).width)
        }
        let result = GlyphNumberMetrics(digitWidth: Double(("0" as NSString).size(withAttributes: [.font: font]).width),
                                        lineHeight: Double(font.lineHeight), advances: advances)
        metricsCache.setObject(GlyphMetricsBox(result), forKey: key)
        return result
        #else
        return .init(digitWidth: Double(pointSize) * 0.62, lineHeight: Double(pointSize) * 1.20)
        #endif
    }

    #if canImport(UIKit)
    static func platformFont(pointSize: CGFloat, weight: Font.Weight, role: GlyphNumberRole) -> UIFont {
        let uiWeight: UIFont.Weight = weight == .heavy ? .heavy : weight == .black ? .black : weight == .bold ? .bold : weight == .semibold ? .semibold : .medium
        let base = UIFont.monospacedDigitSystemFont(ofSize: pointSize, weight: uiWeight)
        if role == .amount, let descriptor = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: descriptor, size: pointSize)
        }
        return base
    }
    #endif
}
