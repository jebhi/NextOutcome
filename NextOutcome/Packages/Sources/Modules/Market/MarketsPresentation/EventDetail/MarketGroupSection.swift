import SwiftUI
import MarketsDomain
import DesignSystem

/// A titled section of an event's markets, grouped per `MarketGroupClassifier`
/// (Moneyline, Spreads, Totals, …). Each row shows the outcome label, its chance %,
/// and two `PriceButton`s. Tapping a price button fires `onSelect`; tapping the rest
/// of the row pushes `MarketDetailView` via `HostedNavigationLink(value: market)`.
public struct MarketGroupSection: View {
    /// The group (section) this represents (e.g. Moneyline).
    private let group: MarketGroup
    /// The markets belonging to the group.
    private let markets: [Market]
    /// The parent event id, threaded into navigation targets.
    private let eventID: String
    private let event: Event?
    @State private var directoryTeams: [GameTeam] = []
    @Environment(\.sportsTeamDirectory) private var teamDirectory
    private var representsCandidates: Bool { markets.count > 1 || (event?.markets.count ?? 0) > 1 }
    /// Called when a price button is tapped, with the market and chosen side.
    private let onSelect: (Market, Side) -> Void
    /// Resolved (eliminated) outcomes are collapsed behind a toggle to keep the tradeable
    /// list clean — matching the live site's "Hide resolved" section.
    @State private var showResolved = false
    @State private var selection = MarketLineSelection()
    @State private var isExpanded = true
    @State private var collapsedSubgroups: Set<String> = []
    @State private var expandedRows: Set<String> = []
    private let onMarketSelection: (Market) -> Void

    /// Creates the section.
    /// - Parameters:
    ///   - group: The market group.
    ///   - markets: The group's markets.
    ///   - eventID: The parent event id.
    ///   - onSelect: Callback for a price-button tap. Defaults to a no-op.
    public init(group: MarketGroup, markets: [Market], eventID: String, event: Event? = nil,
                showResolvedInitially: Bool = false, onMarketSelection: @escaping (Market) -> Void = { _ in },
                onSelect: @escaping (Market, Side) -> Void = { _, _ in }) {
        self.group = group
        self.markets = markets
        self.eventID = eventID
        self.event = event
        self.onSelect = onSelect
        self.onMarketSelection = onMarketSelection
        self._showResolved = State(initialValue: showResolvedInitially)
    }

    /// Settled outcomes (eliminated teams etc.) — hidden until the user expands them.
    private var resolvedMarkets: [Market] { markets.filter { $0.isResolved && sportsSides($0) == nil } }
    /// Still-tradeable outcomes (shown with Buy buttons). A country that already appears in
    /// the resolved list is excluded here so it doesn't show twice (some events carry both a
    /// closed and a stale open market for the same outcome).
    private var activeMarkets: [Market] {
        let resolvedKeys = Set(resolvedMarkets.map(outcomeKey))
        // `isActive` drops undetermined placeholder slots (e.g. "Team AG") that carry no
        // prices and aren't tradeable yet — matching what the live site lists.
        return markets.filter { market in
            if market.isResolved { return sportsSides(market) != nil }
            return market.isActive && (sportsSides(market) != nil || !resolvedKeys.contains(outcomeKey(market)))
        }
    }

    /// Identity used to de-duplicate the same outcome across the active/resolved buckets.
    private func outcomeKey(_ market: Market) -> String {
        (market.groupItemTitle ?? market.question).lowercased()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: Binding(
                get: { isExpanded },
                set: { expanded in
                    guard expanded != isExpanded else { return }
                    if event != nil { AppHaptics.emit(.selection) }
                    isExpanded = expanded
                }
            )) {
                ForEach(subgroups) { subgroup in
                    DisclosureGroup(isExpanded: Binding(
                        get: { !collapsedSubgroups.contains(subgroup.id) },
                        set: { expanded in
                            let wasExpanded = !collapsedSubgroups.contains(subgroup.id)
                            guard expanded != wasExpanded else { return }
                            if event != nil { AppHaptics.emit(.selection) }
                            if expanded { collapsedSubgroups.remove(subgroup.id) }
                            else { collapsedSubgroups.insert(subgroup.id) }
                        }
                    )) {
                        subgroupRows(subgroup)
                    } label: {
                        Text(subgroup.title).font(.subheadline.bold()).foregroundStyle(DSColor.textPrimary)
                    }
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("market.subgroup.\(group.rawValue).\(subgroup.id)")
                }
                if !resolvedMarkets.isEmpty {
                    Divider().overlay(DSColor.separator)
                    resolvedToggle.padding(.vertical, 12)
                    if showResolved {
                        ForEach(resolvedMarkets.filter { !Set(selection.marketIDs.values).contains($0.id) }) { market in
                            resolvedRow(for: market)
                        }
                    }
                }
            } label: {
                Text(LocalizedStringKey(group == .other && markets.allSatisfy { $0.sportsMarketType == nil } ? "Outcomes" : group.title))
                    .font(DSFont.subheadline.bold()).foregroundStyle(DSColor.textPrimary)
            }
            .accessibilityIdentifier("market.family.\(group.rawValue)")
        }
        .onAppear { selection.reconcile(allLineGroups) }
        .onChange(of: markets.map(\.id)) { _, _ in selection.reconcile(allLineGroups) }
        .task(id: eventID) {
            if let event { directoryTeams = (try? await teamDirectory?.teams(for: event)) ?? [] }
        }
    }

    private var allLineGroups: [MarketLineGroup] {
        MarketLineGroup.groups(for: markets.filter { SportsMarketDescriptor(market: $0).hasSelectableLine })
    }
    private var subgroups: [MarketPeriodGroup] {
        let pinned = Set(selection.marketIDs.values)
        return MarketPeriodGroup.groups(for: markets.filter { market in
            (market.isResolved && sportsSides(market) != nil) || pinned.contains(market.id) && market.isResolved
                || activeMarkets.contains { $0.id == market.id }
        })
    }
    private var rowLimit: Int { group == .playerProps ? 6 : 8 }

    @ViewBuilder private func subgroupRows(_ subgroup: MarketPeriodGroup) -> some View {
        let lineGroups = MarketLineGroup.groups(for: subgroup.markets)
        let expanded = showResolved || expandedRows.contains(subgroup.id)
        ForEach(expanded ? lineGroups : Array(lineGroups.prefix(rowLimit))) { lineGroup in
            if let market = selection.market(in: lineGroup) {
                if let title = lineGroup.title {
                    Text(title).font(.subheadline.bold()).foregroundStyle(DSColor.textPrimary).padding(.top, 10)
                }
                if lineGroup.markets.count > 1 {
                    // IDs, not row indices, survive price updates and family/map collapse.
                    Picker("Betting line", selection: Binding(
                        get: { selection.market(in: lineGroup)?.id ?? market.id },
                        set: { id in
                            selection.select(marketID: id, in: lineGroup)
                            if let selected = selection.market(in: lineGroup) { onMarketSelection(selected) }
                        }
                    )) {
                        ForEach(lineGroup.markets) { option in Text(lineTitle(option)).tag(option.id) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("market.line.\(lineGroup.id)")
                    .accessibilityValue(market.id)
                    .padding(.vertical, 8)
                }
                marketRows(market)
                if lineGroup.markets.count > 1 {
                    RulesExpander(eventDescription: nil, marketRules: market.rules.map {
                        [.init(id: market.id, title: market.groupItemTitle ?? market.question, text: $0)]
                    } ?? [], marketContext: MarketContext(market: market))
                    .id(market.id)
                    .accessibilityIdentifier("market.line.rules.\(market.id)")
                    .padding(.vertical, 8)
                }
            }
        }
        if lineGroups.count > rowLimit {
            Button(expanded ? "Show less" : "Show all outcomes (\(lineGroups.count))") {
                if event.map(EventSportsIdentity.isMatch) == true { AppHaptics.emit(.selection) }
                if expanded { expandedRows.remove(subgroup.id) } else { expandedRows.insert(subgroup.id) }
            }.font(.subheadline.weight(.semibold)).padding(.vertical, 12)
        }
    }
    private func lineTitle(_ market: Market) -> String {
        market.line?.formatted(.number.precision(.fractionLength(0...4))) ?? sportsLineTitle(market)
    }

    @ViewBuilder private func marketRows(_ market: Market) -> some View {
        LiveMarketContent(market: market) { live in
            if let sides = sportsSides(live) {
                if group != .moneyline || markets.count > 1 {
                    Text(sportsLineTitle(live)).font(.caption.bold()).foregroundStyle(DSColor.textSecondary).padding(.top, 8)
                }
                row(for: live, outcome: sides.first, title: sides.first.title, side: .yes)
                row(for: live, outcome: sides.second, title: sides.second.title, side: .no)
            } else if event?.markets.count == 1, let sides = live.binaryOutcomes {
                row(for: live, outcome: sides.first, title: sides.first.title, side: .yes)
                Divider().overlay(DSColor.separator)
                row(for: live, outcome: sides.second, title: sides.second.title, side: .no)
            } else {
                row(for: live, outcome: live.primaryOutcome, title: rowTitle(live), side: .yes)
            }
        }
    }

    private func sportsSides(_ market: Market) -> (first: Outcome, second: Outcome)? {
        guard group != .other, market.yesOutcome == nil else { return nil }
        return market.binaryOutcomes
    }

    private func sportsLineTitle(_ market: Market) -> String {
        if let event, market.question.hasPrefix(event.title + ": ") {
            return String(market.question.dropFirst(event.title.count + 2))
        }
        return market.question
    }

    /// The "Show/Hide resolved" toggle row.
    private var resolvedToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showResolved.toggle() }
        } label: {
            HStack(spacing: DSLayout.spacingXSmall) {
                Text(showResolved ? "Hide resolved" : "Show resolved (\(resolvedMarkets.count))")
                    .font(DSFont.subheadline.bold())
                    .foregroundStyle(DSColor.textSecondary)
                Image(systemName: showResolved ? "chevron.up" : "chevron.down")
                    .font(DSFont.caption.bold())
                    .foregroundStyle(DSColor.textSecondary)
                Spacer()
            }
        }
        .buttonStyle(.plain)
    }

    /// A settled outcome: flag + name + volume, and the winning side badged (green ✓ for
    /// a Yes resolution, red ✕ for No). No trade buttons — the market is closed.
    @ViewBuilder
    private func resolvedRow(for market: Market) -> some View {
        MarketFeedRow {
            HostedNavigationLink(value: MarketNavigationTarget(market: market, eventID: eventID, representsCandidate: representsCandidates, teamColorHex: team(for: market)?.colorHex, commentScope: event?.discussionScope)) {
            HStack {
                CardIcon(url: market.imageURL)
                VStack(alignment: .leading, spacing: 2) {
                    Text(rowTitle(market))
                        .font(DSFont.subheadline)
                        .foregroundStyle(DSColor.textPrimary)
                        .lineLimit(1)
                    Text("\(MarketFormatting.compactUSD(market.volume)) Vol.")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                        .rollingNumber(market.volume)
                }
            }
        }.buttonStyle(.plain)
        } trailing: {
            HStack(spacing: 8) {
                ProbabilityReadout(price: market.primaryOutcome?.price,
                    color: market.primaryOutcome.map { quoteColor(market, $0) }, showsMultiplier: false)
                if let winner = resolvedOutcome(market) {
                    Image(systemName: settledNegatively(winner) ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(settledNegatively(winner) ? DSColor.negative : DSColor.positive)
                }
            }
        }
    }

    /// The winning outcome must be confirmed by the market, never by a high quote.
    private func resolvedOutcome(_ market: Market) -> Outcome? {
        market.confirmedWinningOutcome
    }

    /// Whether a settled market resolved *against* the thing the row names — the only case
    /// that earns the red ✕. On a Yes/No market that's a literal "No"; on a team-named
    /// market ("Map 1 Winner") the winning side is a team, and a team that won its map
    /// should be badged ✓, not ✕.
    private func settledNegatively(_ winner: Outcome) -> Bool {
        winner.title == "No"
    }

    /// A tradeable market row: icon + name + chance, with Buy Yes/No price buttons below.
    /// Tapping the row navigates to detail; tapping a button fires `onSelect`.
    /// - Parameter market: The market to render.
    private func row(for market: Market, outcome: Outcome?, title: String, side: Side) -> some View {
        MarketFeedRow {
            HostedNavigationLink(value: MarketNavigationTarget(market: market, eventID: eventID, representsCandidate: representsCandidates,
                                                         teamColorHex: team(for: market)?.colorHex, sportsEvent: event?.gameID == nil ? nil : event, commentScope: event?.discussionScope)) {
                HStack(spacing: 8) {
                    if let team = participant(for: title) {
                        CardIcon(url: team.logoURL, size: 26)
                    }
                    Text(title).font(.subheadline.bold()).foregroundStyle(DSColor.textPrimary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        } trailing: {
            if let outcome {
                if market.isResolved {
                    if market.confirmedWinningOutcome?.id == outcome.id {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(DSColor.positive)
                    }
                    ProbabilityQuoteColumns(price: outcome.price, showsMultiplier: false)
                } else {
                    ProbabilityQuoteColumns(price: outcome.price, showsMultiplier: false,
                                            displaysPlainPercentage: true, hapticsOnRelease: true) {
                        onMarketSelection(market)
                        onSelect(market, side)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("market.buy.\(market.id).\(side == .yes ? "yes" : "no")")
                }
            }
        }
    }
    private func participant(for label: String) -> GameTeam? {
        let supplied = event.map { SportsMatchParticipants.identifiedTeams(for: $0) } ?? []
        if let team = SportsTeamMatcher.match(label: label, teams: supplied) {
            return SportsTeamMatcher.match(label: team.abbreviation ?? team.name, id: team.id, league: team.league, teams: directoryTeams) ?? team
        }
        return SportsTeamMatcher.match(label: label, teams: directoryTeams)
    }
    private func team(for market: Market) -> GameTeam? {
        let label = market.groupItemTitle ?? market.question
        if let supplied = SportsTeamMatcher.match(label: label, teams: event?.initialResult?.teams ?? []) {
            if supplied.colorHex != nil { return supplied }
            return SportsTeamMatcher.match(label: supplied.abbreviation ?? supplied.name, id: supplied.id, league: supplied.league, teams: directoryTeams) ?? supplied
        }
        return SportsTeamMatcher.match(label: label, teams: directoryTeams)
    }
    private func quoteColor(_ market: Market, _ outcome: Outcome) -> Color {
        MarketQuoteColor.color(market: market, outcome: outcome, representsCandidate: representsCandidates, teamColorHex: team(for: market)?.colorHex)
    }

    /// The row's display title: the sports sub-label if present, else the question.
    private func rowTitle(_ market: Market) -> String {
        market.groupItemTitle ?? market.question
    }
}

#if DEBUG
private func _mkt(_ groupTitle: String, _ yes: Double, sportsType: String, resolved: Bool = false, volume: Decimal = 0) -> Market {
    Market(id: groupTitle, question: "\(groupTitle) moneyline", slug: groupTitle,
           outcomes: [Outcome(id: "y", title: "Yes", price: Decimal(yes)),
                      Outcome(id: "n", title: "No", price: Decimal(1 - yes))],
           volume: volume, liquidity: 0, endDate: nil, isResolved: resolved,
           imageURL: URL(string: "https://example.com/flag.png"),
           sportsMarketType: sportsType, groupItemTitle: groupTitle)
}

#Preview("Market group section") {
    NavigationStack {
        ScrollView {
            MarketGroupSection(
                group: .moneyline,
                markets: [_mkt("Argentina", 0.86, sportsType: "moneyline"),
                          _mkt("Cabo Verde", 0.043, sportsType: "moneyline"),
                          _mkt("New Zealand", 0.0, sportsType: "moneyline", resolved: true, volume: 47_529_247),
                          _mkt("South Korea", 0.0, sportsType: "moneyline", resolved: true, volume: 107_521_229)],
                eventID: "preview-event"
            )
            .padding()
        }
        .background(DSColor.background)
    }
}
#endif
