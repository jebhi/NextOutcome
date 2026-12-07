import Foundation

/// A candidate in a grouped event has multi-outcome meaning even when its CLOB market is Yes/No.
public enum OutcomeColorRole: Equatable, Sendable {
    case yes, no, probability
    public static func role(market: Market, outcome: Outcome, representsCandidate: Bool = false) -> Self {
        guard !representsCandidate, market.outcomes.count == 2,
              market.outcomes.contains(where: { $0.title.caseInsensitiveCompare("Yes") == .orderedSame }),
              market.outcomes.contains(where: { $0.title.caseInsensitiveCompare("No") == .orderedSame })
        else { return .probability }
        return outcome.title.caseInsensitiveCompare("Yes") == .orderedSame ? .yes : .no
    }
}
