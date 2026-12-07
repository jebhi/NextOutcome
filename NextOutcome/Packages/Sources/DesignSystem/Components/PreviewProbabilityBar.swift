import SwiftUI

/// A bounded quantity meter, not a time series. Missing/invalid quotes are not 0%.
public struct PreviewProbabilityBar: View {
    private let quote: PredictionProbabilityQuote
    private let color: Color?
    private let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.glyphNumberReduceMotionOverride) private var motionOverride
    private var reduceMotion: Bool { systemReduceMotion || motionOverride == true }
    public init(fraction: Double?, color: Color? = nil, height: CGFloat = 5) {
        quote = PredictionProbabilityQuote(fraction); self.color = color
        self.height = height
    }
    public var body: some View {
        let tint = ProbabilitySurfaceTreatment.tint(color)
        GeometryReader { geometry in
            if let probability = quote.probability {
                Capsule().fill(tint).frame(width: geometry.size.width * probability)
            }
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : .easeOut(duration: GlyphWheelConfiguration.quote.duration), value: quote.probability)
        .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Probability")
        .accessibilityValue(quote.probability == nil ? "Unavailable" : quote.percentText)
    }
}
