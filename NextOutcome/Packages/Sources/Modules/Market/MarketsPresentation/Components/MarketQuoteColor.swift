import SwiftUI
import MarketsDomain
import DesignSystem

enum MarketQuoteColor {
    static func color(market: Market, outcome: Outcome, representsCandidate: Bool = false, teamColorHex: String? = nil) -> Color {
        if let official = Color(hexString: teamColorHex) { return official }
        switch OutcomeColorRole.role(market: market, outcome: outcome, representsCandidate: representsCandidate) {
        case .yes: return DSColor.positive
        case .no: return DSColor.negative
        case .probability: return ProbabilityColor.color(MarketFormatting.fraction(outcome.price))
        }
    }
}
