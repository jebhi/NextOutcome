import Foundation

/// Dynamic content of a tracked market. ActivityKit caps an encoded state at 4 KB, so
/// series are short, evenly sampled arrays and text is display-ready.
///
/// Probabilities are raw 0...1 values from the same quotes the app shows; nil means the
/// source has no valid quote, which views render as unavailable rather than as zero.
public struct MarketActivityState: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Hashable, Sendable {
        /// Scheduled but not started (sports before kick-off, a round before its open).
        case upcoming
        case live
        /// Trading or the round has stopped, the authoritative result is not confirmed yet.
        case awaitingResult
        /// A confirmed result is available.
        case resolved
        /// No valid data for this market right now.
        case unavailable
    }

    public var phase: Phase
    /// Time of the newest real data in this state, not the time it was sent.
    public var updatedAt: Date
    public var sports: SportsActivityState?
    public var upDown: UpDownActivityState?
    public var event: EventActivityState?
    /// The user's paper position on this market, when one exists.
    public var position: ActivityPosition?

    public init(phase: Phase, updatedAt: Date, sports: SportsActivityState? = nil, upDown: UpDownActivityState? = nil,
                event: EventActivityState? = nil, position: ActivityPosition? = nil) {
        self.phase = phase
        self.updatedAt = updatedAt
        self.sports = sports
        self.upDown = upDown
        self.event = event
        self.position = position
    }
}

public enum ActivitySide: String, Codable, Hashable, Sendable { case home, away, draw }

public struct SportsChances: Codable, Hashable, Sendable {
    public var home: Double?
    public var away: Double?
    public var draw: Double?

    public init(home: Double?, away: Double?, draw: Double? = nil) {
        self.home = home
        self.away = away
        self.draw = draw
    }

    public subscript(side: ActivitySide) -> Double? {
        switch side {
        case .home: home
        case .away: away
        case .draw: draw
        }
    }
}

public struct SportsActivityState: Codable, Hashable, Sendable {
    /// Scores stay nil before a match starts; a real 0 is a score, not a missing one.
    public var homeScore: Int?
    public var awayScore: Int?
    /// Full-game moneyline chances.
    public var chances: SportsChances
    /// Chances when tracking began, used for the "since tracking" change.
    public var baseline: SportsChances?
    /// Localised period such as "Q4", "2nd Half" or "Map 2 of 3".
    public var periodText: String?
    /// Localised clock or minute such as "2:31" or "67'".
    public var clockText: String?
    /// Short localised status for non-live phases, e.g. "Halftime" or "Postponed".
    public var statusText: String?
    public var startDate: Date?
    /// Only an authoritative result sets a winner; a 0.99 quote does not.
    public var winner: ActivitySide?
    /// The side whose chance the compact and minimal presentations follow.
    public var focus: ActivitySide

    public init(homeScore: Int?, awayScore: Int?, chances: SportsChances, baseline: SportsChances?, periodText: String?,
                clockText: String?, statusText: String?, startDate: Date?, winner: ActivitySide?, focus: ActivitySide) {
        self.homeScore = homeScore
        self.awayScore = awayScore
        self.chances = chances
        self.baseline = baseline
        self.periodText = periodText
        self.clockText = clockText
        self.statusText = statusText
        self.startDate = startDate
        self.winner = winner
        self.focus = focus
    }
}

public enum UpDownDirection: String, Codable, Hashable, Sendable { case up, down }

public struct UpDownActivityState: Codable, Hashable, Sendable {
    /// The current round. Rolling to the next round replaces these, not the attributes.
    public var windowStart: Date
    public var windowEnd: Date
    public var priceToBeat: Double?
    public var currentPrice: Double?
    public var upChance: Double?
    /// Confirmed settlement of the current round.
    public var settlement: UpDownDirection?
    /// Confirmed result of the round before this one, shown after an automatic roll.
    public var previousResult: UpDownDirection?
    /// Spot prices sampled evenly from `windowStart` to the state's `updatedAt`, oldest first.
    public var priceSamples: [Double]
    /// The user's held direction; nil follows whichever side is ahead.
    public var focus: UpDownDirection?

    public static let maxPriceSamples = 48

    public init(windowStart: Date, windowEnd: Date, priceToBeat: Double?, currentPrice: Double?, upChance: Double?,
                settlement: UpDownDirection?, previousResult: UpDownDirection?, priceSamples: [Double],
                focus: UpDownDirection?) {
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.priceToBeat = priceToBeat
        self.currentPrice = currentPrice
        self.upChance = upChance
        self.settlement = settlement
        self.previousResult = previousResult
        self.priceSamples = Array(priceSamples.suffix(Self.maxPriceSamples))
        self.focus = focus
    }

    public var downChance: Double? { upChance.map { 1 - $0 } }
}

public struct EventOutcomeLine: Codable, Hashable, Sendable {
    /// CLOB token or market identity of this line.
    public let id: String
    public var label: String
    public var chance: Double?
    /// Chance when tracking began.
    public var baseline: Double?
    public var isFocus: Bool

    public init(id: String, label: String, chance: Double?, baseline: Double?, isFocus: Bool) {
        self.id = id
        self.label = label
        self.chance = chance
        self.baseline = baseline
        self.isFocus = isFocus
    }
}

public struct EventActivityState: Codable, Hashable, Sendable {
    /// At most `maxOutcomes` lines in display order. Binary markets send the Yes line
    /// (or the held side); multi-outcome events send the leaders plus the focus line.
    public var outcomes: [EventOutcomeLine]
    public var endDate: Date?
    /// Label of the confirmed winning outcome.
    public var winnerLabel: String?
    /// Focus-outcome chances sampled evenly since tracking began, oldest first.
    public var history: [Double]
    /// Alternates between leading (`false`) and trailing (`true`) alignment so long event
    /// titles smoothly glide left and right on each live update.
    public var titleScrollEnd: Bool

    public static let maxOutcomes = 4
    public static let maxHistory = 32

    public static func sortedDescending(_ outcomes: [EventOutcomeLine]) -> [EventOutcomeLine] {
        outcomes.sorted { lhs, rhs in
            let lc = lhs.chance.flatMap { $0.isFinite ? $0 : nil } ?? -1
            let rc = rhs.chance.flatMap { $0.isFinite ? $0 : nil } ?? -1
            return lc > rc
        }
    }

    public init(
        outcomes: [EventOutcomeLine],
        endDate: Date?,
        winnerLabel: String?,
        history: [Double],
        titleScrollEnd: Bool = false
    ) {
        self.outcomes = Array(Self.sortedDescending(outcomes).prefix(Self.maxOutcomes))
        self.endDate = endDate
        self.winnerLabel = winnerLabel
        self.history = Array(history.suffix(Self.maxHistory))
        self.titleScrollEnd = titleScrollEnd
    }

    private enum CodingKeys: String, CodingKey {
        case outcomes, endDate, winnerLabel, history, titleScrollEnd
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedOutcomes = try container.decode([EventOutcomeLine].self, forKey: .outcomes)
        self.outcomes = Array(Self.sortedDescending(decodedOutcomes).prefix(Self.maxOutcomes))
        self.endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
        self.winnerLabel = try container.decodeIfPresent(String.self, forKey: .winnerLabel)
        self.history = Array((try container.decode([Double].self, forKey: .history)).suffix(Self.maxHistory))
        self.titleScrollEnd = try container.decodeIfPresent(Bool.self, forKey: .titleScrollEnd) ?? false
    }

    public var focus: EventOutcomeLine? { outcomes.first(where: \.isFocus) ?? outcomes.first }
}

/// Paper-account position summary. Values come from the local ledger and live quotes.
public struct ActivityPosition: Codable, Hashable, Sendable {
    /// Held side as the user sees it: a team abbreviation, "Up", "Yes" or an outcome name.
    public var sideLabel: String
    public var costUSD: Double
    /// Current value at the live quote; nil while no valid quote exists.
    public var valueUSD: Double?

    public init(sideLabel: String, costUSD: Double, valueUSD: Double?) {
        self.sideLabel = sideLabel
        self.costUSD = costUSD
        self.valueUSD = valueUSD
    }

    public var profitUSD: Double? { valueUSD.map { $0 - costUSD } }
}
