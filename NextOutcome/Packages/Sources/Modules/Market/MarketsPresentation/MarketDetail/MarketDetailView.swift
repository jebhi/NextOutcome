//
//  MarketDetailView.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem
import OrderbookPresentation
import TradingPresentation
import LiveStatsPresentation

/// Pushed as a `NavigationLink(value:)` target instead of a bare `Market` wherever the
/// pushing view has a parent `Event` in scope, so `MarketDetailView` can thread the real
/// event id down to `SocialStripView` (Gamma scopes `/comments` per-event, not per-market).
public struct MarketNavigationTarget: Hashable {
    /// The market to open.
    public let market: Market
    /// The parent event's id, threaded down so comments can be scoped correctly.
    public let eventID: String
    public let representsCandidate: Bool
    public let teamColorHex: String?
    public let sportsEvent: Event?
    public let commentScope: CommentScope?

    /// Creates a navigation target.
    /// - Parameters:
    ///   - market: The market to open.
    ///   - eventID: The parent event's id.
    public init(market: Market, eventID: String, representsCandidate: Bool = false, teamColorHex: String? = nil,
                sportsEvent: Event? = nil, commentScope: CommentScope? = nil) {
        self.market = market
        self.eventID = eventID
        self.representsCandidate = representsCandidate
        self.teamColorHex = teamColorHex
        self.sportsEvent = sportsEvent
        self.commentScope = commentScope ?? sportsEvent?.discussionScope
    }
}

/// Market probabilities, live chart, local simulated positions and public market activity.
public struct MarketDetailView: View {
    /// Factory for the order book view model.
    @Environment(\.orderbookFactory) private var orderbookFactory
    /// Factory for the social strip (comments/holders) view model.
    @Environment(\.socialStripFactory) private var socialStripFactory
    /// The (simulated) trade submitter for the trade sheet.
    @Environment(\.tradeSubmitter) private var tradeSubmitter
    /// Local simulated trade sheet.
    @State private var tradeContext: TradeSheetContext?
    @State private var tradePresented = false
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    /// Whether the Rules bottom sheet is presented.
    @State private var showsRulesSheet = false
    @State private var showsMarketActivity = false
    @State private var marketSocialStrip: SocialStripViewModel?
    @State private var selectedTab = 0
    /// The market being displayed.
    private let sourceMarket: Market
    @State private var quotes: [String: Decimal] = [:]
    private var market: Market { sourceMarket.repriced(quotes) }
    /// The parent event's id, used to scope the Comments strip. `nil` when this screen was
    /// reached from a flow with no event context (Search results are flat markets with no
    /// parent event attached) — the comments strip is hidden rather than sending a wrong id.
    private let eventID: String?
    private let representsCandidate: Bool
    private let teamColorHex: String?
    private let sportsEvent: Event?
    private let commentScope: CommentScope?
    @Environment(\.eventDetailLoader) private var eventDetailLoader
    @Environment(\.liveActivityCoordinator) private var liveActivityCoordinator
    @State private var resolvedParentEvent: Event?
    private var effectiveEventID: String? { eventID ?? resolvedParentEvent?.id }
    private var effectiveCommentScope: CommentScope? { commentScope ?? resolvedParentEvent?.discussionScope ?? effectiveEventID.map { .event(id: $0) } }

    /// Creates the view.
    /// - Parameters:
    ///   - market: The market to display.
    ///   - eventID: The parent event id (for comments); `nil` hides the comments strip.
    public init(market: Market, eventID: String? = nil, representsCandidate: Bool = false, teamColorHex: String? = nil,
                sportsEvent: Event? = nil, commentScope: CommentScope? = nil) {
        self.sourceMarket = market
        self.eventID = eventID
        self.representsCandidate = representsCandidate
        self.teamColorHex = teamColorHex
        self.sportsEvent = sportsEvent
        self.commentScope = commentScope ?? sportsEvent?.discussionScope
    }
    public init(target: MarketNavigationTarget) {
        self.init(market: target.market, eventID: target.eventID, representsCandidate: target.representsCandidate,
                  teamColorHex: target.teamColorHex, sportsEvent: target.sportsEvent, commentScope: target.commentScope)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSLayout.spacingLarge) {
                if selectedTab == 1 {
                    if let marketSocialStrip { EventChatCommentsView(viewModel: marketSocialStrip) }
                } else {
                    chanceHeader
                    if let sportsEvent {
                        LiveTabView(gameID: sportsEvent.isEnded ? "" : sportsEvent.gameID ?? "",
                                    initialMatch: SportsMatchSnapshot.initial(sportsEvent.initialResult, gameID: sportsEvent.gameID ?? sportsEvent.id),
                                    showsDetails: false)
                    }
                    liveSection
                    outcomeRows
                    stats
                    RulesExpander(eventDescription: nil, marketRules: marketRules,
                                  marketContext: MarketContext(market: market))
                    PaperPositionsView(marketID: market.id)
                    MarketTopHoldersView(market: market)
                }
            }
            .padding(.horizontal, selectedTab == 1 ? 0 : DSLayout.margin)
            .padding(.top, DSLayout.spacing)
        }
        .background(DSColor.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selectedTab == 0, !market.isResolved { bottomTradeBar }
        }
        .livePrices(markets: [sourceMarket], prices: $quotes)
        .hidesTabBar()
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItem(placement: .principal) {
                if effectiveEventID != nil, socialStripFactory != nil {
                    SegmentToggle(segments: [.init(title: "Market"), .init(title: "Chat")], selection: $selectedTab)
                        .frame(maxWidth: 180)
                } else {
                    Text("Market").font(.subheadline.bold())
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if let coordinator = liveActivityCoordinator {
                    let parent = sportsEvent ?? resolvedParentEvent
                    let isTracking = coordinator.isTracking(market: market, parentEvent: parent, eventIDHint: effectiveEventID)
                    Button {
                        coordinator.toggle(market: market, parentEvent: parent, eventIDHint: effectiveEventID)
                    } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .foregroundStyle(isTracking ? DSColor.accent : DSColor.textPrimary)
                    }
                    .accessibilityLabel(isTracking ? "Stop Live Activity" : "Track in Dynamic Island")
                }
                Menu {
                    if let coordinator = liveActivityCoordinator {
                        let parent = sportsEvent ?? resolvedParentEvent
                        let isTracking = coordinator.isTracking(market: market, parentEvent: parent, eventIDHint: effectiveEventID)
                        Button(
                            isTracking ? "Stop Live Activity" : "Track in Dynamic Island",
                            systemImage: isTracking ? "antenna.radiowaves.left.and.right.slash" : "dot.radiowaves.left.and.right"
                        ) {
                            coordinator.toggle(market: market, parentEvent: parent, eventIDHint: effectiveEventID)
                        }
                    }
                    Button("Rules", systemImage: "doc.text") { showsRulesSheet = true }
                    if let marketSocialStrip, effectiveEventID != nil {
                        Button("Activity", systemImage: "chart.bar") {
                            marketSocialStrip.selectedTab = .activity
                            showsMarketActivity = true
                        }
                    }
                    if let url = market.shareURL { ShareLink(item: url) }
                } label: {
                    Image(systemName: "ellipsis").accessibilityLabel("More market options")
                }
            }
        }
        .tint(DSColor.textPrimary)
        .task(id: "\(market.id):\(effectiveEventID ?? ""):\(effectiveCommentScope?.id ?? "")") {
            marketSocialStrip = socialStripFactory?(eventID: effectiveEventID ?? "", conditionId: market.conditionId, markets: [market], commentScope: effectiveCommentScope)
        }
        .task(id: sourceMarket.eventSlug) {
            guard eventID == nil, let slug = sourceMarket.eventSlug, let eventDetailLoader else { return }
            guard let parent = try? await eventDetailLoader.execute(slug: slug), !Task.isCancelled,
                  parent.markets.contains(where: { $0.id == sourceMarket.id }) else { return }
            resolvedParentEvent = parent
        }
        .environment(\.isHomeFeedActive, isHomeFeedActive && tradeContext == nil && !tradePresented)
        .onChange(of: tradeContext?.id) { _, id in
            if id != nil { tradePresented = true }
        }
        .tradeSheet(item: $tradeContext, onDismiss: { tradePresented = false }) { context in
            TradeSheet(viewModel: TradeSheetViewModel(market: context.market, side: context.side, submitter: tradeSubmitter))
        }
        .sheet(isPresented: $showsRulesSheet) {
            ScrollView {
                RulesExpander(eventDescription: nil, marketRules: marketRules, startsExpanded: true, marketContext: MarketContext(market: market))
                    .padding(DSLayout.margin)
            }
            .presentationDetents([.medium, .large])
            .background(DSColor.background)
        }
        .sheet(isPresented: $showsMarketActivity) {
            if let marketSocialStrip { SocialStripSheet(viewModel: marketSocialStrip, title: market.question) }
        }
    }

    /// This screen's single market's resolution rules, if any (skipped when absent) — the
    /// same `RulesExpander` used by `EventDetailView`/`MoversDetailView`, scoped to just this
    /// one market since there's no sibling-market group here.
    private var marketRules: [RulesExpander.MarketRule] {
        guard let rules = market.rules, !rules.isEmpty else { return [] }
        return [RulesExpander.MarketRule(id: market.id, title: market.groupItemTitle ?? market.question, text: rules)]
    }

    /// Yes/No entry into the mock trade sheet, pinned to the bottom of the screen for ergonomic thumb reach.
    private var bottomTradeBar: some View {
        HStack {
            if let outcome = market.primaryOutcome, !market.isResolved {
                Text(market.groupItemTitle ?? "Probability").font(.headline).lineLimit(1)
                Spacer()
                ProbabilityButton(price: outcome.price, color: quoteColor(outcome), showsMultiplier: false) {
                    tradeContext = TradeSheetContext(market: market, side: .yes)
                }
            }
        }.padding(16).background(DSColor.background)
    }

    /// Outline shape for the pinned bottom bar.
    private static var bottomBarShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: DSLayout.chipRadius,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: DSLayout.chipRadius
        )
    }

    /// Formats a 0…1 price as a cent label (reusing the percent formatter's number).
    private func cents(_ price: Decimal) -> String {
        MarketFormatting.percent(price).replacingOccurrences(of: "%", with: "¢")
    }

    /// Date and title with the market artwork beside them.
    private var chanceHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                if let date = market.endDate {
                    Text(date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.subheadline.weight(.medium)).foregroundStyle(DSColor.textSecondary)
                }
                Text(verbatim: market.question)
                    .font(.title.weight(.heavy))
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let image = market.imageURL { CardIcon(url: image, size: 58) }
        }
    }

    @ViewBuilder private var outcomeRows: some View {
        if let sides = market.binaryOutcomes {
            VStack(spacing: 0) {
                ForEach([sides.first, sides.second]) { outcome in
                    Divider()
                    HStack(spacing: 12) {
                        Text(LocalizedStringKey(outcome.title)).font(.subheadline.bold())
                        Spacer()
                        ProbabilityQuoteColumns(price: outcome.price, showsMultiplier: false, hapticsOnRelease: true) {
                            tradeContext = TradeSheetContext(market: market, side: outcome.id == sides.first.id ? .yes : .no)
                        }.disabled(market.isResolved || !market.isActive)
                    }.padding(.vertical, 5)
                }
            }
        }
    }
    private func quoteColor(_ outcome: Outcome) -> Color {
        // A team brand only describes the named candidate, never its opposing No side.
        let team = outcome.id == market.primaryOutcome?.id ? teamColorHex : nil
        return MarketQuoteColor.color(market: market, outcome: outcome, representsCandidate: representsCandidate, teamColorHex: team)
    }

    /// Historical probability and live quotes for the same market outcomes.
    @ViewBuilder
    private var liveSection: some View {
        if market.outcomes.contains(where: { !$0.id.isEmpty }) {
            MarketDetailProbabilityChart(markets: [sourceMarket], includesAllOutcomes: !representsCandidate || market.yesOutcome == nil)
                .padding(.horizontal, -DSLayout.margin)
        }
    }

    /// The market stats card: volume, liquidity, and status/countdown.
    private var stats: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                statRow("Volume", MarketFormatting.compactUSD(market.volume), rolling: market.volume)
                statRow("Liquidity", MarketFormatting.compactUSD(market.liquidity), rolling: market.liquidity)
                if let countdown = MarketFormatting.countdown(to: market.endDate) {
                    statRow("Status", countdown)
                }
            }
        }
    }

    /// A single label/value row in the stats card.
    /// - Parameters:
    ///   - label: The row's label.
    ///   - value: The row's formatted value.
    ///   - rolling: The number behind `value`, for rows showing one. Supplying it rolls the
    ///     digits when the figure changes on refresh; `nil` (the "Status" row's countdown)
    ///     just swaps the text.
    @ViewBuilder
    private func statRow(_ label: String, _ value: String, rolling: Decimal? = nil) -> some View {
        let text = Text(value)
            .font(DSFont.subheadline)
            .foregroundStyle(DSColor.textPrimary)
        HStack {
            Text(label)
                .font(DSFont.subheadline)
                .foregroundStyle(DSColor.textSecondary)
            Spacer()
            // Only the numeric rows get the roll — and with it monospaced digits, which
            // would otherwise restyle the "Status" countdown for no reason.
            if let rolling {
                text.rollingNumber(rolling)
            } else {
                text
            }
        }
    }
}
