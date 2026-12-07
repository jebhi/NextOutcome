import SwiftUI
import MarketsDomain
import DesignSystem

/// Routes each feed event to its compact row presentation.
public struct HomeCard: View {
    /// The event to render.
    private let event: Event
    /// The chosen card variant (from `kindOverride` or classification).
    private let kind: HomeCardKind
    /// Forwarded to `GameCard` for the `.game` case; see `GameCard.onTeamTap`.
    private let onTeamTap: ((TeamProfileTarget) -> Void)?
    /// Forwarded to `GameCard` for the `.game` case; see `GameCard.leagueSlug`.
    private let leagueSlug: String?
    /// Forwarded to `GameCard` for the `.game` case; see `GameCard.result`.
    private let result: GameResult?

    /// Creates the card.
    /// - Parameters:
    ///   - event: The event to display.
    ///   - kindOverride: Force a specific variant (e.g. `.hero` for a feed slot); otherwise
    ///     the kind is derived from the event via `HomeCardKind.classify`.
    ///   - result: The live/final score for this event, when loaded. `nil` (the default)
    ///     renders the card as not-yet-started — correct for feeds that don't load scores.
    ///   - onTeamTap: Forwarded to `GameCard` when this event renders as `.game`; `nil`
    ///     (the default) leaves team logos non-interactive.
    ///   - leagueSlug: Forwarded to `GameCard` when this event renders as `.game`.
    public init(
        event: Event,
        kindOverride: HomeCardKind? = nil,
        result: GameResult? = nil,
        onTeamTap: ((TeamProfileTarget) -> Void)? = nil,
        leagueSlug: String? = nil
    ) {
        self.event = event
        self.kind = kindOverride ?? (EventSportsIdentity.isMatch(event) ? .game : HomeCardKind.classify(event))
        self.result = result
        self.onTeamTap = onTeamTap
        self.leagueSlug = leagueSlug
    }

    public var body: some View {
        if kind == .liveUpDown {
            EventMarketFeedRow(event: event, isUpDown: true)
        } else if kind == .game {
            if EsportsCatalog.isEsportsMatch(event) {
                EsportsMatchCard(event: event, result: result, league: nil)
            } else {
                GameCard(event: event, result: result, moneylines: event.markets,
                         onTeamTap: onTeamTap, leagueSlug: leagueSlug)
            }
        } else {
            EventMarketFeedRow(event: event)
        }
    }

}

#if DEBUG
private func _sampleEvent(title: String, markets: [Market], tags: [String], image: Bool = false) -> Event {
    Event(id: title, title: title, slug: title, markets: markets, volume: 4_000_000_000,
          imageURL: image ? URL(string: "https://example.com/x.png") : nil,
          tags: tags.map { Tag(id: $0, label: $0, slug: $0.lowercased()) })
}
private func _mkt(_ q: String, _ outs: [(String, Double)]) -> Market {
    Market(id: q, question: q, slug: q,
           outcomes: outs.map { Outcome(id: $0.0, title: $0.0, price: Decimal($0.1)) },
           volume: 0, liquidity: 0, endDate: nil, isResolved: false, imageURL: nil)
}

#Preview("Home cards") {
    ScrollView {
        VStack(spacing: 12) {
            HomeCard(event: _sampleEvent(title: "World Cup Winner",
                markets: [_mkt("France", [("Yes", 0.33), ("No", 0.67)]),
                          _mkt("Argentina", [("Yes", 0.19), ("No", 0.81)])], tags: ["Soccer"]))
            HomeCard(event: _sampleEvent(title: "BTC Up or Down 5m",
                markets: [_mkt("BTC", [("Up", 0.51), ("Down", 0.49)])], tags: ["Crypto"]))
            HomeCard(event: _sampleEvent(title: "Claude Fable 5 restored?",
                markets: [_mkt("Q", [("Yes", 0.98), ("No", 0.02)])], tags: ["Breaking"], image: true))
        }.padding()
    }
    .background(DSColor.background)
}
#endif
