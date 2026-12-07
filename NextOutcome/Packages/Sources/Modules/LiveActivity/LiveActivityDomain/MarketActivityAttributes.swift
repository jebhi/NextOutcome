import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Fixed identity of one tracked market, shared by the app and the widget extension.
///
/// ActivityKit freezes attributes for the life of an activity. Anything that can move
/// while tracking — scores, quotes, the current five-minute round — lives in
/// `MarketActivityState` instead.
public struct MarketActivityAttributes: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case sports
        /// Recurring crypto Up/Down rounds (5 min, 15 min, …).
        case upDown
        /// Any other prediction market: binary Yes/No or a multi-outcome event.
        case event
    }

    public let kind: Kind
    /// One activity per tracking target; the controller de-duplicates on this key.
    public let trackingID: String
    public let eventID: String
    public let eventSlug: String
    public let title: String
    public let language: ActivityLanguage
    public let sports: SportsAttributes?
    public let upDown: UpDownAttributes?
    public let event: EventAttributes?

    public init(kind: Kind, trackingID: String, eventID: String, eventSlug: String, title: String,
                language: ActivityLanguage, sports: SportsAttributes? = nil, upDown: UpDownAttributes? = nil,
                event: EventAttributes? = nil) {
        self.kind = kind
        self.trackingID = trackingID
        self.eventID = eventID
        self.eventSlug = eventSlug
        self.title = title
        self.language = language
        self.sports = sports
        self.upDown = upDown
        self.event = event
    }
}

/// Participants keep the feed's home/away identity; display order is the caller's choice.
public struct SportsAttributes: Codable, Hashable, Sendable {
    public struct Team: Codable, Hashable, Sendable {
        public let abbreviation: String
        public let name: String
        /// Six-digit brand colour from the sports feed, when it provides one.
        public let colorHex: String?
        /// Compact downscaled transparent logo thumbnail (HEIC/PNG, <= 900 bytes) for
        /// offline rendering inside the WidgetKit extension without network access.
        public let logoData: Data?

        public init(abbreviation: String, name: String, colorHex: String?, logoData: Data? = nil) {
            self.abbreviation = abbreviation
            self.name = name
            self.colorHex = colorHex
            self.logoData = logoData
        }
    }

    public let home: Team
    public let away: Team
    /// Display order follows the event title; false puts the away side on the left.
    public let homeOnLeft: Bool
    /// Short league label such as "NBA" or "EPL"; nil when the event has none.
    public let league: String?
    /// Three-way moneylines (soccer) carry a draw probability.
    public let hasDraw: Bool
    public let isEsports: Bool

    public init(home: Team, away: Team, homeOnLeft: Bool, league: String?, hasDraw: Bool, isEsports: Bool) {
        self.home = home
        self.away = away
        self.homeOnLeft = homeOnLeft
        self.league = league
        self.hasDraw = hasDraw
        self.isEsports = isEsports
    }

    public var leftSide: ActivitySide { homeOnLeft ? .home : .away }
    public var rightSide: ActivitySide { homeOnLeft ? .away : .home }

    /// Team for `.home` / `.away`; nil for `.draw`.
    public func team(_ side: ActivitySide) -> Team? {
        switch side {
        case .home: home
        case .away: away
        case .draw: nil
        }
    }
}

public struct EventAttributes: Codable, Hashable, Sendable {
    /// Multi-outcome events (several markets under one event) list leaders; binary
    /// markets show one Yes/No line.
    public let isMultiOutcome: Bool
    /// When tracking began; the baseline chances in the state were read at this time.
    public let trackedSince: Date

    public init(isMultiOutcome: Bool, trackedSince: Date) {
        self.isMultiOutcome = isMultiOutcome
        self.trackedSince = trackedSince
    }
}

public struct UpDownAttributes: Codable, Hashable, Sendable {
    /// Ticker shown to the user, e.g. "BTC".
    public let symbol: String
    /// Round length in seconds (300 for the five-minute series).
    public let cadenceSeconds: Int

    public init(symbol: String, cadenceSeconds: Int) {
        self.symbol = symbol
        self.cadenceSeconds = cadenceSeconds
    }
}

#if canImport(ActivityKit)
extension MarketActivityAttributes: ActivityAttributes {
    public typealias ContentState = MarketActivityState
}
#endif
