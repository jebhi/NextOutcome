import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The multiplier is a sibling readout; only the percentage is a purchase key.
public struct ProbabilityButton: View {
    private let probability: Double?
    private let color: Color?
    private let solidColor: Color?
    private let solidLipColor: Color?
    private let showsMultiplier: Bool
    private let title: String?
    private let layout: ProbabilityKeyGeometry.Layout
    private let action: (() -> Void)?
    private let hapticsOnRelease: Bool
    private let displaysPlainPercentage: Bool
    private let showsBorder: Bool
    @ScaledMetric(relativeTo: .subheadline) private var pointSize: CGFloat = 16

    public init(_ probability: Double?, color: Color? = nil, solidColor: Color? = nil, solidLipColor: Color? = nil, showsMultiplier: Bool = true, title: String? = nil, layout: ProbabilityKeyGeometry.Layout = .compact, displaysPlainPercentage: Bool = false, showsBorder: Bool = true, hapticsOnRelease: Bool = false, action: (() -> Void)? = nil) {
        self.probability = probability; self.color = color; self.showsMultiplier = showsMultiplier; self.title = title; self.action = action
        self.hapticsOnRelease = hapticsOnRelease
        self.solidColor = solidColor
        self.solidLipColor = solidLipColor
        self.layout = layout
        self.displaysPlainPercentage = displaysPlainPercentage
        self.showsBorder = showsBorder
    }
    public init(price: Decimal?, color: Color? = nil, solidColor: Color? = nil, solidLipColor: Color? = nil, showsMultiplier: Bool = true, title: String? = nil, layout: ProbabilityKeyGeometry.Layout = .compact, displaysPlainPercentage: Bool = false, showsBorder: Bool = true, hapticsOnRelease: Bool = false, action: (() -> Void)? = nil) {
        self.init(PredictionProbabilityQuote(price: price).probability, color: color, solidColor: solidColor, solidLipColor: solidLipColor, showsMultiplier: showsMultiplier, title: title, layout: layout, displaysPlainPercentage: displaysPlainPercentage, showsBorder: showsBorder, hapticsOnRelease: hapticsOnRelease, action: action)
    }
    public var body: some View {
        QuoteNumberClock(quote: PredictionProbabilityQuote(probability)) { quote in
            HStack(spacing: CGFloat(ProbabilityKeyGeometry.quoteSpacing)) {
                if showsMultiplier { PayoutMultipleNumber(quote: quote, pointSize: pointSize * 0.87) }
            PercentagePurchaseKey(quote: quote, color: color, solidColor: solidColor, solidLipColor: solidLipColor, showsMultiplier: showsMultiplier, pointSize: pointSize, title: title, layout: layout, displaysPlainPercentage: displaysPlainPercentage, showsBorder: showsBorder, hapticsOnRelease: hapticsOnRelease, action: action)
            }.fixedSize(horizontal: title == nil, vertical: false)
        }
    }
}

public struct ProbabilityQuoteColumns: View {
    private let price: Decimal?
    private let solidColor: Color?
    private let showsMultiplier: Bool
    private let onSelect: (() -> Void)?
    private let displaysPlainPercentage: Bool
    private let showsBorder: Bool
    private let hapticsOnRelease: Bool
    public init(price: Decimal?, solidColor: Color? = nil, showsMultiplier: Bool = true, displaysPlainPercentage: Bool = false, showsBorder: Bool = true, hapticsOnRelease: Bool = false, onSelect: (() -> Void)? = nil) {
        self.price = price; self.solidColor = solidColor; self.onSelect = onSelect
        self.showsMultiplier = showsMultiplier
        self.displaysPlainPercentage = displaysPlainPercentage
        self.showsBorder = showsBorder
        self.hapticsOnRelease = hapticsOnRelease
    }
    public var body: some View {
        ProbabilityButton(price: price, solidColor: solidColor, showsMultiplier: showsMultiplier,
                          displaysPlainPercentage: displaysPlainPercentage, showsBorder: showsBorder,
                          hapticsOnRelease: hapticsOnRelease, action: onSelect)
    }
}

/// Contract direction actions share the probability keys' face, lip and press travel.
public struct ProbabilityActionButton: View {
    private let title: LocalizedStringKey
    private let color: Color
    private let action: () -> Void
    public init(_ title: LocalizedStringKey, color: Color, action: @escaping () -> Void) {
        self.title = title; self.color = color; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }.buttonStyle(PercentageKeyStyle(color: nil, solidColor: color))
    }
}

/// Percentage and reciprocal use the same wheel rule/clock, not the same direction.
public struct ProbabilityReadout: View {
    private let value: Double?
    private let color: Color?
    private let showsBackground: Bool
    private let showsMultiplier: Bool
    private let size: Size
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    public enum Size: Sendable, Equatable { case compact, regular, large }
    public init(_ value: Double?, color: Color? = nil, size: Size = .regular,
                showsBackground: Bool = true, showsMultiplier: Bool = true, continuous: Bool = false) {
        self.value = value; self.color = color; self.size = size; self.showsBackground = showsBackground
        self.showsMultiplier = showsMultiplier
    }
    public init(price: Decimal?, color: Color? = nil, size: Size = .regular,
                showsBackground: Bool = true, showsMultiplier: Bool = true, continuous: Bool = false) {
        self.init(PredictionProbabilityQuote(price: price).probability, color: color, size: size,
                  showsBackground: showsBackground, showsMultiplier: showsMultiplier, continuous: continuous)
    }
    public var body: some View {
        let pointSize = (size == .compact ? 12.0 : size == .large ? 26.0 : 16.0) * textScale
        let scale = CGFloat(ProbabilityKeyGeometry.scale(for: Double(pointSize)))
        QuoteNumberClock(quote: PredictionProbabilityQuote(value)) { quote in
            HStack(spacing: CGFloat(ProbabilityKeyGeometry.quoteSpacing) * textScale) {
                if showsMultiplier { PayoutMultipleNumber(quote: quote, pointSize: pointSize * 0.87) }
                PercentageNumber(quote: quote, pointSize: pointSize)
                    .foregroundStyle(DSColor.textPrimary)
                    .padding(.horizontal, showsBackground ? CGFloat(ProbabilityKeyGeometry.horizontalInset) * scale : 0)
                    .frame(minWidth: showsBackground ? CGFloat(ProbabilityKeyGeometry.minimumWidth) * scale : 0,
                           minHeight: showsBackground ? CGFloat(ProbabilityKeyGeometry.minimumHeight) * scale : 0)
                    .modifier(PercentageKeyBackground(color: color, pressed: false, interactive: false, showsBackground: showsBackground))
            }
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Probability")
            .accessibilityValue(showsMultiplier ? quote.accessibilityValue : quote.percentText)
            .accessibilityIdentifier("market.probabilityQuote")
        }
    }
}

/// The quote pair shares its update epoch and UIKit frame sampler.
private struct QuoteNumberClock<Content: View>: View {
    let quote: PredictionProbabilityQuote
    let content: (PredictionProbabilityQuote) -> Content
    @State private var displayedQuote: PredictionProbabilityQuote
    #if canImport(UIKit)
    @State private var clock = GlyphNumberDisplayClock()
    #else
    @State private var epoch = Date().timeIntervalSinceReferenceDate
    #endif

    init(quote: PredictionProbabilityQuote, @ViewBuilder content: @escaping (PredictionProbabilityQuote) -> Content) {
        self.quote = quote
        self.content = content
        _displayedQuote = State(initialValue: quote)
    }

    var body: some View {
        Group {
            #if canImport(UIKit)
            content(displayedQuote).environment(\.glyphNumberDisplayClock, clock)
            #else
            content(displayedQuote).environment(\.glyphNumberFallbackEpoch, epoch)
            #endif
        }
        .onChange(of: quote) { _, new in
            #if canImport(UIKit)
            clock.beginUpdate()
            #else
            epoch = Date().timeIntervalSinceReferenceDate
            #endif
            displayedQuote = new
        }
    }
}

private struct PayoutMultipleNumber: View {
    let quote: PredictionProbabilityQuote
    let pointSize: CGFloat
    var body: some View {
        let width = CGFloat(ProbabilityKeyGeometry.multiplierWidth) * pointSize / (16 * 0.87)
        let measuredWidth = GlyphMotionNumber.measuredWidth(text: quote.multiplierText, pointSize: pointSize)
        let fittedPointSize = pointSize * min(1, width / max(1, measuredWidth))
        GlyphMotionNumber(number: quote.totalPayoutMultiplier, pointSize: fittedPointSize,
                          role: .odds, format: .multiplier, alignment: .trailing)
        .frame(width: width, alignment: .trailing)
        .foregroundStyle(DSColor.textSecondary).accessibilityHidden(true)
    }
}

private struct PercentageNumber: View {
    let quote: PredictionProbabilityQuote
    let pointSize: CGFloat
    var displaysPlainPercentage = false
    var body: some View {
        GlyphMotionNumber(number: quote.probability, pointSize: pointSize, weight: .bold,
                          role: .odds, format: displaysPlainPercentage ? .plainProbability : .probability,
                          alignment: .center)
            .fixedSize()
    }
}

private struct PercentagePurchaseKey: View {
    let quote: PredictionProbabilityQuote
    let color: Color?
    let solidColor: Color?
    let solidLipColor: Color?
    let showsMultiplier: Bool
    let pointSize: CGFloat
    let title: String?
    let layout: ProbabilityKeyGeometry.Layout
    let displaysPlainPercentage: Bool
    let showsBorder: Bool
    let hapticsOnRelease: Bool
    let action: (() -> Void)?
    @Environment(\.isEnabled) private var isEnabled
    @State private var isPressed = false

    private var canActivate: Bool {
        isEnabled && quote.probability != nil && quote.probability != 0 && quote.probability != 1
    }

    var body: some View {
        Group {
            if let action {
                if hapticsOnRelease {
                    #if os(iOS)
                    ZStack {
                        label.modifier(PercentageKeyBackground(
                            color: color,
                            solidColor: solidColor,
                            solidLipColor: solidLipColor,
                            pressed: isPressed,
                            interactive: true,
                            layout: layout,
                            showsBorder: showsBorder
                        ))
                        OutcomeReleaseTrackingControl(isEnabled: canActivate, isPressed: $isPressed) { isTouchInside in
                            AppHaptics.emit(.light)
                            if isTouchInside { action() }
                        }
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        if canActivate { action() }
                    }
                    #else
                    Button(action: action) { label }
                        .buttonStyle(PercentageKeyStyle(color: color, solidColor: solidColor, solidLipColor: solidLipColor, layout: layout, showsBorder: showsBorder))
                        .disabled(!canActivate)
                    #endif
                } else {
                    Button(action: action) { label }
                        .buttonStyle(PercentageKeyStyle(color: color, solidColor: solidColor, solidLipColor: solidLipColor, layout: layout, showsBorder: showsBorder))
                        .disabled(!canActivate)
                }
            } else { label.modifier(PercentageKeyBackground(color: color, solidColor: solidColor, solidLipColor: solidLipColor, pressed: false, interactive: false, layout: layout, showsBorder: showsBorder)) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title ?? "Probability"))
        .accessibilityValue(showsMultiplier ? quote.accessibilityValue : quote.percentText)
        .accessibilityIdentifier("market.probabilityQuote")
    }
    private var label: some View {
        let scale = CGFloat(ProbabilityKeyGeometry.scale(for: Double(pointSize)))
        return HStack(spacing: CGFloat(ProbabilityKeyGeometry.quoteSpacing) * scale) {
            if let title {
                Text(verbatim: title).font(.system(size: pointSize, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                    .opacity(layout == .trade && solidColor != nil ? 0.55 : 1)
            }
            PercentageNumber(quote: quote, pointSize: pointSize, displaysPlainPercentage: displaysPlainPercentage)
                .layoutPriority(1)
        }.foregroundStyle(solidColor == nil ? DSColor.textPrimary : .white)
            .padding(.horizontal, CGFloat(ProbabilityKeyGeometry.horizontalInset) * scale)
            .frame(width: title == nil ? CGFloat(ProbabilityKeyGeometry.minimumWidth) * scale : nil)
            .frame(minWidth: CGFloat(ProbabilityKeyGeometry.minimumWidth) * scale,
                   maxWidth: layout == .trade ? .infinity : nil,
                   minHeight: CGFloat(layout.minimumHeight) * scale)
            .contentShape(Rectangle())
    }
}

#if os(iOS)
private struct OutcomeReleaseTrackingControl: UIViewRepresentable {
    let isEnabled: Bool
    @Binding var isPressed: Bool
    let onEndTracking: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isPressed: $isPressed, onEndTracking: onEndTracking)
    }

    func makeUIView(context: Context) -> OutcomeTrackingControl {
        let control = OutcomeTrackingControl()
        control.onPressedChanged = { [weak coordinator = context.coordinator] pressed in
            coordinator?.isPressed.wrappedValue = pressed
        }
        control.onEndTracking = { [weak coordinator = context.coordinator] isTouchInside in
            coordinator?.onEndTracking(isTouchInside)
        }
        control.isEnabled = isEnabled
        control.backgroundColor = .clear
        control.isOpaque = false
        control.accessibilityElementsHidden = true
        return control
    }

    func updateUIView(_ control: OutcomeTrackingControl, context: Context) {
        context.coordinator.isPressed = $isPressed
        context.coordinator.onEndTracking = onEndTracking
        control.isEnabled = isEnabled
    }

    final class Coordinator {
        var isPressed: Binding<Bool>
        var onEndTracking: (Bool) -> Void

        init(isPressed: Binding<Bool>, onEndTracking: @escaping (Bool) -> Void) {
            self.isPressed = isPressed
            self.onEndTracking = onEndTracking
        }
    }
}

private final class OutcomeTrackingControl: UIControl {
    var onPressedChanged: ((Bool) -> Void)?
    var onEndTracking: ((Bool) -> Void)?

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard isEnabled else { return false }
        isHighlighted = true
        onPressedChanged?(true)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let isInside = point(inside: touch.location(in: self), with: event)
        if isHighlighted != isInside {
            isHighlighted = isInside
            onPressedChanged?(isInside)
        }
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        let isTouchInside = touch.map { point(inside: $0.location(in: self), with: event) } ?? false
        isHighlighted = false
        onPressedChanged?(false)
        onEndTracking?(isTouchInside)
    }

    override func cancelTracking(with event: UIEvent?) {
        isHighlighted = false
        onPressedChanged?(false)
    }
}
#endif

/// Shared face, lip and press treatment for preview and detail quotes.
enum ProbabilitySurfaceTreatment {
    static let cornerRadius = CGFloat(ProbabilityKeyGeometry.cornerRadius)
    static let lip = CGFloat(ProbabilityKeyGeometry.lip)
    static let pressTravel = CGFloat(ProbabilityKeyGeometry.pressTravel)
    static var base: Color { DSColor.surfaceElevated }
    static var face: Color { DSColor.background }
    static var accent: Color { DSColor.chartPrimary }
    static func tint(_ color: Color?) -> Color { color ?? accent }
}
private struct PercentageKeyStyle: ButtonStyle {
    let color: Color?
    let solidColor: Color?
    var solidLipColor: Color? = nil
    var layout: ProbabilityKeyGeometry.Layout = .compact
    var showsBorder = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(PercentageKeyBackground(color: color, solidColor: solidColor, solidLipColor: solidLipColor, pressed: configuration.isPressed, interactive: true, layout: layout, showsBorder: showsBorder))
    }
}
private struct PercentageKeyBackground: ViewModifier {
    let color: Color?
    var solidColor: Color? = nil
    var solidLipColor: Color? = nil
    let pressed: Bool
    let interactive: Bool
    var layout: ProbabilityKeyGeometry.Layout = .compact
    var showsBackground = true
    var showsBorder = true
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.glyphNumberReduceMotionOverride) private var motionOverride
    private var reduceMotion: Bool { systemReduceMotion || motionOverride == true }
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(layout.cornerRadius))
        let travel = interactive && enabled && pressed ? ProbabilitySurfaceTreatment.pressTravel : 0
        content
            .background {
                if showsBackground {
                    shape.fill(solidColor ?? ProbabilitySurfaceTreatment.face)
                        .overlay { if let color { shape.fill(color.opacity(enabled ? 0.12 : 0.06)) } }
                        .overlay {
                            if showsBorder {
                                shape.strokeBorder(solidColor?.mix(with: .black, by: 0.12) ?? DSColor.separator,
                                                    lineWidth: CGFloat(ProbabilityKeyGeometry.borderWidth))
                            }
                        }
                }
            }
            .offset(y: travel)
            .background(alignment: .bottom) {
                if showsBackground {
                    shape.fill(solidLipColor ?? solidColor?.mix(with: .black, by: 0.22) ?? ProbabilitySurfaceTreatment.base)
                        .overlay { if let color { shape.fill(color.opacity(0.18)) } }
                        .offset(y: CGFloat(layout.lip))
                }
            }
            .padding(.bottom, showsBackground ? CGFloat(layout.lip) : 0)
            .scaleEffect(layout == .trade && enabled && pressed && !reduceMotion ? 0.98 : 1)
            .opacity(enabled || layout == .trade ? 1 : 0.6)
            .animation(reduceMotion ? nil : .easeOut(duration: layout == .trade && pressed ? 0.05 : 0.10), value: pressed)
    }
}
