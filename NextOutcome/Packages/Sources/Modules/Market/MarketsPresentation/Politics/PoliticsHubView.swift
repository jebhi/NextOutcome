//
//  PoliticsHubView.swift
//  NextOutcome
//
//  Created by Sok Pich on 05/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The Politics hub (2026 Midterms): a countdown hero, the two headline Senate/House control
/// cards, and a searchable, chamber-tabbed list of every race. Tapping a race pushes the
/// existing `EventDetailView` (full Rules/chart/comments treatment, same as any other event).
public struct PoliticsHubView: View {
    /// The view model driving the hub.
    @State private var viewModel: PoliticsHubViewModel
    /// The (simulated) trade submitter for the headline cards' Trade buttons.
    @Environment(\.tradeSubmitter) private var tradeSubmitter
    /// The context that presents the mock trade sheet, when a Trade button is tapped.
    @State private var tradeContext: TradeSheetContext?

    /// Creates the view.
    /// - Parameter viewModel: The Politics hub view model.
    public init(viewModel: PoliticsHubViewModel) {
        self._viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DSLayout.spacingLarge) {
                if !hotEvents.isEmpty { HotMarketsCarousel(events: hotEvents, title: "Hot election markets") }
                chamberTabs
                heroSection
                content
            }
            .padding(.horizontal, DSLayout.margin)
            .padding(.vertical, DSLayout.spacing)
        }
        .background(DSColor.background)
        .hidesTabBar()
        // No `.navigationDestination(for: Event.self)` here: this view is always pushed
        // inside `EventListView`'s `NavigationStack` (via the "2026 Midterms Predictions"
        // promo card), which already registers that destination. A second registration in
        // the same stack is ambiguous — SwiftUI only honors the one closest to the stack's
        // root and warns about the duplicate — and was destabilizing this view's identity
        // enough to cancel its own in-flight fetch on push.
        .tradeSheet(item: $tradeContext) { context in
            TradeSheet(viewModel: TradeSheetViewModel(market: context.market, side: context.side, submitter: tradeSubmitter))
        }
        .task { await viewModel.loadIfNeeded() }
        .refreshable { await viewModel.refresh() }
    }

    /// Loading/empty/error state, or the loaded hub content.
    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle, .loading:
            StateView(.loading).frame(height: 320)
        case .failed(let message):
            StateView(.error(message)).frame(height: 320)
        case .loaded:
            VStack(spacing: 0) { controlRows }
            mapSection
            if viewModel.selectedChamber != .house {
                racesList
            }
            referendumsSection
            biggestRacesSection
            oddsBreakdownSection
            aboutSection
            faqSection
        }
    }

    private var hotEvents: [Event] {
        let controls = [viewModel.senateControlEvent, viewModel.houseControlEvent, viewModel.balanceOfPowerEvent].compactMap { $0 }
        return HotMarketSelection.events(viewModel.races + viewModel.referendums + controls)
    }

    // MARK: - Map

    /// The state-shaped lean map for the selected chamber. House races are single districts,
    /// not whole states, so the map is only meaningful for Senate/Governor.
    @ViewBuilder
    private var mapSection: some View {
        if viewModel.selectedChamber != .house {
            VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
                USStateMapView(colors: viewModel.leanByState(for: viewModel.selectedChamber).mapValues(\.color))
                    .frame(maxWidth: .infinity)
                mapLegend
            }
        }
    }

    private var mapLegend: some View {
        let leans: [RaceLean] = [.safeD, .likelyD, .leanD, .tossUp, .leanR, .likelyR, .safeR]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DSLayout.spacing) {
                ForEach(leans, id: \.self) { lean in
                    HStack(spacing: 4) {
                        Circle().fill(lean.color).frame(width: 8, height: 8)
                        Text(lean.title).font(DSFont.caption2).foregroundStyle(DSColor.textSecondary)
                    }
                }
            }
        }
    }

    // MARK: - Odds breakdown

    /// "Midterms 2026 odds": per-race candidate odds for the selected chamber's top races.
    @ViewBuilder
    private var oddsBreakdownSection: some View {
        if !viewModel.filteredRaces.isEmpty {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                Text("Midterms 2026 odds")
                    .font(DSFont.title)
                    .foregroundStyle(DSColor.textPrimary)
                ForEach(viewModel.filteredRaces.prefix(5)) { race in
                    RaceOddsCard(event: race)
                }
            }
        }
    }

    // MARK: - About + FAQ

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            Text("About the 2026 U.S. Midterm Elections")
                .font(DSFont.title)
                .foregroundStyle(DSColor.textPrimary)
            Text("""
            The 2026 U.S. midterm elections, held on November 3, 2026, will determine control \
            of both chambers of Congress and dozens of governorships. Every House seat, roughly \
            a third of the Senate, and many state governorships are up for election. These \
            markets track the probability of each outcome based on real trading activity.
            """)
            .font(DSFont.subheadline)
            .foregroundStyle(DSColor.textSecondary)
        }
    }

    private static let faqs: [(String, String)] = [
        ("How are these odds calculated?",
         "Each market's price reflects the probability traders assign to that outcome, "
         + "based on real money bought and sold on that side."),
        ("When do these markets resolve?",
         "Race markets resolve once a winner is officially called by major news outlets, "
         + "typically on election night or shortly after."),
        ("Can the odds change?", "Yes — prices move continuously as new information (polls, news, ads) shifts trader sentiment."),
    ]

    private var faqSection: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            Text("FAQ").font(DSFont.title).foregroundStyle(DSColor.textPrimary)
            ForEach(Self.faqs, id: \.0) { question, answer in
                FAQRow(question: question, answer: answer)
            }
        }
    }

    // MARK: - Election markets

    /// Ballot measures in catalogue order.
    @ViewBuilder
    private var referendumsSection: some View {
        if !viewModel.referendums.isEmpty {
            LazyVStack(alignment: .leading, spacing: 0) {
                sectionHeading("Referendums", subtitle: "top issue markets")
                    .padding(.bottom, DSLayout.spacingSmall)
                ForEach(viewModel.referendums) { event in
                    ElectionMarketRow(event: event) { market, side in
                        tradeContext = TradeSheetContext(market: market, side: side)
                    }
                }
            }
        }
    }

    /// The highest-volume races.
    @ViewBuilder
    private var biggestRacesSection: some View {
        if !viewModel.biggestRaces.isEmpty {
            LazyVStack(alignment: .leading, spacing: 0) {
                sectionHeading("Biggest races", subtitle: "most pivotal markets")
                    .padding(.bottom, DSLayout.spacingSmall)
                ForEach(viewModel.biggestRaces) { event in
                    ElectionMarketRow(event: event) { market, side in
                        tradeContext = TradeSheetContext(market: market, side: side)
                    }
                }
            }
        }
    }

    /// A two-line section heading: a bold title and a muted subtitle beneath it.
    private func sectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(DSFont.title).foregroundStyle(DSColor.textPrimary)
            Text(subtitle).font(DSFont.title).foregroundStyle(DSColor.textSecondary)
        }
    }

    // MARK: - Hero

    /// "Updated {date}" + title + a live countdown to election day.
    private var heroSection: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            Text("Updated \(Self.updatedFormatter.string(from: Date()))")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
            Text("2026 Midterm Election Odds & Predictions")
                .font(DSFont.title)
                .foregroundStyle(DSColor.textPrimary)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                CountdownRow(remaining: PoliticsHubViewModel.electionDate.timeIntervalSince(timeline.date))
            }
        }
    }

    private static let updatedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy h:mm a 'ET'"
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f
    }()

    // MARK: - Control cards

    /// The two headline "{X}% chance {Party} win the {Chamber}" cards.
    @ViewBuilder
    private var controlRows: some View {
        if let event = viewModel.senateControlEvent, let summary = PartyControlSummary.summary(for: event) {
            ControlRow(event: event, chamberTitle: "Senate", summary: summary, composition: .senate) { side in
                tradeContext = TradeSheetContext(market: summary.market, side: side)
            }
        }
        if let event = viewModel.houseControlEvent, let summary = PartyControlSummary.summary(for: event) {
            ControlRow(event: event, chamberTitle: "House", summary: summary, composition: .house) { side in
                tradeContext = TradeSheetContext(market: summary.market, side: side)
            }
        }
    }

    // MARK: - Search + chamber tabs

    private var chamberTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach([Chamber.senate, .house, .governor], id: \.self) { chamber in
                    SubSectionPillButton(
                        chamber.title,
                        isSelected: viewModel.selectedChamber == chamber,
                        pillID: chamber
                    ) {
                        viewModel.selectedChamber = chamber
                    }
                }
            }
            .subSectionPillTrack(selectedID: viewModel.selectedChamber)
            .padding(.vertical, 2)
        }
    }

    // MARK: - Races list

    private var racesList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(viewModel.filteredRaces) { race in
                HostedNavigationLink(value: race) {
                    RaceRow(event: race)
                }
                .buttonStyle(.plain)
            }
            if viewModel.filteredRaces.isEmpty {
                Text("No races found.")
                    .font(DSFont.subheadline)
                    .foregroundStyle(DSColor.textSecondary)
                    .padding(.vertical, DSLayout.spacingLarge)
            }
        }
    }
}

/// A live "Days / Hours / Minutes / Seconds" countdown row.
private struct CountdownRow: View {
    /// Seconds remaining until election day (may be negative once it's passed).
    let remaining: TimeInterval

    var body: some View {
        HStack(spacing: DSLayout.spacingLarge) {
            unit(Int(remaining / 86400), "DAYS")
            unit(Int(remaining.truncatingRemainder(dividingBy: 86400) / 3600), "HOURS")
            unit(Int(remaining.truncatingRemainder(dividingBy: 3600) / 60), "MINUTES")
            unit(Int(remaining.truncatingRemainder(dividingBy: 60)), "SECONDS")
        }
    }

    private func unit(_ value: Int, _ label: String) -> some View {
        let clamped = max(value, 0)
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(clamped)")
                .font(DSFont.largeTitle)
                .foregroundStyle(DSColor.textSecondary)
                .contentTransition(.numericText(value: Double(clamped)))
                .animation(.snappy, value: clamped)
            Text(label)
                .font(DSFont.caption2)
                .foregroundStyle(DSColor.textSecondary)
        }
    }
}

private struct ControlRow: View {
    let event: Event
    let chamberTitle: String
    let summary: PartyControlSummary
    let composition: ChamberComposition
    let onTrade: (Side) -> Void
    @Environment(\.previewPurchase) private var purchase

    var body: some View {
        let row = EventQuotePreviewRow(market: summary.market, outcome: summary.market.yesOutcome)
        MarketFeedRow {
            HostedNavigationLink(value: event) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(summary.leadingParty) win the \(chamberTitle)")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(DSColor.textPrimary)
                    Text("\(composition.republicans) Republican · \(composition.democrats) Democratic seats")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                }.multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        } trailing: {
            ProbabilityButton(price: summary.percent, color: summary.leadingParty == "Democrats" ? DSColor.accent : DSColor.negative,
                              action: quotePreviewPurchaseAction(for: row, purchase: purchase) ?? { onTrade(.yes) })
                .disabled(!row.canPurchase)
                .accessibilityIdentifier("preview.buy.politicsControl.\(summary.market.id)")
        }
    }
}

/// One race's candidate odds breakdown, sorted highest chance first.
private struct RaceOddsCard: View {
    let event: Event
    @Environment(\.previewPurchase) private var purchase

    var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingXSmall) {
            HostedNavigationLink(value: event) {
                EventNameMarquee(title: event.title.trimmingCharacters(in: .whitespaces), font: DSFont.subheadline.bold())
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            ForEach(
                event.markets
                    .filter { ($0.yesOutcome?.price ?? 0) >= 0.01 }
                    .sorted { ($0.yesOutcome?.price ?? 0) > ($1.yesOutcome?.price ?? 0) }
                    .prefix(6)
            ) { market in
                let row = EventQuotePreviewRow(market: market, outcome: market.yesOutcome)
                MarketFeedRow {
                    HostedNavigationLink(value: MarketNavigationTarget(market: market, eventID: event.id, representsCandidate: true)) {
                        HStack(spacing: 8) {
                            if PoliticalPortraitPolicy.candidateName(market) != nil {
                                PoliticalCandidatePortrait(url: PoliticalPortraitPolicy.portrait(market))
                            }
                            Text(market.groupItemTitle ?? market.question)
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } trailing: {
                    ProbabilityQuoteColumns(price: market.yesOutcome?.price, onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                        .disabled(purchase == nil || !row.canPurchase)
                        .accessibilityIdentifier("preview.buy.race.\(market.id)")
                }
            }
        }
        .padding(.vertical, DSLayout.spacingSmall)
    }
}

/// One expandable FAQ row.
private struct FAQRow: View {
    let question: String
    let answer: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack {
                    Text(question)
                        .font(DSFont.subheadline.bold())
                        .foregroundStyle(DSColor.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            .buttonStyle(.plain)
            if isExpanded {
                Text(answer)
                    .font(DSFont.subheadline)
                    .foregroundStyle(DSColor.textSecondary)
            }
            Divider().overlay(DSColor.separator)
        }
    }
}

/// One row in the all-races list: title, state, and current chance.
private struct RaceRow: View {
    let event: Event

    var body: some View {
        let classification = ChamberClassifier.classify(title: event.title)
        let lean = RaceLeanClassifier.lean(forRaceMarkets: event.markets)
        MarketFeedRow {
            VStack(alignment: .leading, spacing: 2) {
                EventNameMarquee(title: event.title.trimmingCharacters(in: .whitespaces), font: DSFont.subheadline.bold())
                if let code = classification.stateCode, let name = USStateGeometry.stateNames[code] {
                    Text(name)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
        } trailing: {
            if lean != .noRace {
                Text(lean.title)
                    .font(DSFont.caption.bold())
                    .foregroundStyle(lean.color)
            }
        }
    }
}
