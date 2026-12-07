//
//  EsportsMatchCard.swift
//  NextOutcome
//
//  Created by Sok Pich on 14/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// Match header followed by team rows using the shared sports feed layout.
struct EsportsMatchCard: View {
    /// The match event.
    private let sourceEvent: Event
    @State private var liveQuotes: [String: Decimal] = [:]
    @Environment(\.previewPurchase) private var purchase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var event: Event { sourceEvent.repriced(liveQuotes) }
    private var watchedMarkets: [Market] {
        EsportsMatchInfo(event: sourceEvent, result: result, league: league).moneyline.map { [$0] } ?? []
    }
    /// The live result, when loaded.
    let result: GameResult?
    /// The match's game, from the fetched catalogue.
    let league: EsportsLeague?
    /// Locally-bookmarked event ids (visual only, matching web's bookmark icon).
    @AppStorage("esports.bookmarks") private var bookmarksData = Data()

    init(event: Event, result: GameResult?, league: EsportsLeague?) {
        self.sourceEvent = event
        self.result = result ?? event.initialResult
        self.league = league
    }

    var body: some View {
        let info = EsportsMatchInfo(event: event, result: result, league: league)
        VStack(alignment: .leading, spacing: DSLayout.spacing) {
            HostedNavigationLink(value: event.withGameResult(result)) {
                VStack(alignment: .leading, spacing: 4) {
                    EventNameMarquee(
                        title: info.title.map { "\($0.homeTeam) vs \($0.awayTeam)" } ?? event.title,
                        font: .headline
                    )
                    HStack(spacing: 5) {
                        if result?.ended == true || event.isEnded { Text("Final") }
                        else if result?.live == true || event.isLive { Text("LIVE").foregroundStyle(DSColor.negative) }
                        else if let start = event.gameStartTime { Text(start, format: .dateTime.hour().minute()) }
                        if let league { Text(league.name) }
                    }.font(.caption).foregroundStyle(DSColor.textSecondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("home.event.\(sourceEvent.id)")
            VStack(spacing: SportsFeedLayout.rowGap) {
                teamRow(info.home, in: info)
                teamRow(info.away, in: info)
            }
        }
        .padding(.horizontal, SportsFeedLayout.contentInset)
        .padding(.vertical, DSLayout.margin)
        .overlay(alignment: .bottom) { Divider() }
        .contextMenu {
            Button { toggleBookmark() } label: {
                Label(isBookmarked ? "Remove bookmark" : "Bookmark",
                      systemImage: isBookmarked ? "bookmark.slash" : "bookmark")
            }
        }
        .livePrices(markets: watchedMarkets, prices: $liveQuotes)
    }

    @ViewBuilder
    private func teamRow(_ team: EsportsMatchInfo.Team, in info: EsportsMatchInfo) -> some View {
        if let row = info.previewRow(for: team), let outcome = row.outcome {
            let color = MarketQuoteColor.color(market: row.market, outcome: outcome, teamColorHex: team.colorHex)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSLayout.spacingSmall))
                : AnyLayout(HStackLayout(spacing: DSLayout.spacing))
            layout {
                HostedNavigationLink(value: event.withGameResult(result)) {
                    HStack(spacing: DSLayout.spacingMedium) {
                        EsportsTeamLogo(url: team.logoURL, name: team.name)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(team.name).font(.subheadline.bold()).foregroundStyle(DSColor.textPrimary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            PreviewProbabilityBar(fraction: row.quote.probability, color: color, height: 2)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                SportsProbabilityQuote(price: outcome.price, color: color, score: team.seriesScore,
                                       usesTeamFill: true, showsOdds: false,
                                       onSelect: quotePreviewPurchaseAction(for: row, purchase: purchase))
                    .disabled(purchase == nil || !row.canPurchase)
                    .accessibilityLabel(team.name)
                    .accessibilityIdentifier("preview.buy.esports.\(outcome.id)")
            }
            .frame(minHeight: 44)
            .buttonStyle(.plain)
        }
    }

    // MARK: bookmarks (local only)

    private var bookmarks: Set<String> {
        (try? JSONDecoder().decode(Set<String>.self, from: bookmarksData)) ?? []
    }

    private var isBookmarked: Bool { bookmarks.contains(event.id) }

    private func toggleBookmark() {
        var set = bookmarks
        if !set.insert(event.id).inserted { set.remove(event.id) }
        bookmarksData = (try? JSONEncoder().encode(set)) ?? Data()
    }
}
