//
//  GameCard.swift
//  NextOutcome
//
//  Created by Sok Pich on 04/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem
import LiveStatsDomain
import LiveStatsPresentation

enum SportsFeedLayout {
    // A 44 pt hit target and a 3 pt gap match the reference's 47 pt team-row pitch.
    static let rowGap: CGFloat = 3
    static let contentInset: CGFloat = 4
}

/// Schedule card for one game: status/volume row, two team rows (score when live/final),
/// and the moneyline prices. Soccer moneylines are sibling binary markets — one per team
/// plus a draw, labelled via `groupItemTitle`, priced by their Yes side. Team names/logos
/// come from `/events/results` when available, falling back to the market labels.
struct GameCard: View {
    /// The game event.
    private let sourceEvent: Event
    @State private var liveQuotes: [String: Decimal] = [:]
    @State private var directoryTeams: [GameTeam] = []
    @State private var liveMatch: MatchState?
    @Environment(\.sportsTeamDirectory) private var teamDirectory
    @Environment(\.sportsStreamer) private var sportsStreamer
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.isLowDataMode) private var isLowDataMode
    @Environment(\.previewPurchase) private var purchase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var event: Event { sourceEvent.repriced(liveQuotes).withGameResult(result) }
    private var watchedMarkets: [Market] { primaryMoneylines + (showSpreadsAndTotals ? sourceEvent.markets.filter { ["spreads", "totals"].contains($0.sportsMarketType ?? "") } : []) }
    /// The live/final result, if loaded.
    private let suppliedResult: GameResult?
    private var seed: GameResult? { suppliedResult ?? sourceEvent.initialResult }
    private var result: GameResult? {
        guard let liveMatch, liveMatch.gameID == sourceEvent.gameID else { return seed }
        return SportsMatchSnapshot.result(eventID: sourceEvent.id, seed: seed, live: liveMatch)
    }
    private var scoreGameID: String? {
        guard !isLowDataMode, scenePhase == .active, isHomeFeedActive, !sourceEvent.isEnded, seed?.ended != true else { return nil }
        // SportsSocket broadcasts every live game globally; only attach for matches already
        // in play or kicking off within 15 minutes instead of scheduled future fixtures.
        let isLiveOrImminent = seed?.live == true
            || sourceEvent.isLive
            || (sourceEvent.gameStartTime.map { $0 <= Date().addingTimeInterval(15 * 60) } ?? false)
        guard isLiveOrImminent else { return nil }
        return sourceEvent.gameID
    }
    /// The game's moneyline markets (one per team plus a draw).
    private let sourceMoneylines: [Market]
    private var primaryMoneylines: [Market] {
        let tagged = sourceMoneylines.filter { $0.sportsMarketType?.lowercased() == "moneyline" }
        return Array((tagged.isEmpty ? sourceMoneylines.filter { $0.sportsMarketType == nil } : tagged).prefix(3))
    }
    private var moneylines: [Market] { primaryMoneylines.map { $0.repriced(liveQuotes) } }
    /// Fired when a team's logo/name is tapped, with a lightweight profile target
    /// built from whichever team data is available (the loaded `GameResult`'s
    /// `GameTeam` when live scores are wired up, else the moneyline market's own
    /// name/image). `nil` (the default) makes the team label open the event.
    let onTeamTap: ((TeamProfileTarget) -> Void)?
    /// The Gamma `/teams` league slug (e.g. "ufc", "mlb", "fifwc") used to enrich
    /// the tapped team's profile with its record. `nil` skips that lookup.
    let leagueSlug: String?
    private let fillsCard: Bool
    private var isCompactEsports: Bool { fillsCard && EsportsCatalog.isEsportsMatch(sourceEvent) }
    private var headerTitle: String {
        guard isCompactEsports, let title = EsportsCatalog.matchTitle(from: event.title) else { return event.title }
        return "\(title.homeTeam) vs \(title.awayTeam)"
    }
    /// The Sports hub's chosen odds display format (defaults to `.price` outside the hub).
    @Environment(\.oddsFormat) private var oddsFormat
    /// Whether to also show spread/total markets (Sports hub only).
    @Environment(\.showSpreadsAndTotals) private var showSpreadsAndTotals

    init(event: Event, result: GameResult? = nil, moneylines: [Market], onTeamTap: ((TeamProfileTarget) -> Void)? = nil,
         leagueSlug: String? = nil, fillsCard: Bool = false) {
        self.sourceEvent = event
        self.suppliedResult = result
        self.sourceMoneylines = moneylines
        self.onTeamTap = onTeamTap
        self.leagueSlug = leagueSlug
        self.fillsCard = fillsCard
    }

    var body: some View {
        Group {
            if fillsCard {
                featuredContent
            } else {
                feedContent
            }
        }
        .livePrices(markets: watchedMarkets, prices: $liveQuotes)
        .task(id: scoreGameID) {
            guard let scoreGameID, let sportsStreamer else { return }
            do {
                for try await snapshot in sportsStreamer.states(gameID: scoreGameID) {
                    guard !Task.isCancelled else { return }
                    liveMatch = snapshot
                    if snapshot.ended { return }
                }
            } catch { /* Keep the last available official result. */ }
        }
        .task(id: "\(sourceEvent.id)-\(leagueSlug ?? "")") {
            directoryTeams = (try? await teamDirectory?.teams(for: sourceEvent, league: leagueSlug)) ?? []
        }
    }

    private var feedContent: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            HostedNavigationLink(value: event) {
                VStack(alignment: .leading, spacing: 4) {
                    EventNameMarquee(title: event.title, font: .headline)
                    statusRow
                    if let score = standaloneScore {
                        Text(score).font(.caption.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("home.event.\(sourceEvent.id)")

            priceRow

            if showSpreadsAndTotals { spreadsAndTotalsSection }
        }
        .padding(.horizontal, SportsFeedLayout.contentInset)
        .padding(.vertical, DSLayout.margin)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func feedTeamRow(market: Market, outcome: Outcome, title: String) -> some View {
        let draw = isDraw(market)
        let team = draw ? nil : team(named: title)
        let resultTeam = draw ? nil : scoreboardTeam(label: title, team: team)
        let nbaName = fillsCard && resolvedLeague?.lowercased() == "nba"
            ? (team?.abbreviation ?? resultTeam?.abbreviation).flatMap { Self.nbaNames[$0.uppercased()] } : nil
        let name = draw ? "Draw" : nbaName ?? team?.name ?? resultTeam?.name ?? title
        let logo = team?.logoURL ?? resultTeam?.logoURL ?? (market.yesOutcome == nil ? nil : market.imageURL)
        let colorHex = team?.colorHex ?? resultTeam?.colorHex
        let color = draw ? DSColor.textSecondary : MarketQuoteColor.color(market: market, outcome: outcome, teamColorHex: colorHex)
        let row = EventQuotePreviewRow(market: market, outcome: outcome)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSLayout.spacingSmall))
            : AnyLayout(HStackLayout(spacing: DSLayout.spacing))
        let label = HStack(spacing: DSLayout.spacingMedium) {
            CachedRemoteImage(url: draw ? nil : logo, maxPointSize: fillsCard ? 26 : 28) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: draw ? "equal" : "sportscourt")
                    .foregroundStyle(DSColor.textSecondary)
            }
            .frame(width: fillsCard ? 26 : 28, height: fillsCard ? 26 : 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.subheadline.bold()).foregroundStyle(DSColor.textPrimary)
                    .lineLimit(fillsCard || dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                PreviewProbabilityBar(fraction: row.quote.probability, color: color, height: 2)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        return layout {
            if let onTeamTap, !draw {
                Button {
                    onTeamTap(TeamProfileTarget(name: name, logoURL: logo, colorHex: colorHex, league: leagueSlug))
                } label: { label }
            } else {
                HostedNavigationLink(value: event) { label }
            }

            SportsProbabilityQuote(price: outcome.price, color: color, score: isCompactEsports ? nil : score(for: resultTeam),
                                   format: oddsFormat, usesTeamFill: true, showsOdds: false,
                                   onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                .accessibilityIdentifier("preview.buy.game.\(outcome.id)")
        }
        .frame(minHeight: 44)
        .buttonStyle(.plain)
    }

    private func score(for team: GameTeam?) -> Int? {
        guard isLive || isEnded, let team else { return nil }
        switch team.ordering {
        case "home": return result?.homeScore
        case "away": return result?.awayScore
        default: return nil
        }
    }

    private var featuredContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HostedNavigationLink(value: event) {
                VStack(alignment: .leading, spacing: 5) {
                    EventNameMarquee(title: headerTitle, font: .headline)
                    statusRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            priceRow
            if showSpreadsAndTotals { spreadsAndTotalsSection }
            featuredFooter
        }
        .padding(isCompactEsports ? 14 : 16)
        .background {
            SportsCardAmbient(eventID: event.id, colors: cardTeamColors)
                .clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }

    @ViewBuilder private var featuredFooter: some View {
        if event.isNew || event.commentCount != nil {
            HStack(spacing: 6) {
                if event.isNew {
                    Image("ShellAssets/CombosPlus", bundle: .main).renderingMode(.template)
                        .resizable().scaledToFit().frame(width: 20, height: 20)
                        .foregroundStyle(LinearGradient(colors: [.indigo, .purple], startPoint: .leading, endPoint: .trailing))
                        .accessibilityHidden(true)
                    Text("New")
                }
                Spacer(minLength: 4)
                if let count = event.commentCount {
                    HStack(spacing: 4) {
                        Text(count.formatted(.number.notation(.compactName))).monospacedDigit()
                        Image(systemName: "bubble.left.and.bubble.right.fill").accessibilityHidden(true)
                    }
                    .accessibilityLabel("\(count.formatted()) comments")
                }
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
        }
    }

    // MARK: moneyline structure

    /// Whether a moneyline market is the "Draw" outcome.
    private func isDraw(_ market: Market) -> Bool {
        let label = market.groupItemTitle?.lowercased() ?? ""
        return label.hasPrefix("draw") || label == "tie"
    }

    /// The draw market, if present.
    private var drawMarket: Market? { moneylines.first(where: isDraw) }

    /// Team markets ordered home-first when results tell us the ordering.
    private var teamMarkets: [Market] {
        let teams = moneylines.filter { !isDraw($0) }
        guard let homeName = result?.homeTeam?.name,
              let homeIndex = teams.firstIndex(where: { $0.groupItemTitle?.caseInsensitiveCompare(homeName) == .orderedSame }),
              homeIndex != 0
        else { return teams }
        var reordered = teams
        reordered.swapAt(0, homeIndex)
        return reordered
    }

    // MARK: status

    /// Whether the game is in play. Prefers the loaded `GameResult`, falling back to the
    /// event's own Gamma flags — the Home feed never loads `/events/results`, so without the
    /// fallback every fixture there renders as if it hadn't started.
    private var isLive: Bool { !isEnded && (result?.live ?? sourceEvent.isLive) }

    /// Whether the game has finished, with the same `GameResult`-then-event fallback as `isLive`.
    private var isEnded: Bool { result?.ended ?? sourceEvent.isEnded }

    /// Live/final/kickoff status and league.
    private var statusRow: some View {
        HStack(spacing: DSLayout.spacingSmall) {
            if isLive {
                Circle().fill(DSColor.negative).frame(width: 6, height: 6)
                Text(isCompactEsports ? "LIVE" : liveStatusText)
                    .font(DSFont.caption.bold())
                    .foregroundStyle(DSColor.negative)
            } else if isEnded {
                Text(LocalizedStringKey(isCompactEsports ? "Final" : gameStatus ?? "Final"))
                    .font(DSFont.caption.bold())
                    .foregroundStyle(DSColor.textSecondary)
            } else if !isCompactEsports, let gameStatus {
                Text(LocalizedStringKey(gameStatus)).font(DSFont.caption.bold()).foregroundStyle(DSColor.textSecondary)
            } else if let kickoff = event.gameStartTime {
                Text(kickoff, format: .dateTime.hour().minute())
                    .font(DSFont.caption.bold())
                    .foregroundStyle(DSColor.textSecondary)
            }
            if let league = resolvedLeague {
                if hasStatus { Text("·").foregroundStyle(DSColor.textSecondary) }
                Text(league.uppercased()).font(DSFont.caption.weight(.medium)).foregroundStyle(DSColor.textSecondary)
            }
            if !fillsCard, let sportName {
                if hasStatus || resolvedLeague != nil { Text("·").foregroundStyle(DSColor.textSecondary) }
                Text(LocalizedStringKey(sportName)).font(DSFont.caption.weight(.medium))
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .lineLimit(1)
    }

    private var resolvedLeague: String? {
        leagueSlug ?? liveMatch?.league ?? result?.teams.compactMap(\.league).first ?? directoryTeams.first?.league
    }

    private var hasStatus: Bool {
        isLive || isEnded || gameStatus != nil || event.gameStartTime != nil
    }

    private var sportName: String? {
        guard let groupID = SportGroupCatalog.groupTagID(forTagIDs: event.tags.map(\.id),
                                                        slug: resolvedLeague?.lowercased() ?? "") else { return nil }
        return SportGroupCatalog.presentation(forGroupTagID: groupID).name
    }

    /// The live status text, combining period and elapsed time when available.
    private var liveStatusText: String {
        if fillsCard, let period = result?.period, !period.isEmpty { return period }
        let parts = [result?.period, result?.elapsed].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? gameStatus ?? "Live" : parts.joined(separator: " · ")
    }

    private var gameStatus: String? {
        liveMatch?.displayStatus ?? SportsMatchSnapshot.initial(seed, gameID: sourceEvent.gameID ?? sourceEvent.id)?.displayStatus
    }

    /// Some markets abbreviate the competitors differently or have no moneyline at all.
    /// Keep the official scoreboard visible even when a score cannot be attached to an odds row.
    private var standaloneScore: String? {
        guard isLive || isEnded, let result, let score = result.score, !score.isEmpty else { return nil }
        let labels: [String]
        if moneylines.count == 1, let market = moneylines.first, market.yesOutcome == nil {
            labels = market.outcomes.map(\.title)
        } else {
            labels = teamMarkets.map { $0.groupItemTitle ?? $0.question }
        }
        let sides = Set(labels.compactMap { scoreboardTeam(label: $0, team: team(named: $0))?.ordering })
        if let home = result.homeScore, let away = result.awayScore {
            if sides.contains("home"), sides.contains("away") { return nil }
            if let homeTeam = result.homeTeam, let awayTeam = result.awayTeam {
                return "\(homeTeam.name) \(home)–\(away) \(awayTeam.name)"
            }
        }
        return score
    }

    // MARK: teams

    // Gamma's NBA catalogue uses nicknames for both name and alias.
    private static let nbaNames = [
        "ATL": "Atlanta Hawks", "BKN": "Brooklyn Nets", "BOS": "Boston Celtics",
        "CHA": "Charlotte Hornets", "CHI": "Chicago Bulls", "CLE": "Cleveland Cavaliers",
        "DAL": "Dallas Mavericks", "DEN": "Denver Nuggets", "DET": "Detroit Pistons",
        "GSW": "Golden State Warriors", "HOU": "Houston Rockets", "IND": "Indiana Pacers",
        "LAC": "Los Angeles Clippers", "LAL": "Los Angeles Lakers", "MEM": "Memphis Grizzlies",
        "MIA": "Miami Heat", "MIL": "Milwaukee Bucks", "MIN": "Minnesota Timberwolves",
        "NOP": "New Orleans Pelicans", "NYK": "New York Knicks", "OKC": "Oklahoma City Thunder",
        "ORL": "Orlando Magic", "PHI": "Philadelphia 76ers", "PHX": "Phoenix Suns",
        "POR": "Portland Trail Blazers", "SAC": "Sacramento Kings", "SAS": "San Antonio Spurs",
        "TOR": "Toronto Raptors", "UTA": "Utah Jazz", "WAS": "Washington Wizards"
    ]

    private var cardTeamColors: SportsCardColors {
        let markets = teamMarkets
        let labels = markets.count == 1 && markets.first?.yesOutcome == nil
            ? markets.first?.outcomes.map(\.title) ?? []
            : markets.map { $0.groupItemTitle ?? $0.question }
        let teams = labels.count >= 2 ? labels : (result?.teams.map(\.name) ?? [])
        let leading = teams.first.flatMap { Color(hexString: team(named: $0)?.colorHex) }
        let trailing = teams.dropFirst().first.flatMap { Color(hexString: team(named: $0)?.colorHex) }
        return SportsCardColors(leading: leading, trailing: trailing)
    }

    // MARK: prices

    /// The moneyline price buttons, ordered home · draw · away.
    @ViewBuilder
    private var priceRow: some View {
        if moneylines.count == 1, let market = moneylines.first, let sides = market.binaryOutcomes, market.yesOutcome == nil {
            VStack(spacing: SportsFeedLayout.rowGap) {
                ForEach([sides.first, sides.second]) { outcome in
                    feedTeamRow(market: market, outcome: outcome, title: outcome.title)
                }
            }
        } else {
            VStack(spacing: SportsFeedLayout.rowGap) {
                ForEach(teamMarkets + (fillsCard ? [] : [drawMarket].compactMap { $0 })) { market in
                    if let outcome = market.primaryOutcome {
                        feedTeamRow(market: market, outcome: outcome, title: market.groupItemTitle ?? market.question)
                    }
                }
            }
        }
    }

    // MARK: spreads & totals (Sports hub's "Show Spreads + Totals" toggle)

    /// One compact row per spread/total market: its sub-label plus a price button per
    /// outcome, formatted in the hub's chosen odds format.
    private var spreadsAndTotalsSection: some View {
        let groups = MarketGroupClassifier.groups(for: event.markets)
            .filter { $0.group == .spreads || $0.group == .totals }
        return Group {
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
                    ForEach(groups, id: \.group) { group in
                        ForEach(group.markets) { market in
                            spreadOrTotalRow(market)
                        }
                    }
                }
            }
        }
    }

    /// "Argentina -2.5" + a price button per outcome (Yes/No), in the hub's odds format.
    private func spreadOrTotalRow(_ market: Market) -> some View {
        MarketFeedRow(showsSeparator: false) {
            HostedNavigationLink(value: MarketNavigationTarget(market: market, eventID: event.id, sportsEvent: event)) {
                Text(market.groupItemTitle ?? market.question)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
                    .lineLimit(1)
            }.buttonStyle(.plain)
        } trailing: {
            ForEach(market.outcomes) { outcome in
                let row = EventQuotePreviewRow(market: market, outcome: outcome)
                SportsProbabilityQuote(price: outcome.price, color: MarketQuoteColor.color(market: market, outcome: outcome),
                                       format: oddsFormat, onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                    .accessibilityIdentifier("preview.buy.game.\(outcome.id)")
            }
        }
    }

    private func scoreboardTeam(label: String, team: GameTeam?) -> GameTeam? {
        guard let teams = result?.teams else { return nil }
        if let id = team?.id, let match = SportsTeamMatcher.match(label: label, id: id, teams: teams) { return match }
        return SportsTeamMatcher.match(label: label, teams: teams)
    }

    private func team(named label: String) -> GameTeam? {
        if let supplied = SportsTeamMatcher.match(label: label, teams: result?.teams ?? []) {
            let effectiveLeague = supplied.league ?? leagueSlug
            let reference = SportsTeamMatcher.match(
                label: supplied.abbreviation ?? supplied.name,
                id: supplied.id,
                league: effectiveLeague,
                teams: directoryTeams
            ) ?? SportsTeamMatcher.match(
                label: supplied.name,
                league: effectiveLeague,
                teams: directoryTeams
            )
            guard let reference else { return supplied }
            if supplied.logoURL == nil || supplied.colorHex == nil || supplied.abbreviation == nil {
                return GameTeam(
                    name: supplied.name.isEmpty ? reference.name : supplied.name,
                    abbreviation: supplied.abbreviation ?? reference.abbreviation,
                    logoURL: supplied.logoURL ?? reference.logoURL,
                    colorHex: supplied.colorHex ?? reference.colorHex,
                    ordering: supplied.ordering,
                    record: supplied.record ?? reference.record,
                    id: supplied.id ?? reference.id,
                    league: supplied.league ?? reference.league,
                    alias: supplied.alias ?? reference.alias
                )
            }
            return supplied
        }
        return SportsTeamMatcher.match(label: label, league: leagueSlug, teams: directoryTeams)
    }
}

struct SportsProbabilityQuote: View {
    let price: Decimal?
    let color: Color
    var score: Int? = nil
    var format: OddsFormat = .price
    var usesTeamFill = false
    var showsOdds = true
    var fitsAvailableWidth = false
    var onSelect: (() -> Void)?
    @Environment(\.self) private var environment

    var body: some View {
        Group {
            if fitsAvailableWidth {
                ViewThatFits(in: .horizontal) {
                    horizontalQuote
                    VStack(alignment: .trailing, spacing: 4) {
                        quoteAnnotation
                        probabilityKey
                    }
                }
            } else {
                horizontalQuote.fixedSize(horizontal: true, vertical: false)
            }
        }
        .monospacedDigit().foregroundStyle(DSColor.textPrimary)
    }

    private var horizontalQuote: some View {
        HStack(spacing: 8) {
            quoteAnnotation
            probabilityKey
        }
    }

    @ViewBuilder private var quoteAnnotation: some View {
        if let score {
            Text(score, format: .number).font(.subheadline.bold())
                .padding(.horizontal, 6).frame(minWidth: 28, minHeight: 27)
                .background(DSColor.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(DSColor.separator, lineWidth: 0.5) }
                .accessibilityLabel("Score \(score)")
        } else if showsOdds {
            Text(verbatim: Self.odds(price: price, format: format)).font(.caption.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
        }
    }

    private var probabilityKey: some View {
        ProbabilityButton(price: price, color: usesTeamFill ? nil : color,
                          solidColor: usesTeamFill ? teamFaceColor : nil, showsMultiplier: false,
                          displaysPlainPercentage: true, showsBorder: false, action: onSelect)
    }

    private var teamFaceColor: Color {
        let rgb = color.resolve(in: environment)
        let red = Double(rgb.linearRed)
        let green = Double(rgb.linearGreen)
        let blue = Double(rgb.linearBlue)
        let peak = max(red, green, blue)
        let spread = peak - min(red, green, blue)
        let saturation = spread > 0 ? min(1.45, peak / spread) : 1
        let richRed = peak + (red - peak) * saturation
        let richGreen = peak + (green - peak) * saturation
        let richBlue = peak + (blue - peak) * saturation
        let luminance = richRed * 0.2126 + richGreen * 0.7152 + richBlue * 0.0722
        let maximumLuminance = 1.05 / 4.5 - 0.05
        // Dim bright team colors just enough for the white probability label.
        let brightness = luminance > maximumLuminance ? maximumLuminance / luminance : 1
        return Color(.sRGBLinear, red: richRed * brightness, green: richGreen * brightness, blue: richBlue * brightness)
    }

    static func odds(price: Decimal?, format: OddsFormat) -> String {
        let quote = PredictionProbabilityQuote(price: price)
        guard let price, quote.probability != nil else { return "—" }
        switch format {
        case .price, .percentage, .decimal: return quote.multiplierText
        default: return price > 0 && price < 1 ? format.format(price) : "—"
        }
    }
}

#if DEBUG
#Preview("Scheduled · Live") {
    func moneyline(_ id: String, team: String, yes: Decimal) -> Market {
        Market(
            id: id, question: team, slug: id,
            outcomes: [Outcome(id: "\(id)-y", title: "Yes", price: yes),
                       Outcome(id: "\(id)-n", title: "No", price: 1 - yes)],
            volume: 0, liquidity: 0, endDate: nil, isResolved: false,
            imageURL: nil, sportsMarketType: "moneyline", groupItemTitle: team
        )
    }
    let markets = [
        moneyline("m1", team: "Colombia", yes: 0.87),
        moneyline("m2", team: "Draw (Colombia vs. Ghana)", yes: 0.12),
        moneyline("m3", team: "Ghana", yes: 0.025),
    ]
    let event = Event(
        id: "e1", title: "Colombia vs. Ghana", slug: "col-gha", markets: markets,
        volume: 23_430_000, imageURL: nil, gameStartTime: .now.addingTimeInterval(7200)
    )
    let live = GameResult(
        eventID: "e1", score: "1-0", elapsed: "66", period: "2H", live: true, ended: false,
        teams: [
            GameTeam(name: "Colombia", abbreviation: "COL", logoURL: nil, colorHex: nil, ordering: "home"),
            GameTeam(name: "Ghana", abbreviation: "GHA", logoURL: nil, colorHex: nil, ordering: "away"),
        ]
    )
    return VStack(spacing: 12) {
        GameCard(event: event, result: nil, moneylines: markets)
        GameCard(event: event, result: live, moneylines: markets)
    }
    .padding()
    .background(DSColor.background)
}
#endif
