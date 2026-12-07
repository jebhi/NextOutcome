//
//  EsportsHeroCard.swift
//  NextOutcome
//
//  Created by Sok Pich on 14/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// One page of the Esports hub's hero carousel: the live stream (or artwork), the match
/// status line, both team rows with probability quotes, team purchase keys, and the live-trades ticker.
struct EsportsHeroCard: View {
    /// The match event.
    private let sourceEvent: Event
    @State private var liveQuotes: [String: Decimal] = [:]
    private var event: Event { sourceEvent.repriced(liveQuotes) }
    private var watchedMarkets: [Market] {
        EsportsMatchInfo(event: sourceEvent, result: result, league: league).moneyline.map { [$0] } ?? []
    }
    @Environment(\.previewPurchase) private var purchase
    /// The live result, when loaded.
    let result: GameResult?
    /// The confirmed-live broadcast to embed, if any.
    let stream: EsportsStream?
    /// Recent trades for the ticker, newest first.
    let trades: [ActivityTrade]
    /// The match's game, from the fetched catalogue.
    let league: EsportsLeague?

    private var info: EsportsMatchInfo { EsportsMatchInfo(event: event, result: result, league: league) }

    /// DEBUG-only `-forceTwitchChannel <name>` launch argument, for verifying the embed
    /// plays against a channel that's currently broadcasting.
    static var channelOverride: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-forceTwitchChannel"), args.count > index + 1 {
            return args[index + 1]
        }
        #endif
        return nil
    }

    init(event: Event, result: GameResult?, stream: EsportsStream?, trades: [ActivityTrade], league: EsportsLeague?) { self.sourceEvent = event; self.result = result; self.stream = stream; self.trades = trades; self.league = league }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                EsportsStreamView(
                    stream: Self.channelOverride.map { EsportsStream.twitch(channel: $0) } ?? stream,
                    imageURL: event.imageURL
                )
                if result?.live == true {
                    StatusBadge("LIVE", color: DSColor.negative)
                        .padding(DSLayout.spacingSmall)
                }
            }

            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                statusLine
                EventNameMarquee(title: matchTitleText, font: DSFont.title)

                teamRow(info.home)
                teamRow(info.away)
                outcomeRow
            }
            .padding(DSLayout.margin)

            if !trades.isEmpty {
                EsportsTradeTicker(trades: trades)
                    .padding(.horizontal, DSLayout.margin)
                    .padding(.vertical, DSLayout.spacingSmall)
            }
        }
        .background(DSColor.surface.opacity(0.75))
        .clipShape(RoundedRectangle(cornerRadius: DSLayout.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DSLayout.cardRadius)
                .strokeBorder(DSColor.surfaceElevated, lineWidth: 1)
        )
        .livePrices(markets: watchedMarkets, prices: $liveQuotes)
    }

    /// "Game 2 of 3 · $88.9K vol · League of Legends", matching web's status strip.
    private var statusLine: some View {
        HStack(spacing: DSLayout.spacingSmall) {
            if result?.live == true {
                Circle().fill(DSColor.negative).frame(width: 6, height: 6)
                Text(EsportsHubViewModel.gameProgressLabel(period: result?.period) ?? "Live")
                    .font(DSFont.caption.bold())
                    .foregroundStyle(DSColor.negative)
            } else if let start = event.gameStartTime {
                Text(start, format: .dateTime.hour().minute())
                    .font(DSFont.caption.bold())
                    .foregroundStyle(DSColor.textSecondary)
            }
            Text("\(MarketFormatting.compactUSD(event.volume)) Vol")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
                .rollingNumber(event.volume)
            if let league = info.league {
                Text(league.name)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
        }
    }

    /// "LUA Gaming vs FALKE Esports".
    private var matchTitleText: String {
        guard let title = info.title else { return event.title }
        return "\(title.homeTeam) vs \(title.awayTeam)"
    }

    /// One team's row with its logo, name, live score, and probability quote.
    private func teamRow(_ team: EsportsMatchInfo.Team) -> some View {
        HStack(spacing: DSLayout.spacingMedium) {
            EsportsTeamLogo(url: team.logoURL, name: team.name, size: 34)
            Text(team.name)
                .font(DSFont.subheadline.bold())
                .foregroundStyle(DSColor.textPrimary)
                .lineLimit(1)
            Spacer()
            if let score = team.seriesScore, result?.live == true || result?.ended == true {
                Text("\(score)")
                    .font(DSFont.subheadline.bold())
                    .foregroundStyle(DSColor.textPrimary)
            }
            if let price = team.price {
                let color = Color(hexString: team.colorHex) ?? ProbabilityColor.color(MarketFormatting.fraction(price))
                let row = info.previewRow(for: team)
                ProbabilityQuoteColumns(price: price, solidColor: color, showsBorder: false, onSelect: row.flatMap {
                    quotePreviewPurchaseAction(for: $0, purchase: purchase)
                })
                    .disabled(purchase == nil || row?.canPurchase != true)
                    .accessibilityIdentifier("preview.buy.esports.\(team.outcome?.id ?? team.name)")
                    .font(DSFont.headline.bold())
            }
        }
    }

    /// Both team keys open the shared purchase window for their exact outcome.
    private var outcomeRow: some View {
        HStack(spacing: DSLayout.spacingSmall) {
            outcomeButton(info.home)
            outcomeButton(info.away)
        }
    }

    @ViewBuilder
    private func outcomeButton(_ team: EsportsMatchInfo.Team) -> some View {
        let color = Color(hexString: team.colorHex) ?? ProbabilityColor.color(MarketFormatting.fraction(team.price ?? 0))
        let row = info.previewRow(for: team)
        ProbabilityButton(price: team.price, color: color, title: team.name, action: row.flatMap {
            quotePreviewPurchaseAction(for: $0, purchase: purchase)
        })
        .disabled(purchase == nil || row?.canPurchase != true)
        .accessibilityIdentifier("preview.buy.esports.hero.\(team.outcome?.id ?? team.name)")
        .frame(maxWidth: .infinity)
    }
}

/// A team's circular logo with an initial placeholder, shared by hero and list cards.
struct EsportsTeamLogo: View {
    let url: URL?
    let name: String
    var size: CGFloat = 28

    var body: some View {
        CachedRemoteImage(url: url, maxPointSize: size) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Circle()
                .fill(DSColor.surfaceElevated)
                .overlay(
                    Text(name.prefix(1))
                        .font(DSFont.caption.bold())
                        .foregroundStyle(DSColor.textSecondary)
                )
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
