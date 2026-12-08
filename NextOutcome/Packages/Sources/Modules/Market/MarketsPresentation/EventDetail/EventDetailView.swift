//
//  EventDetailView.swift
//  NextOutcome
//
//  Created by Sok Pich on 01/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem
import OrderbookPresentation
import LiveStatsPresentation
import LiveStatsDomain

private struct EventDetailLoaderKey: EnvironmentKey {
    static let defaultValue: FetchEventUseCase? = nil
}

public extension EnvironmentValues {
    var eventDetailLoader: FetchEventUseCase? {
        get { self[EventDetailLoaderKey.self] }
        set { self[EventDetailLoaderKey.self] = newValue }
    }
}

/// Pure helper for deriving the sticky-header's paired team abbreviations from an event's
/// moneyline markets, so pairing survives non-alternating market ordering.
enum StickyHeaderAbbreviations {
    /// Derives the left/right abbreviations from the first two markets in the event's
    /// moneyline group (`MarketGroupClassifier`). Returns `nil` when there's no moneyline
    /// group, it has fewer than two markets, or either market's `groupItemTitle` is missing
    /// or empty — callers should fall back to their own chain in that case.
    static func stickyAbbreviations(for markets: [Market]) -> (left: String, right: String)? {
        guard let moneyline = MarketGroupClassifier.groups(for: markets)
            .first(where: { $0.group == .moneyline })?.markets,
            moneyline.count >= 2,
            let leftTitle = moneyline[0].groupItemTitle.flatMap({ $0.isEmpty ? nil : $0 }),
            let rightTitle = moneyline[1].groupItemTitle.flatMap({ $0.isEmpty ? nil : $0 })
        else { return nil }
        return (left: abbreviate(leftTitle), right: abbreviate(rightTitle))
    }

    /// Shortens a name to a 3-letter uppercase abbreviation (e.g. "Argentina" → "ARG").
    static func abbreviate(_ s: String) -> String {
        String(s.prefix(3)).uppercased()
    }
}

/// An event's outcome history, trade list, discussion and resolution information.
public struct EventDetailView: View {
    /// The event being displayed.
    private let sourceEvent: Event
    @State private var refreshedEvent: Event?
    private var event: Event { refreshedEvent ?? sourceEvent }
    @Environment(\.eventDetailLoader) private var eventDetailLoader
    @Environment(\.dismiss) private var dismiss
    @State private var refreshGeneration = 0
    @State private var eventRequest = 0
    @State private var hasFinishedInitialEventLoad = false
    /// Callback fired when a price button is tapped (also opens the trade sheet).
    private let onSelect: (Market, Side) -> Void
    /// Factory for the social strip view model.
    @Environment(\.socialStripFactory) private var socialStripFactory
    @Environment(\.esportsMatchDetailFactory) private var esportsFactory
    /// The (simulated) trade submitter for the trade sheet.
    @Environment(\.tradeSubmitter) private var tradeSubmitter
    @Environment(\.sportsStreamer) private var sportsStreamer
    @Environment(\.probabilityStream) private var probabilityStream
    @Environment(\.liveActivityCoordinator) private var liveActivityCoordinator
    @Environment(\.sportsTeamDirectory) private var teamDirectory
    @State private var directoryTeams: [GameTeam] = []
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @State private var liveMatch: MatchState?
    /// The social strip view model, created once its factory is available.
    @State private var socialStrip: SocialStripViewModel?
    private enum Tab: Hashable { case market, chat, broadcast }
    @State private var tab = Tab.market
    private enum PageRoute: Hashable, Identifiable {
        case event(Event)
        case market(MarketNavigationTarget)
        var id: Self { self }
    }
    @State private var pageRoute: PageRoute?
    @AppStorage("eventDetail.bookmarks") private var bookmarkedEventIDs = ""
    /// The simulated trade sheet opened from an outcome's probability button.
    @State private var tradeContext: TradeSheetContext?
    @State private var tradePresented = false
    private var backgroundLiveActive: Bool {
        isHomeFeedActive && scenePhase == .active && tradeContext == nil && !tradePresented
    }
    /// Whether the Rules bottom sheet is presented.
    @State private var showsRulesSheet = false
    @State private var showsStatsSheet = false
    @State private var selectedMarketID: String?
    @State private var outcomeSearch = ""
    #if os(iOS)
    @State private var scrollCoordinator = EventDetailScrollCoordinator()
    @State private var pageProgress = NativePageProgress()
    #endif

    /// `onSelect` is the trade-sheet hook Task 8 wires up; no-op until then.
    public init(event: Event, onSelect: @escaping (Market, Side) -> Void = { _, _ in }) {
        self.sourceEvent = event
        self.onSelect = onSelect
    }

    /// The event's markets grouped into live-site sections via `MarketGroupClassifier`.
    private var groups: [(group: MarketGroup, markets: [Market])] {
        MarketGroupClassifier.groups(for: event.markets)
    }

    private var chartMarkets: [Market] {
        let moneyline = MarketGroupClassifier.groups(for: event.markets).first { $0.group == .moneyline }?.markets
        if let moneyline, !moneyline.isEmpty {
            let fullGame = moneyline.filter { SportsMarketDescriptor(market: $0).period == .fullGame }
            return Array((fullGame.isEmpty ? moneyline : fullGame).prefix(4))
        }
        return Array(event.markets.prefix(4))
    }

    private var plotsBothSides: Bool {
        event.markets.count == 1 || (chartMarkets.count == 1 && chartMarkets.first?.yesOutcome == nil)
    }

    private var usesReferenceMultiOutcomeLayout: Bool {
        guard event.markets.count > 1,
              !EventSportsIdentity.isMatch(event),
              !event.hasTeams,
              event.markets.allSatisfy({ $0.binaryOutcomes != nil })
        else { return false }
        if RecurrenceCadence(seriesSlug: event.recurrence) != nil { return false }
        if event.markets.contains(where: { $0.cryptoMarketConfig != nil }) { return false }
        return true
    }

    private var primaryMarkets: [Market] {
        EventSportsIdentity.isMatch(event) ? chartMarkets : event.markets
    }

    private var additionalGroups: [(group: MarketGroup, markets: [Market])] {
        let primaryIDs = Set(primaryMarkets.map(\.id))
        let query = outcomeSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return groups.compactMap { entry in
            let remaining = entry.markets.filter { market in
                !primaryIDs.contains(market.id) && (query.isEmpty
                    || market.question.localizedCaseInsensitiveContains(query)
                    || market.groupItemTitle?.localizedCaseInsensitiveContains(query) == true
                    || market.outcomes.contains { $0.title.localizedCaseInsensitiveContains(query) })
            }
            return remaining.isEmpty ? nil : (entry.group, remaining)
        }
    }

    /// The per-market resolution rules to feed the `RulesExpander` (markets without rules
    /// are skipped).
    private var marketRules: [RulesExpander.MarketRule] {
        let rulesMarkets = EventSportsIdentity.isMatch(event) ? selectedMarket.map { [$0] } ?? [] : event.markets
        return rulesMarkets.compactMap { market in
            guard let rules = market.rules, !rules.isEmpty else { return nil }
            return RulesExpander.MarketRule(id: market.id, title: market.groupItemTitle ?? market.question, text: rules)
        }
    }

    private var selectedMarket: Market? { event.markets.first { $0.id == selectedMarketID } ?? chartMarkets.first ?? topMarket }
    private var explicitFocusMarket: Market? {
        guard let selectedMarketID else { return nil }
        return event.markets.first { $0.id == selectedMarketID }
    }
    private var rulesContext: MarketContext {
        if EventSportsIdentity.isMatch(event), let selectedMarket { return MarketContext(market: selectedMarket) }
        return MarketContext(event: event)
    }
    private var broadcastURL: URL? {
        EventSportsIdentity.isMatch(event) ? SportsBroadcast.url(from: event.resolutionSource) : nil
    }

    /// The event's primary market supplies the initial discussion condition.
    private var topMarket: Market? { event.markets.first }

    private var initialMatch: MatchState? {
        SportsMatchSnapshot.initial(event.initialResult, gameID: event.gameID ?? event.id)
    }

    private var currentMatch: MatchState? {
        guard var match = liveMatch.map({ SportsMatchSnapshot.merge($0, previous: initialMatch) }) ?? initialMatch else { return nil }
        match.league = match.league ?? event.initialResult?.teams.compactMap(\.league).first
        let teams = SportsMatchParticipants.identifiedTeams(for: event)
        match.homeTeam = match.homeTeam ?? teams.first { $0.ordering == "home" }?.name
        match.awayTeam = match.awayTeam ?? teams.first { $0.ordering == "away" }?.name
        return match
    }
    private var matchHeader: SportsMatchHeaderModel? {
        guard EventSportsIdentity.isMatch(event) else { return nil }
        let result = currentMatch.map { SportsMatchSnapshot.result(eventID: event.id, seed: event.initialResult, live: $0) } ?? event.initialResult
        return SportsMatchHeaderModel(event: event, result: result, match: currentMatch, directory: directoryTeams)
    }

    public var body: some View {
        page
            .scrollDismissesKeyboard(.interactively)
            .background(DSColor.background)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar(.hidden, for: .navigationBar)
            .background(EventDetailNavigationBridge())
            #endif
            .safeAreaInset(edge: .top, spacing: 0) { navigationHeader }
            .navigationDestination(item: $pageRoute) { route in
                routedPage(route).environment(\.hostedNavigation, nil)
            }
            .tint(DSColor.textPrimary)
            .task(id: sourceEvent.id) {
                await reloadEvent()
            }
            .task(id: event.id) {
                guard EventSportsIdentity.isMatch(event) else { return }
                let teams = (try? await teamDirectory?.teams(for: event)) ?? []
                guard !Task.isCancelled else { return }
                directoryTeams = teams
            }
            .refreshable {
                await reloadEvent()
                if !Task.isCancelled {
                    refreshGeneration += 1
                    if let socialStrip {
                        await socialStrip.retry(tab == .chat ? socialStrip.selectedTab : .comments)
                    }
                }
            }
            .task(id: "\(event.discussionScope.entityType):\(event.discussionScope.id):\(event.markets.map(\.id).joined(separator: ","))") {
                guard let factory = socialStripFactory else { return }
                let model = factory(eventID: event.id, conditionId: topMarket?.conditionId, markets: event.markets, commentScope: event.discussionScope)
                model.setEventCommentCountFallback(event.commentCount, eventID: event.id)
                if let previous = socialStrip {
                    model.selectedTab = previous.selectedTab
                    previous.stopActivityPolling()
                    previous.cancelCommentRequests()
                }
                socialStrip = model
                await model.loadIfNeeded(.comments)
            }
            .task(id: observesMatch) {
                guard observesMatch, let sportsStreamer, let gameID = event.gameID else { return }
                do {
                    for try await match in sportsStreamer.states(gameID: gameID) {
                        guard !Task.isCancelled else { return }
                        liveMatch = SportsMatchSnapshot.merge(match, previous: liveMatch ?? initialMatch)
                        if match.ended { return }
                    }
                } catch { /* Keep the last score when the stream ends. */ }
            }
            .onChange(of: event.commentCount) { _, commentCount in
                socialStrip?.setEventCommentCountFallback(commentCount, eventID: event.id)
            }
        .hidesTabBar()
        .preferredColorScheme(.light)
        .environment(\.isHomeFeedActive, backgroundLiveActive)
        .onChange(of: tradeContext?.id) { _, id in
            if id != nil { tradePresented = true }
        }
        .tradeSheet(item: $tradeContext, onDismiss: { tradePresented = false }) { context in
            TradeSheet(viewModel: TradeSheetViewModel(market: context.market, side: context.side, submitter: tradeSubmitter))
        }
        .sheet(isPresented: $showsRulesSheet) {
            ScrollView {
                RulesExpander(eventDescription: event.description, marketRules: marketRules, startsExpanded: true, marketContext: rulesContext)
                    .padding(DSLayout.margin)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .background(DSColor.background)
        }
        .sheet(isPresented: $showsStatsSheet) {
            SportDetailsSheet(match: currentMatch, kind: EventSportsIdentity.kind(for: event))
        }
    }

    private var pageTabs: [Tab] {
        [.market] + (socialStripFactory == nil ? [] : [.chat]) + (broadcastURL == nil ? [] : [.broadcast])
    }

    @ViewBuilder private var page: some View {
        #if os(iOS)
        NativePageContainer(ids: pageTabs, selection: $tab, progress: pageProgress,
                            animation: .detailSpring) { option in
            page(option)
        }
        .environment(\.hostedNavigation, HostedNavigationAction { value in
            if let event = value.base as? Event { pageRoute = .event(event) }
            if let target = value.base as? MarketNavigationTarget { pageRoute = .market(target) }
        })
        #else
        page(tab)
        #endif
    }

    @ViewBuilder private func routedPage(_ route: PageRoute) -> some View {
        switch route {
        case .event(let event):
            if EsportsCatalog.isEsportsMatch(event), EventSportsIdentity.isMatch(event), let esportsFactory {
                EsportsMatchDetailView(viewModel: esportsFactory(event, nil))
            } else { EventDetailView(event: event) }
        case .market(let target):
            MarketDetailView(target: target)
        }
    }

    private func page(_ option: Tab) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    header
                        #if os(iOS)
                        .background {
                            if option == .market { EventDetailTitleLandmark(coordinator: scrollCoordinator) }
                        }
                        #endif
                    if event.volume > 0 && !usesReferenceMultiOutcomeLayout {
                        Text("\(MarketFormatting.compactUSD(event.volume)) Vol.")
                            .font(.caption.weight(.medium)).foregroundStyle(DSColor.textSecondary)
                    }
                    if let matchHeader {
                        EventDetailMatchScore(model: matchHeader) { showsStatsSheet = true }
                    }
                }
                .padding(.bottom, 16)
                pageContent(option)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .clipped()
        #if os(iOS)
        .overlay(alignment: .top) {
            if option == .market {
                EventDetailStickyHeader(coordinator: scrollCoordinator, enabled: tab == .market,
                                        content: compactHeader)
                    .zIndex(1)
                    .accessibilityIdentifier("event.detail.compactHeader")
            }
        }
        #endif
        .accessibilityIdentifier("event.detail.scroll")
    }

    @ViewBuilder private func pageContent(_ option: Tab) -> some View {
        switch option {
        case .chat:
            if let socialStrip { EventChatCommentsView(viewModel: socialStrip) }
        case .broadcast:
            if let broadcastURL {
                EsportsBroadcastPanel(stream: nil, imageURL: event.imageURL, broadcastURL: broadcastURL,
                                      isLive: currentMatch?.isLive == true, hasEnded: currentMatch?.ended == true)
            }
        case .market:
            MarketDetailProbabilityChart(markets: chartMarkets, includesAllOutcomes: plotsBothSides,
                                         isDataSourceReady: hasFinishedInitialEventLoad,
                                         refreshGeneration: refreshGeneration,
                                         eventChartStrategy: EventProbabilityChartStrategy(), eventID: event.id,
                                         showsCompactRangeRow: usesReferenceMultiOutcomeLayout)
                .padding(.horizontal, -20)
            if let socialStrip, case .loaded(let comments) = socialStrip.commentsState, !comments.isEmpty {
                discussionPreview(socialStrip)
                    .padding(.top, 28)
                    .padding(.bottom, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                outcomeSearchField
                EventDetailOutcomeList(markets: primaryMarkets, includesAllOutcomes: plotsBothSides,
                                       event: event, searchText: outcomeSearch,
                                       onMarketSelection: { selectedMarketID = $0.id }, onSelect: presentTrade)
            }
            .padding(.top, 12)
            marketGroupSections
            EventTopHoldersView(event: event)
                .padding(.top, 20)
            EventDetailRecommendations(event: event, refreshGeneration: refreshGeneration)
            RulesExpander(eventDescription: event.description, marketRules: marketRules,
                          marketContext: rulesContext, presentation: .inline)
                .padding(.top, 24)
        }
    }

    private func reloadEvent() async {
        guard let eventDetailLoader, !sourceEvent.slug.isEmpty else {
            hasFinishedInitialEventLoad = true
            return
        }
        eventRequest += 1
        let request = eventRequest
        defer {
            if request == eventRequest {
                hasFinishedInitialEventLoad = true
            }
        }
        guard let updated = try? await eventDetailLoader.execute(slug: sourceEvent.slug),
              !Task.isCancelled, request == eventRequest, updated.id == sourceEvent.id,
              !updated.markets.isEmpty else { return }
        refreshedEvent = updated
    }

    private var tabs: some View {
        #if canImport(UIKit)
        CapsuleSegmentControl(items: [.init(String(localized: "Market"))] + (socialStripFactory == nil ? [] : [
            .init(String(localized: "Chat"))
        ]) + (broadcastURL == nil ? [] : [.init(String(localized: "Broadcast"))]),
        selection: Binding(get: { pageTabs.firstIndex(of: tab) ?? 0 }, set: { index in
            guard pageTabs.indices.contains(index) else { return }
            tab = pageTabs[index]
        }), pageProgress: pageProgress)
        .fixedSize()
        #else
        HStack(spacing: 2) {
            tabButton("Market", .market)
            if socialStripFactory != nil { tabButton("Chat", .chat) }
        }
        .padding(2)
        .background(DSColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(DSColor.separator.opacity(0.6), lineWidth: 0.75))
        #endif
    }

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: event.title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            LiveEventLegend(markets: chartMarkets, includesAllOutcomes: plotsBothSides,
                            solidBadges: true, compact: true)
                .environment(\.probabilityStream, probabilityStream)
                .environment(\.isHomeFeedActive, backgroundLiveActive && tab == .market)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: EventDetailHeaderLayout.compactHeight, alignment: .leading)
        .background(DSColor.background)
    }

    private var navigationHeader: some View {
        ZStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .background(DSColor.background, in: Circle())
                        .overlay(Circle().strokeBorder(DSColor.separator, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
                HStack(spacing: 8) {
                    if pageTabs.count <= 2, let coordinator = liveActivityCoordinator {
                        let isTracking = coordinator.isTracking(event: event)
                        Button {
                            coordinator.toggle(event: event, focusMarket: explicitFocusMarket)
                        } label: {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isTracking ? DSColor.accent : DSColor.textPrimary)
                                .frame(width: 44, height: 44)
                                .background(DSColor.background, in: Circle())
                                .overlay(Circle().strokeBorder(isTracking ? DSColor.accent : DSColor.separator, lineWidth: isTracking ? 1.25 : 0.75))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isTracking ? "Stop Live Activity" : "Track in Dynamic Island")
                    }
                    moreMenu
                }
            }
            tabs
        }
        .frame(height: 44)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(DSColor.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DSColor.separator.opacity(0.5)).frame(height: 0.5)
        }
        .foregroundStyle(DSColor.textPrimary)
        .accessibilityIdentifier("event.detail.navigation")
    }

    private var observesMatch: Bool {
        EventSportsIdentity.isMatch(event) && event.gameID != nil && currentMatch?.ended != true
            && backgroundLiveActive
    }

    private func tabButton(_ title: LocalizedStringKey, _ option: Tab) -> some View {
        Button {
            tab = option
        } label: {
            Text(title).font(.subheadline.weight(.heavy)).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 36)
            .background(tab == option ? DSColor.surfaceElevated : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == option ? .isSelected : [])
    }

    private var moreMenu: some View {
        let saved = bookmarkedEventIDs.split(separator: ",").map(String.init)
        let isSaved = saved.contains(event.id)
        return Menu {
            if let coordinator = liveActivityCoordinator {
                let isTracking = coordinator.isTracking(event: event)
                Button(
                    isTracking ? "Stop Live Activity" : "Track in Dynamic Island",
                    systemImage: isTracking ? "antenna.radiowaves.left.and.right.slash" : "dot.radiowaves.left.and.right"
                ) {
                    coordinator.toggle(event: event, focusMarket: explicitFocusMarket)
                }
            }
            Button("Rules", systemImage: "doc.text") { showsRulesSheet = true }
            if matchHeader != nil {
                Button("Match statistics", systemImage: "list.bullet.rectangle") { showsStatsSheet = true }
            }
            if broadcastURL != nil {
                Button("Broadcast", systemImage: "play.rectangle") { tab = .broadcast }
            }
            Button(isSaved ? "Remove bookmark" : "Bookmark", systemImage: isSaved ? "bookmark.slash" : "bookmark") {
                bookmarkedEventIDs = (isSaved ? saved.filter { $0 != event.id } : saved + [event.id]).joined(separator: ",")
            }
            if let url = event.shareURL { ShareLink(item: url) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(DSColor.background, in: Circle())
                .overlay(Circle().strokeBorder(DSColor.separator, lineWidth: 0.75))
                .accessibilityLabel("More market options")
        }
    }

    @ViewBuilder
    private func discussionPreview(_ model: SocialStripViewModel) -> some View {
        if case .loaded(let comments) = model.commentsState, let comment = comments.first {
            Button {
                model.selectedTab = .comments
                tab = .chat
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Group {
                            if let commentCount = model.commentsTotalCount {
                                Text("\(commentCount.formatted(.number.notation(.compactName))) comments")
                            } else {
                                Text("Chat")
                            }
                        }
                        .font(.subheadline.bold())
                        Spacer()
                        Image(systemName: "bubble.left").font(.body).foregroundStyle(DSColor.textSecondary.opacity(0.75))
                    }
                    HStack(spacing: 8) {
                        CardIcon(url: comment.avatarURL, size: 24).clipShape(Circle())
                        Text(comment.authorName).fontWeight(.bold).lineLimit(1)
                            .foregroundStyle(DSColor.chartPrimary)
                            .frame(maxWidth: 130, alignment: .leading)
                        CommentPreviewHoldingBadge(comment: comment, viewModel: model)
                        Text(comment.body).foregroundStyle(DSColor.textSecondary).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.subheadline)
                }
                .padding(13)
                .frame(minHeight: 78)
                .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(DSColor.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("event.discussion.preview")
        }
    }

    private var outcomeSearchField: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.body)
                    .foregroundStyle(DSColor.textSecondary.opacity(0.7))
                TextField("Search...", text: $outcomeSearch)
                    .font(.body).tint(DSColor.accent)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .accessibilityLabel("Search outcomes")
                    .accessibilityIdentifier("event.outcomes.search")
                if !outcomeSearch.isEmpty {
                    Button { outcomeSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(DSColor.textSecondary)
                    }.buttonStyle(.plain).accessibilityLabel("Clear outcome search")
                }
            }
            .padding(.vertical, 8)
            Divider().overlay(DSColor.separator).padding(.horizontal, -20)
        }
    }

    /// Opens the mock trade sheet for `market`/`side` and still forwards to the
    /// caller-supplied `onSelect` hook, so any host that overrides it (e.g. tests) keeps
    /// seeing selection events.
    private func presentTrade(_ market: Market, _ side: Side) {
        selectedMarketID = market.id
        tradeContext = TradeSheetContext(market: market, side: side)
        onSelect(market, side)
    }

    /// The event's date and title, with its artwork aligned to the trailing edge.
    @ViewBuilder
    private var header: some View {
        if usesReferenceMultiOutcomeLayout {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    if let date = event.gameStartTime ?? event.endDate {
                        Text(date, format: .dateTime.weekday(.wide).month(.wide).day())
                            .lineLimit(1)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(DSColor.textSecondary.opacity(0.75))
                    }
                    Text(verbatim: event.title.uppercased())
                        .font(.system(size: 32, weight: .heavy).width(.condensed))
                        .foregroundStyle(DSColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let image = event.imageURL {
                    CardIcon(url: image, size: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DSColor.separator, lineWidth: 0.75))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    if let category = event.tags.first(where: { !$0.label.isEmpty && !["games", "all"].contains($0.slug.lowercased()) }) {
                        Text(category.label).lineLimit(1)
                    }
                    if let date = event.gameStartTime ?? event.endDate {
                        Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DSColor.textSecondary.opacity(0.75))
                HStack(alignment: .top, spacing: 12) {
                    Text(verbatim: event.title)
                        .font(.system(size: 26, weight: .heavy).width(.condensed))
                        .foregroundStyle(DSColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let image = event.imageURL {
                        CardIcon(url: image, size: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DSColor.separator, lineWidth: 0.75))
                    }
                }
            }
        }
    }

    /// One `MarketGroupSection` per classified group.
    @ViewBuilder
    private var marketGroupSections: some View {
        ForEach(additionalGroups, id: \.group) { entry in
            MarketGroupSection(group: entry.group, markets: entry.markets, eventID: event.id, event: event,
                               onMarketSelection: { selectedMarketID = $0.id }, onSelect: presentTrade)
                .padding(.top, 16)
        }
    }

}

private struct CommentPreviewHoldingBadge: View {
    let comment: Comment
    let viewModel: SocialStripViewModel

    @State private var topHolding: CommentHolding?

    var body: some View {
        Group {
            if let topHolding {
                let value = topHolding.currentValue.map(MarketFormatting.currency)
                    ?? MarketFormatting.compactShares(topHolding.size)
                Text("\(value) \(viewModel.candidateTitle(for: topHolding))")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(DSColor.chartPrimary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(DSColor.chartPrimary.opacity(0.1), in: Capsule())
                    .lineLimit(1)
                    .accessibilityIdentifier("event.discussion.preview.holding")
            }
        }
        .task(id: comment.id) {
            guard let proxyWallet = comment.proxyWallet else {
                topHolding = nil
                return
            }
            topHolding = nil
            let holdings = await viewModel.commenterHoldings(proxyWallet: proxyWallet)
            guard !Task.isCancelled else { return }
            topHolding = holdings.max { $0.size < $1.size }
        }
    }
}

#if DEBUG
private func _mkt(_ groupTitle: String, _ yes: Double, sportsType: String? = nil, question: String? = nil) -> Market {
    Market(id: groupTitle, question: question ?? "\(groupTitle) moneyline", slug: groupTitle,
           outcomes: [Outcome(id: "\(groupTitle):yes", title: "Yes", price: Decimal(yes)),
                      Outcome(id: "\(groupTitle):no", title: "No", price: Decimal(1 - yes))],
           volume: 0, liquidity: 0, endDate: nil, isResolved: false, imageURL: nil,
           sportsMarketType: sportsType, groupItemTitle: sportsType != nil ? groupTitle : nil,
           rules: "If \(groupTitle) wins, this market resolves \"Yes\". Otherwise \"No\".")
}

#Preview("Event detail — sports, in progress") {
    NavigationStack {
        EventDetailView(event: Event(
            id: "e1", title: "Argentina – Cabo Verde",
            slug: "arg-cvi", markets: [
                _mkt("Argentina", 0.86, sportsType: "moneyline"),
                _mkt("Cabo Verde", 0.043, sportsType: "moneyline"),
                _mkt("Argentina", 0.39, sportsType: "spreads", question: "Argentina -2.5"),
                _mkt("Cabo Verde", 0.62, sportsType: "spreads", question: "Cabo Verde +2.5")
            ], volume: 3_150_000, imageURL: nil,
            tags: [Tag(id: "wc", label: "World Cup", slug: "world-cup")],
            gameStartTime: .distantPast,
            description: "This event resolves based on the official FIFA World Cup bracket."
        ))
    }
}

#Preview("Event detail — binary market") {
    NavigationStack {
        EventDetailView(event: Event(
            id: "e2", title: "Will BTC hit $150k in 2026?",
            slug: "btc-150k", markets: [_mkt("Yes", 0.31)],
            volume: 820_000, imageURL: nil
        ))
    }
}
#endif
