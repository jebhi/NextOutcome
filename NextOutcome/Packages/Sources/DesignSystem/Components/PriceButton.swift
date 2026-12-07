import SwiftUI

/// A titled probability purchase key. Prices are raw probabilities, not formatted
/// whole-cent strings; the title and percentage belong to one button, never nested buttons.
public struct PriceButton: View {
    public enum Style {
        case yes, no, team, solid(Color), brand(Color), neutral
    }
    /// DesignSystem does not import the market module's Side. Callers explicitly map
    /// the selected contract to this visual side, independently of the label text.
    public enum Side: Sendable, Equatable { case yes, no }

    private let title: String
    private let probability: Double?
    private let style: Style
    private let action: () -> Void

    public init(title: String, price: Decimal?, side: Side, action: @escaping () -> Void) {
        self.title = title
        probability = PredictionProbabilityQuote(price: price).probability
        style = side == .yes ? .yes : .no
        self.action = action
    }

    /// Compatibility for the still-supported gallery and sports static-cent callers.
    /// New/live callers must pass raw Decimal prices using the typed-side initializer.
    public init(title: String, price: String, rolling: Double? = nil, style: Style, action: @escaping () -> Void) {
        self.title = title
        let cents = Double(price.filter { $0.isNumber || $0 == "." })
        probability = PredictionProbabilityQuote(rolling ?? cents.map { $0 / 100 }).probability
        self.style = style
        self.action = action
    }

    public var body: some View {
        ProbabilityButton(probability, color: quoteColor, title: title, action: action)
    }
    private var quoteColor: Color? {
        switch style {
        case .yes: DSColor.positive
        case .no: DSColor.negative
        case .solid(let color), .brand(let color): color
        case .team, .neutral: probability.map(ProbabilityColor.color)
        }
    }
}
