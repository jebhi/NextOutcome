import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import LiveActivityDomain

struct SportsActivityView: View {
    let region: ActivityRegion
    let context: ActivityRenderContext

    var body: some View {
        if let sports = context.attributes.sports, let sportsState = context.state.sports {
            let model = SportsRenderModel(context: context, sports: sports, sportsState: sportsState)
            switch region {
            case .compactLeading:
                compactLeadingView(model)
            case .compactTrailing:
                compactTrailingView(model)
            case .minimal:
                minimalView(model)
            case .expandedLeading:
                expandedLeadingView(model)
            case .expandedTrailing:
                expandedTrailingView(model)
            case .expandedCenter:
                EmptyView()
            case .expandedBottom:
                expandedBottomView(model)
            case .lockScreen:
                lockScreenView(model)
            }
        } else {
            fallbackView
        }
    }

    static func keylineTint(for context: ActivityRenderContext) -> Color {
        guard let sports = context.attributes.sports, let sportsState = context.state.sports else {
            return ActivityPalette.accent
        }
        return SportsRenderModel.sideColor(for: sportsState.focus, in: sports)
    }

    // MARK: - Compact & Minimal Island

    @ViewBuilder
    private func compactLeadingView(_ model: SportsRenderModel) -> some View {
        if model.phase != .upcoming, let leftScore = model.leftScore, let rightScore = model.rightScore {
            HStack(spacing: 3) {
                Circle()
                    .fill(model.isStale ? ActivityPalette.textSecondary : model.leftColor)
                    .frame(width: 5, height: 5)
                Text(verbatim: "\(leftScore)–\(rightScore)")
                    .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                    .activityValue(isStale: model.isStale)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Circle()
                    .fill(model.isStale ? ActivityPalette.textSecondary : model.rightColor)
                    .frame(width: 5, height: 5)
            }
        } else if let matchup = model.compactMatchupCode {
            Text(verbatim: matchup)
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .activityValue(isStale: model.isStale)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        } else if let startDate = model.sportsState.startDate {
            Text(startDate, style: .time)
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .activityValue(isStale: model.isStale)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .environment(\.locale, model.language.locale)
        } else {
            Text(verbatim: "VS")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(ActivityPalette.textSecondary)
        }
    }

    private func compactTrailingView(_ model: SportsRenderModel) -> some View {
        HStack(spacing: 3) {
            Text(verbatim: ActivityFormat.percent(model.focusChance))
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .activityValue(isStale: model.isStale, color: model.focusColor)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            ActivityChanceRing(
                probability: model.focusChance,
                tint: model.isStale ? ActivityPalette.textSecondary : model.focusColor,
                lineWidth: 2,
                showsNumber: false
            )
            .frame(width: 12, height: 12)
        }
    }

    private func minimalView(_ model: SportsRenderModel) -> some View {
        ActivityChanceRing(
            probability: model.focusChance,
            tint: model.isStale ? ActivityPalette.textSecondary : model.focusColor,
            lineWidth: 2.5,
            showsNumber: true
        )
        .frame(width: 22, height: 22)
    }

    // MARK: - Expanded Island

    private func expandedLeadingView(_ model: SportsRenderModel) -> some View {
        headerSummaryText(model, compact: true)
            .font(ActivityType.header)
            .foregroundStyle(ActivityPalette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .environment(\.locale, model.language.locale)
    }

    @ViewBuilder
    private func expandedTrailingView(_ model: SportsRenderModel) -> some View {
        Group {
            switch model.phase {
            case .live:
                ActivityLiveBadge(language: model.language, isStale: model.isStale)
                    .fixedSize()
            case .upcoming:
                if let startDate = model.sportsState.startDate {
                    Text(startDate, style: .time)
                        .font(ActivityType.header)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                } else {
                    Text(verbatim: model.language.text("Upcoming", "未开赛"))
                        .font(ActivityType.header)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                }
            case .awaitingResult:
                Text(verbatim: model.language.text("Review", "待结算"))
                    .font(ActivityType.header)
                    .foregroundStyle(ActivityPalette.caution)
                    .lineLimit(1)
            case .resolved:
                Text(verbatim: model.language.text("Final", "完赛"))
                    .font(ActivityType.header)
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
            case .unavailable:
                EmptyView()
            }
        }
        .environment(\.locale, model.language.locale)
    }

    private func expandedBottomView(_ model: SportsRenderModel) -> some View {
        VStack(spacing: 6) {
            scoreboardView(model, compact: true)
            oddsBarView(model, height: 5)
            ActivityDivider()
            bottomRowView(model, font: ActivityType.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.locale, model.language.locale)
    }

    // MARK: - Lock Screen Card

    private func lockScreenView(_ model: SportsRenderModel) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                headerSummaryText(model, compact: false)
                    .font(ActivityType.header)
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 6)
                expandedTrailingView(model)
            }
            scoreboardView(model, compact: false)
            oddsBarView(model, height: 6)
            ActivityDivider()
            bottomRowView(model, font: ActivityType.status)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.locale, model.language.locale)
    }

    // MARK: - Header & Scoreboard

    @ViewBuilder
    private func headerSummaryText(_ model: SportsRenderModel, compact: Bool) -> some View {
        if model.phase == .upcoming,
           model.headerDetail(compact: compact) == nil,
           let startDate = model.sportsState.startDate,
           !compact {
            Text(verbatim: model.leagueLabel + " · ") + Text(startDate, style: .time)
        } else {
            Text(verbatim: model.headerString(compact: compact))
        }
    }

    private func scoreboardView(_ model: SportsRenderModel, compact: Bool) -> some View {
        HStack(alignment: .center, spacing: compact ? 6 : 10) {
            teamSideView(model, isLeft: true, compact: compact)
                .frame(maxWidth: .infinity, alignment: .leading)

            centerColumn(model, compact: compact)
                .fixedSize()

            teamSideView(model, isLeft: false, compact: compact)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func teamSideView(_ model: SportsRenderModel, isLeft: Bool, compact: Bool) -> some View {
        let side = isLeft ? model.leftSide : model.rightSide
        let team = isLeft ? model.leftTeam : model.rightTeam
        let score = isLeft ? model.leftScore : model.rightScore
        let chance = isLeft ? model.leftChance : model.rightChance
        let color = isLeft ? model.leftColor : model.rightColor
        let isWinner = model.resolvedWinner == side
        let isDimmed = model.resolvedWinner != nil && model.resolvedWinner != side
        let logoSize: CGFloat = compact ? 26 : 32
        let displayName = model.displayTeamName(for: team)

        return HStack(alignment: .center, spacing: compact ? 6 : 8) {
            if isLeft {
                teamLogoBadge(team: team, color: color, size: logoSize, isDimmed: isDimmed, isStale: model.isStale)
                teamIdentityColumn(
                    name: displayName,
                    chance: chance,
                    color: color,
                    alignment: .leading,
                    isWinner: isWinner,
                    isDimmed: isDimmed,
                    isStale: model.isStale,
                    showsChanceSubline: !model.usesChanceAsHero,
                    compact: compact
                )
                Spacer(minLength: 2)
                heroMetricText(
                    score: score,
                    chance: chance,
                    color: color,
                    useChanceAsHero: model.usesChanceAsHero,
                    isDimmed: isDimmed,
                    isStale: model.isStale,
                    compact: compact
                )
            } else {
                heroMetricText(
                    score: score,
                    chance: chance,
                    color: color,
                    useChanceAsHero: model.usesChanceAsHero,
                    isDimmed: isDimmed,
                    isStale: model.isStale,
                    compact: compact
                )
                Spacer(minLength: 2)
                teamIdentityColumn(
                    name: displayName,
                    chance: chance,
                    color: color,
                    alignment: .trailing,
                    isWinner: isWinner,
                    isDimmed: isDimmed,
                    isStale: model.isStale,
                    showsChanceSubline: !model.usesChanceAsHero,
                    compact: compact
                )
                teamLogoBadge(team: team, color: color, size: logoSize, isDimmed: isDimmed, isStale: model.isStale)
            }
        }
    }

    @ViewBuilder
    private func teamLogoBadge(
        team: SportsAttributes.Team,
        color: Color,
        size: CGFloat,
        isDimmed: Bool,
        isStale: Bool
    ) -> some View {
        let tint = isStale ? ActivityPalette.textSecondary : color
        ZStack {
            Circle()
                .fill(tint.opacity(0.18))
            Circle()
                .strokeBorder(tint.opacity(0.45), lineWidth: 1)
            #if canImport(UIKit)
            if let data = team.logoData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.14)
            } else {
                Text(verbatim: String(team.abbreviation.prefix(3)))
                    .font(.system(size: size * 0.36, weight: .heavy))
                    .foregroundStyle(ActivityPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
            }
            #else
            Text(verbatim: String(team.abbreviation.prefix(3)))
                .font(.system(size: size * 0.36, weight: .heavy))
                .foregroundStyle(ActivityPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 2)
            #endif
        }
        .frame(width: size, height: size)
        .opacity(isDimmed ? 0.45 : 1)
    }

    private func teamIdentityColumn(
        name: String,
        chance: Double?,
        color: Color,
        alignment: HorizontalAlignment,
        isWinner: Bool,
        isDimmed: Bool,
        isStale: Bool,
        showsChanceSubline: Bool,
        compact: Bool
    ) -> some View {
        let titleText = isWinner
            ? (alignment == .leading ? "▶ \(name)" : "\(name) ◀")
            : name

        return VStack(alignment: alignment, spacing: 1) {
            Text(verbatim: titleText)
                .font(.system(size: compact ? 13 : 14.5, weight: .bold))
                .foregroundStyle(ActivityPalette.textPrimary)
                .opacity(isDimmed ? 0.5 : 1)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            if showsChanceSubline {
                Text(verbatim: ActivityFormat.percent(chance))
                    .font(.system(size: compact ? 11.5 : 13, weight: .bold).monospacedDigit())
                    .activityValue(isStale: isStale, color: color)
                    .contentTransition(.numericText())
                    .lineLimit(1)
            }
        }
    }

    private func heroMetricText(
        score: Int?,
        chance: Double?,
        color: Color,
        useChanceAsHero: Bool,
        isDimmed: Bool,
        isStale: Bool,
        compact: Bool
    ) -> some View {
        let font: Font = useChanceAsHero
            ? .system(size: compact ? 19 : 24, weight: .heavy).monospacedDigit()
            : .system(size: compact ? 22 : 28, weight: .heavy).monospacedDigit()

        return Group {
            if useChanceAsHero {
                Text(verbatim: ActivityFormat.percent(chance))
                    .font(font)
                    .activityValue(isStale: isStale, color: color)
            } else {
                Text(verbatim: score.map(String.init) ?? "—")
                    .font(font)
                    .activityValue(isStale: isStale)
                    .opacity(isDimmed ? 0.5 : 1)
            }
        }
        .contentTransition(.numericText())
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func centerColumn(_ model: SportsRenderModel, compact: Bool) -> some View {
        let isDrawWinner = model.resolvedWinner == .draw
        return VStack(spacing: 2) {
            if model.usesChanceAsHero {
                Text(verbatim: "VS")
                    .font(.system(size: compact ? 10.5 : 12, weight: .bold))
                    .foregroundStyle(ActivityPalette.textSecondary)
            } else {
                Text(verbatim: "–")
                    .font(.system(size: compact ? 14 : 16, weight: .semibold))
                    .foregroundStyle(ActivityPalette.textSecondary.opacity(0.65))
            }

            if model.sports.hasDraw {
                Text(verbatim: "\(model.language.text("Draw", "平")) \(ActivityFormat.percent(model.drawChance))")
                    .font(.system(size: compact ? 9.5 : 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isDrawWinner ? ActivityPalette.textPrimary : ActivityPalette.textSecondary)
                    .contentTransition(.numericText())
                    .padding(.horizontal, compact ? 4 : 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(ActivityPalette.raised))
            }
        }
    }

    private func oddsBarView(_ model: SportsRenderModel, height: CGFloat) -> some View {
        let staleOpacity = model.isStale ? 0.6 : 1.0
        var segments: [ActivitySegmentBar.Segment] = []
        if let leftChance = model.leftChance {
            segments.append(.init(value: leftChance, color: model.leftColor.opacity(staleOpacity)))
        }
        if model.sports.hasDraw, let drawChance = model.drawChance {
            segments.append(.init(value: drawChance, color: ActivityPalette.textSecondary.opacity(0.65 * staleOpacity)))
        }
        if let rightChance = model.rightChance {
            segments.append(.init(value: rightChance, color: model.rightColor.opacity(staleOpacity)))
        }
        return ActivitySegmentBar(segments, height: height)
    }

    private func bottomRowView(_ model: SportsRenderModel, font: Font) -> some View {
        HStack(alignment: .center, spacing: 8) {
            bottomStatusContent(model, font: font)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 4)

            if let position = context.state.position {
                positionPill(position, language: model.language, isStale: model.isStale)
                    .layoutPriority(1)
            }
        }
    }

    @ViewBuilder
    private func bottomStatusContent(_ model: SportsRenderModel, font: Font) -> some View {
        if model.isStale && (model.phase == .live || model.phase == .awaitingResult) {
            ActivityStaleNote(language: model.language, updatedAt: context.state.updatedAt)
        } else {
            switch model.phase {
            case .upcoming:
                if let startDate = model.sportsState.startDate, startDate > context.state.updatedAt {
                    (Text(verbatim: model.language.text("Starts in ", "距开赛 "))
                        + Text(timerInterval: context.state.updatedAt...startDate, countsDown: true))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textPrimary)
                } else {
                    Text(verbatim: SportsRenderModel.nonEmpty(model.sportsState.statusText) ?? model.language.text("Upcoming", "即将开始"))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textSecondary)
                }
            case .live:
                Text(verbatim: model.liveSummaryText)
                    .font(font)
                    .activityValue(isStale: model.isStale)
                    .contentTransition(.numericText())
            case .awaitingResult:
                Text(verbatim: SportsRenderModel.nonEmpty(model.sportsState.statusText) ?? model.language.text("Awaiting official result", "等待官方赛果"))
                    .font(font)
                    .foregroundStyle(ActivityPalette.caution)
            case .resolved:
                Text(verbatim: model.resolvedSummaryText)
                    .font(font)
                    .foregroundStyle(ActivityPalette.textPrimary)
            case .unavailable:
                Text(verbatim: model.language.text("Market data unavailable", "暂无盘口数据"))
                    .font(font)
                    .foregroundStyle(ActivityPalette.textSecondary)
            }
        }
    }

    private func positionPill(_ position: ActivityPosition, language: ActivityLanguage, isStale: Bool) -> some View {
        ActivityPill(fill: ActivityPalette.raised, foreground: ActivityPalette.textPrimary) {
            Text(verbatim: language.text("My ", "持仓 ") + position.sideLabel)
            if let profit = position.profitUSD, profit.isFinite {
                Text(verbatim: ActivityFormat.signedUSD(profit))
                    .activityValue(
                        isStale: isStale,
                        color: profit >= 0 ? ActivityPalette.positive : ActivityPalette.negative
                    )
                    .contentTransition(.numericText())
            } else {
                Text(verbatim: ActivityFormat.assetPrice(position.costUSD))
                    .activityValue(isStale: isStale)
                    .contentTransition(.numericText())
            }
        }
    }

    // MARK: - Fallback

    @ViewBuilder
    private var fallbackView: some View {
        let language = context.language
        switch region {
        case .compactLeading:
            Text(verbatim: language.text("LIVE", "赛事"))
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(ActivityPalette.textPrimary)
        case .compactTrailing:
            Text(verbatim: "—")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(ActivityPalette.textSecondary)
        case .minimal:
            ActivityChanceRing(probability: nil, tint: ActivityPalette.accent, lineWidth: 2.5, showsNumber: true)
                .frame(width: 22, height: 22)
        case .expandedLeading:
            Text(verbatim: language.text("SPORTS", "体育"))
                .font(ActivityType.header)
                .foregroundStyle(ActivityPalette.textSecondary)
                .lineLimit(1)
        case .expandedTrailing:
            EmptyView()
        case .expandedCenter:
            EmptyView()
        case .expandedBottom:
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: context.attributes.title)
                    .font(ActivityType.caption)
                    .foregroundStyle(ActivityPalette.textPrimary)
                    .lineLimit(2)
                ActivityDivider()
                fallbackBottomRow(language: language, font: ActivityType.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .lockScreen:
            VStack(alignment: .leading, spacing: 10) {
                ActivityHeaderRow {
                    Text(verbatim: language.text("SPORTS", "体育"))
                }
                Text(verbatim: context.attributes.title)
                    .font(ActivityType.status)
                    .foregroundStyle(ActivityPalette.textPrimary)
                    .lineLimit(2)
                ActivityDivider()
                fallbackBottomRow(language: language, font: ActivityType.status)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fallbackBottomRow(language: ActivityLanguage, font: Font) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: language.text("Market data unavailable", "暂无盘口数据"))
                .font(font)
                .foregroundStyle(ActivityPalette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let position = context.state.position {
                positionPill(position, language: language, isStale: context.isStale)
                    .layoutPriority(1)
            }
        }
    }
}

private struct SportsRenderModel {
    let sports: SportsAttributes
    let sportsState: SportsActivityState
    let phase: MarketActivityState.Phase
    let language: ActivityLanguage
    let isStale: Bool

    let leftSide: ActivitySide
    let rightSide: ActivitySide
    let leftTeam: SportsAttributes.Team
    let rightTeam: SportsAttributes.Team
    let leftScore: Int?
    let rightScore: Int?
    let leftColor: Color
    let rightColor: Color

    let focusSide: ActivitySide
    let focusChance: Double?
    let focusColor: Color

    let leftChance: Double?
    let rightChance: Double?
    let drawChance: Double?

    init(context: ActivityRenderContext, sports: SportsAttributes, sportsState: SportsActivityState) {
        self.sports = sports
        self.sportsState = sportsState
        self.phase = context.state.phase
        self.language = context.language
        self.isStale = context.isStale

        let left = sports.leftSide
        let right = sports.rightSide
        self.leftSide = left
        self.rightSide = right
        self.leftTeam = sports.team(left) ?? (sports.homeOnLeft ? sports.home : sports.away)
        self.rightTeam = sports.team(right) ?? (sports.homeOnLeft ? sports.away : sports.home)
        self.leftScore = Self.score(for: left, in: sportsState)
        self.rightScore = Self.score(for: right, in: sportsState)
        self.leftColor = Self.sideColor(for: left, in: sports)
        self.rightColor = Self.sideColor(for: right, in: sports)

        let focus = sportsState.focus
        self.focusSide = focus
        self.focusChance = sportsState.chances[focus]
        self.focusColor = Self.sideColor(for: focus, in: sports)

        self.leftChance = sportsState.chances[left]
        self.rightChance = sportsState.chances[right]
        self.drawChance = sports.hasDraw ? sportsState.chances[.draw] : nil
    }

    var usesChanceAsHero: Bool {
        phase == .upcoming && leftScore == nil && rightScore == nil
    }

    var resolvedWinner: ActivitySide? {
        phase == .resolved ? sportsState.winner : nil
    }

    func displayTeamName(for team: SportsAttributes.Team) -> String {
        if let name = Self.nonEmpty(team.name) { return name }
        return Self.nonEmpty(team.abbreviation) ?? "—"
    }

    var compactMatchupCode: String? {
        let leftCode = Self.compactCode(leftTeam.abbreviation)
        let rightCode = Self.compactCode(rightTeam.abbreviation)
        guard !leftCode.isEmpty, !rightCode.isEmpty else { return nil }
        return "\(leftCode)·\(rightCode)"
    }

    var leagueLabel: String {
        Self.nonEmpty(sports.league) ?? (sports.isEsports ? language.text("ESPORTS", "电竞") : language.text("SPORTS", "体育"))
    }

    func headerDetail(compact: Bool) -> String? {
        switch phase {
        case .live:
            let parts = [Self.nonEmpty(sportsState.periodText), Self.nonEmpty(sportsState.clockText)].compactMap { $0 }
            if !parts.isEmpty {
                return parts.joined(separator: compact ? " " : " · ")
            }
            return Self.nonEmpty(sportsState.statusText)
        case .upcoming:
            return Self.nonEmpty(sportsState.statusText) ?? Self.nonEmpty(sportsState.periodText)
        case .awaitingResult:
            return Self.nonEmpty(sportsState.statusText)
                ?? Self.nonEmpty(sportsState.periodText)
                ?? language.text("Full Time", "待结算")
        case .resolved:
            return Self.nonEmpty(sportsState.statusText) ?? language.text("Final", "完赛")
        case .unavailable:
            return Self.nonEmpty(sportsState.statusText)
        }
    }

    func headerString(compact: Bool) -> String {
        if let detail = headerDetail(compact: compact) {
            return "\(leagueLabel) · \(detail)"
        }
        return leagueLabel
    }

    var liveSummaryText: String {
        if let leftScore, let rightScore {
            if leftScore != rightScore {
                let leaderSide = leftScore > rightScore ? leftSide : rightSide
                let leaderTeam = leaderSide == leftSide ? leftTeam : rightTeam
                let leaderName = displayTeamName(for: leaderTeam)
                let base = language.text("\(leaderName) leads", "\(leaderName) 领先")
                if let leaderChance = sportsState.chances[leaderSide] {
                    return "\(base) · \(ActivityFormat.percent(leaderChance))"
                }
                if sports.isEsports, let period = Self.nonEmpty(sportsState.periodText) {
                    return "\(base) · \(period)"
                }
                return base
            } else {
                let tied = language.text("Tied \(leftScore)–\(rightScore)", "战平 \(leftScore)–\(rightScore)")
                if let leftChance, let rightChance, abs(leftChance - rightChance) >= 0.02 {
                    let favTeam = leftChance > rightChance ? leftTeam : rightTeam
                    let favChance = max(leftChance, rightChance)
                    return "\(tied) · \(displayTeamName(for: favTeam)) \(ActivityFormat.percent(favChance))"
                }
                if sports.isEsports, let period = Self.nonEmpty(sportsState.periodText) {
                    return "\(tied) · \(period)"
                }
                return tied
            }
        }

        if let leftChance, let rightChance {
            let favSide = leftChance >= rightChance ? leftSide : rightSide
            let favTeam = favSide == leftSide ? leftTeam : rightTeam
            let favName = displayTeamName(for: favTeam)
            let favPercent = ActivityFormat.percent(max(leftChance, rightChance))
            if sports.isEsports, let period = Self.nonEmpty(sportsState.periodText) {
                return "\(period) · \(favName) \(favPercent)"
            }
            return "\(language.text("\(favName) favored", "\(favName) 占优")) · \(favPercent)"
        }

        return Self.nonEmpty(sportsState.periodText)
            ?? Self.nonEmpty(sportsState.statusText)
            ?? language.text("In progress", "进行中")
    }

    var resolvedSummaryText: String {
        if let winner = sportsState.winner {
            if winner == .draw {
                return language.text("Final · Draw", "完赛 · 平局")
            }
            if let winTeam = sports.team(winner) {
                let name = displayTeamName(for: winTeam)
                return language.text("Final · \(name) won", "完赛 · \(name) 胜")
            }
        }
        return Self.nonEmpty(sportsState.statusText) ?? language.text("Final", "完赛")
    }

    static func score(for side: ActivitySide, in sportsState: SportsActivityState) -> Int? {
        switch side {
        case .home: sportsState.homeScore
        case .away: sportsState.awayScore
        case .draw: nil
        }
    }

    static func sideColor(for side: ActivitySide, in sports: SportsAttributes) -> Color {
        switch side {
        case .draw:
            return ActivityPalette.textSecondary
        case .home, .away:
            let team = sports.team(side)
            let isLeft = (side == sports.leftSide)
            let fallback = isLeft ? ActivityPalette.accent : ActivityPalette.positive
            if !isLeft,
               let leftHex = normalizedHex(sports.team(sports.leftSide)?.colorHex),
               let rightHex = normalizedHex(team?.colorHex),
               leftHex == rightHex {
                return fallback
            }
            return ActivityPalette.team(team?.colorHex, fallback: fallback)
        }
    }

    static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func compactCode(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(4))
    }

    private static func normalizedHex(_ hex: String?) -> String? {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "").uppercased(),
              raw.count == 6 else {
            return nil
        }
        return raw
    }
}
