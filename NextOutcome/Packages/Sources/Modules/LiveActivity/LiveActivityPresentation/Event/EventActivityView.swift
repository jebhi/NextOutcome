import Foundation
import SwiftUI
import LiveActivityDomain

/// Flighty-inspired Live Activity & Dynamic Island presentation for standard prediction
/// events, supporting both binary (Yes/No) markets and multi-outcome leaderboards.
struct EventActivityView: View {
    let region: ActivityRegion
    let context: ActivityRenderContext

    static func keylineTint(for context: ActivityRenderContext) -> Color {
        ActivityPalette.accent
    }

    private var attributes: MarketActivityAttributes { context.attributes }
    private var state: MarketActivityState { context.state }
    private var eventState: EventActivityState? { state.event }
    private var language: ActivityLanguage { context.language }
    private var focus: EventOutcomeLine? { eventState?.focus }

    private var isMultiOutcome: Bool {
        attributes.event?.isMultiOutcome ?? ((eventState?.outcomes.count ?? 0) > 1)
    }

    private var validHistory: [Double] {
        (eventState?.history ?? []).filter(\.isFinite)
    }

    var body: some View {
        switch region {
        case .compactLeading:
            compactLeadingView
        case .compactTrailing:
            compactTrailingView
        case .minimal:
            minimalView
        case .expandedLeading:
            expandedLeadingView
        case .expandedTrailing:
            expandedTrailingView
        case .expandedCenter:
            EmptyView()
        case .expandedBottom:
            expandedBottomView
        case .lockScreen:
            lockScreenView
        }
    }

    // MARK: - Compact & Minimal Island

    private var compactLeadingView: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(context.isStale ? ActivityPalette.textSecondary : ActivityPalette.accent)
                .frame(width: 6, height: 6)
            Text(verbatim: compactFocusLabel)
                .font(ActivityType.compact)
                .lineLimit(1)
                .activityValue(isStale: context.isStale)
        }
    }

    private var compactTrailingView: some View {
        HStack(spacing: 3) {
            Text(verbatim: ActivityFormat.percent(focus?.chance))
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .activityValue(isStale: context.isStale, color: ActivityPalette.accent)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            ActivityChanceRing(
                probability: focus?.chance,
                tint: context.isStale ? ActivityPalette.textSecondary : ActivityPalette.accent,
                lineWidth: 2,
                showsNumber: false
            )
            .frame(width: 12, height: 12)
        }
    }

    private var minimalView: some View {
        ActivityChanceRing(
            probability: focus?.chance,
            tint: ActivityPalette.accent,
            lineWidth: 2.5,
            showsNumber: true
        )
        .frame(width: 22, height: 22)
    }

    // MARK: - Expanded Island

    @ViewBuilder
    private var expandedLeadingView: some View {
        if state.phase == .live {
            ActivityLiveBadge(language: language, isStale: context.isStale)
                .fixedSize()
        } else {
            Text(verbatim: phaseBadgeText)
                .font(ActivityType.header)
                .foregroundStyle(state.phase == .awaitingResult ? ActivityPalette.caution : ActivityPalette.textSecondary)
                .lineLimit(1)
        }
    }

    private var expandedTrailingView: some View {
        Text(verbatim: headerContextText)
            .font(ActivityType.header)
            .foregroundStyle(ActivityPalette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    private var showsBottomStatusRow: Bool {
        context.isStale || state.phase != .live || state.position != nil
    }

    private var expandedBottomView: some View {
        VStack(alignment: .leading, spacing: 6) {
            EventScrollingTitle(
                text: eventTitleText,
                font: .system(size: 13.5, weight: .bold),
                scrollToEnd: eventState?.titleScrollEnd ?? false,
                lineHeight: 18
            )

            if isMultiOutcome {
                multiOutcomeListView(
                    outcomes: Array((eventState?.outcomes ?? []).prefix(2)),
                    usesRankBar: false,
                    barWidth: 44,
                    rowSpacing: 4,
                    compact: true
                )
            } else {
                expandedBinaryBodyView
            }

            if showsBottomStatusRow {
                ActivityDivider()
                bottomStatusRow(statusFont: ActivityType.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var expandedBinaryBodyView: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(verbatim: binaryFocusLabel)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
                Text(verbatim: ActivityFormat.percent(focus?.chance))
                    .font(.system(size: 24, weight: .bold).monospacedDigit())
                    .activityValue(isStale: context.isStale, color: ActivityPalette.textPrimary)
                    .contentTransition(.numericText())
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)

                Spacer(minLength: 6)

                if let complementaryBinaryCaption {
                    Text(verbatim: complementaryBinaryCaption)
                        .font(ActivityType.caption)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }

            binarySplitBar(height: 5)
        }
    }

    // MARK: - Lock Screen Card

    private var lockScreenView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                expandedLeadingView
                Spacer(minLength: 6)
                Text(verbatim: headerContextText)
                    .font(ActivityType.header)
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
            }

            EventScrollingTitle(
                text: eventTitleText,
                font: .system(size: 15, weight: .bold),
                scrollToEnd: eventState?.titleScrollEnd ?? false,
                lineHeight: 20
            )

            if isMultiOutcome {
                multiOutcomeListView(
                    outcomes: Array((eventState?.outcomes ?? []).prefix(EventActivityState.maxOutcomes)),
                    usesRankBar: true,
                    barWidth: 56,
                    rowSpacing: 6,
                    compact: false
                )
            } else {
                lockScreenBinaryBodyView
            }

            if showsBottomStatusRow {
                ActivityDivider()
                bottomStatusRow(statusFont: ActivityType.status)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lockScreenBinaryBodyView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(verbatim: binaryFocusLabel)
                    .font(ActivityType.code)
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
                Text(verbatim: ActivityFormat.percent(focus?.chance))
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .activityValue(isStale: context.isStale, color: ActivityPalette.textPrimary)
                    .contentTransition(.numericText())
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)

                Spacer(minLength: 8)

                if let complementaryBinaryCaption {
                    Text(verbatim: complementaryBinaryCaption)
                        .font(ActivityType.caption)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }

            binarySplitBar(height: 6)
        }
    }

    private func binarySplitBar(height: CGFloat) -> some View {
        let chance = focus?.chance.flatMap { $0.isFinite ? max(0, min(1, $0)) : nil }
        let segments: [ActivitySegmentBar.Segment] = {
            guard let chance else { return [] }
            let primaryColor = context.isStale ? ActivityPalette.textSecondary : ActivityPalette.accent
            let secondaryColor = ActivityPalette.raised
            return [
                .init(value: chance, color: primaryColor),
                .init(value: max(0, 1 - chance), color: secondaryColor)
            ]
        }()
        return ActivitySegmentBar(segments, height: height)
    }

    // MARK: - Multi-Outcome Rows

    @ViewBuilder
    private func multiOutcomeListView(
        outcomes: [EventOutcomeLine],
        usesRankBar: Bool,
        barWidth: CGFloat,
        rowSpacing: CGFloat,
        compact: Bool
    ) -> some View {
        if outcomes.isEmpty {
            HStack(spacing: 8) {
                outcomeSeriesIndicator(color: ActivityPalette.textSecondary, usesRankBar: usesRankBar)
                Text(verbatim: language.text("No outcomes available", "暂无选项报价"))
                    .font(.system(size: compact ? 13 : 14, weight: .semibold))
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(verbatim: ActivityFormat.percent(nil))
                    .font(.system(size: compact ? 14 : 15, weight: .heavy).monospacedDigit())
                    .activityValue(isStale: context.isStale)
            }
        } else {
            let hasExplicitFocus = outcomes.contains(where: \.isFocus)
            VStack(alignment: .leading, spacing: rowSpacing) {
                ForEach(Array(outcomes.enumerated()), id: \.offset) { index, outcome in
                    let color = Self.seriesColor(at: index)
                    let isHighlighted = hasExplicitFocus ? outcome.isFocus : true
                    HStack(alignment: .center, spacing: 7) {
                        outcomeSeriesIndicator(
                            color: context.isStale ? ActivityPalette.textSecondary : color,
                            usesRankBar: usesRankBar
                        )

                        Text(verbatim: nonEmpty(outcome.label) ?? "—")
                            .font(.system(size: compact ? 13 : 14, weight: outcome.isFocus ? .bold : .semibold))
                            .foregroundStyle(
                                isHighlighted ? ActivityPalette.textPrimary : ActivityPalette.textSecondary
                            )
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        EventProportionBar(
                            probability: outcome.chance,
                            color: color,
                            isStale: context.isStale
                        )
                        .frame(width: barWidth, height: 5)

                        Text(verbatim: ActivityFormat.percent(outcome.chance))
                            .font(.system(size: compact ? 14 : 15, weight: .heavy).monospacedDigit())
                            .activityValue(isStale: context.isStale)
                            .contentTransition(.numericText())
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func outcomeSeriesIndicator(color: Color, usesRankBar: Bool) -> some View {
        if usesRankBar {
            Capsule()
                .fill(color)
                .frame(width: 3, height: 15)
                .accessibilityHidden(true)
        } else {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Bottom Status & Position Row

    private func bottomStatusRow(statusFont: Font) -> some View {
        HStack(alignment: .center, spacing: 8) {
            bottomStatusText(font: statusFont)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let position = state.position {
                positionPill(for: position)
                    .layoutPriority(1)
            }
        }
    }

    @ViewBuilder
    private func bottomStatusText(font: Font) -> some View {
        if context.isStale && state.phase == .live {
            ActivityStaleNote(language: language, updatedAt: state.updatedAt)
        } else {
            switch state.phase {
            case .resolved:
                let winner = nonEmpty(eventState?.winnerLabel) ?? nonEmpty(focus?.label) ?? "—"
                Text(verbatim: language.text("Resolved: \(winner)", "已结算：\(winner)"))
                    .font(font)
                    .foregroundStyle(ActivityPalette.positive)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

            case .awaitingResult:
                Text(verbatim: language.text("Trading closed · awaiting resolution", "已停盘 · 等待结算裁定"))
                    .font(font)
                    .foregroundStyle(ActivityPalette.caution)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

            case .live, .upcoming:
                if state.phase == .upcoming {
                    Text(verbatim: language.text("Upcoming · tracking active", "即将开始 · 已开启追踪"))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else if state.position != nil {
                    Text(verbatim: language.text("Position", "持仓"))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                } else if focus?.chance == nil {
                    Text(verbatim: language.text("Quote unavailable", "暂无有效报价"))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

            case .unavailable:
                Text(verbatim: language.text("Quote unavailable", "暂无有效报价"))
                    .font(font)
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private func positionPill(for position: ActivityPosition) -> some View {
        ActivityPill(fill: ActivityPalette.raised, foreground: ActivityPalette.textPrimary) {
            Text(verbatim: formattedPositionSide(position.sideLabel))
                .foregroundStyle(ActivityPalette.textPrimary)
            Text(verbatim: ActivityFormat.signedUSD(position.profitUSD))
                .activityValue(isStale: context.isStale, color: profitColor(for: position.profitUSD))
                .contentTransition(.numericText())
        }
    }

    // MARK: - Formatting & Palette Helpers

    private static func seriesColor(at index: Int) -> Color {
        switch index {
        case 0: ActivityPalette.accent
        case 1: ActivityPalette.priceLine
        case 2: ActivityPalette.positive
        default: ActivityPalette.textSecondary
        }
    }

    private var eventTitleText: String {
        nonEmpty(attributes.title) ?? language.text("Prediction Market", "预测市场")
    }

    private var phaseBadgeText: String {
        switch state.phase {
        case .resolved: language.text("Resolved", "已结算")
        case .awaitingResult: language.text("In review", "待裁定")
        case .upcoming: language.text("Upcoming", "未开始")
        case .live: language.text("LIVE", "直播")
        case .unavailable: language.text("Offline", "暂无报价")
        }
    }

    private var headerContextText: String {
        if state.phase == .resolved {
            return language.text("Resolved", "已结算")
        }
        if state.phase == .awaitingResult {
            return language.text("In review", "待裁定")
        }
        if let endDate = eventState?.endDate {
            let formatted = endDate.formatted(
                Date.FormatStyle()
                    .month(.abbreviated)
                    .day()
                    .locale(language.locale)
            )
            return language.text("Ends ", "截止 ") + formatted
        }
        return language.text(
            isMultiOutcome ? "Multi-outcome" : "Prediction",
            isMultiOutcome ? "多选项预测" : "事件预测"
        )
    }

    private enum BinaryPolarity {
        case yes
        case no
    }

    private func binaryPolarity(for label: String?) -> BinaryPolarity? {
        guard let raw = nonEmpty(label) else { return .yes }
        if raw.caseInsensitiveCompare("yes") == .orderedSame || raw == "是" {
            return .yes
        }
        if raw.caseInsensitiveCompare("no") == .orderedSame || raw == "否" {
            return .no
        }
        return nil
    }

    private var binaryFocusLabel: String {
        switch binaryPolarity(for: focus?.label) {
        case .yes:
            return language.text("Yes", "是")
        case .no:
            return language.text("No", "否")
        case nil:
            return nonEmpty(focus?.label) ?? language.text("Yes", "是")
        }
    }

    private var complementaryBinaryCaption: String? {
        guard let chance = focus?.chance, chance.isFinite, (0...1).contains(chance),
              let polarity = binaryPolarity(for: focus?.label) else {
            return nil
        }
        let oppositeChance = max(0, min(1, 1 - chance))
        let oppositePercent = ActivityFormat.percent(oppositeChance)
        switch polarity {
        case .yes:
            return language.text("No \(oppositePercent)", "否 \(oppositePercent)")
        case .no:
            return language.text("Yes \(oppositePercent)", "是 \(oppositePercent)")
        }
    }

    private var compactFocusLabel: String {
        if !isMultiOutcome {
            switch binaryPolarity(for: focus?.label) {
            case .yes:
                return language.text("Yes", "是")
            case .no:
                return language.text("No", "否")
            case nil:
                let source = nonEmpty(focus?.label) ?? eventTitleText
                return truncatedPrefix(source, maxCharacters: 6)
            }
        }
        let source = nonEmpty(focus?.label) ?? eventTitleText
        return truncatedPrefix(source, maxCharacters: 6)
    }

    private func formattedPositionSide(_ raw: String) -> String {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("yes") == .orderedSame
            || raw.trimmingCharacters(in: .whitespacesAndNewlines) == "是" {
            return language.text("Yes", "是")
        }
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("no") == .orderedSame
            || raw.trimmingCharacters(in: .whitespacesAndNewlines) == "否" {
            return language.text("No", "否")
        }
        let cleaned = nonEmpty(raw) ?? "—"
        return truncatedPrefix(cleaned, maxCharacters: 9)
    }

    private func profitColor(for profitUSD: Double?) -> Color {
        guard let profitUSD, profitUSD.isFinite else { return ActivityPalette.textSecondary }
        if ActivityFormat.signedUSD(profitUSD) == "$0.00" || profitUSD == 0 {
            return ActivityPalette.textSecondary
        }
        return profitUSD > 0 ? ActivityPalette.positive : ActivityPalette.negative
    }

    private func trackingDeltaLabel(for change: (text: String, trend: ActivityFormat.Trend)) -> String {
        switch change.trend {
        case .up:
            let unit = change.text == "1" ? "pt" : "pts"
            return language.text("+\(change.text) \(unit)", "+\(change.text)%")
        case .down:
            let unit = change.text == "1" ? "pt" : "pts"
            return language.text("-\(change.text) \(unit)", "-\(change.text)%")
        case .flat:
            return language.text("unchanged", "持平")
        }
    }

    private func truncatedPrefix(_ text: String, maxCharacters: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxCharacters + 1 else { return trimmed }
        let head = String(trimmed.prefix(maxCharacters)).trimmingCharacters(in: .whitespacesAndNewlines)
        return head + "…"
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Single-line title that stays stationary when it fits, and glides left ↔ right between
/// updates when the event title is wider than the Live Activity container.
private struct EventScrollingTitle: View {
    let text: String
    let font: Font
    let scrollToEnd: Bool
    let lineHeight: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: text)
                .font(font)
                .foregroundStyle(ActivityPalette.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Color.clear
                .frame(maxWidth: .infinity, minHeight: lineHeight, maxHeight: lineHeight)
                .overlay(alignment: scrollToEnd ? .trailing : .leading) {
                    Text(verbatim: text)
                        .font(font)
                        .foregroundStyle(ActivityPalette.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .clipped()
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: scrollToEnd ? .clear : .black, location: 0),
                            .init(color: .black, location: 0.08),
                            .init(color: .black, location: 0.92),
                            .init(color: scrollToEnd ? .black : .clear, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
        }
        .frame(maxWidth: .infinity, minHeight: lineHeight, maxHeight: lineHeight, alignment: .leading)
    }
}

/// Subtle horizontal proportion bar for multi-outcome rows (`0...1` probability fill).
private struct EventProportionBar: View {
    let probability: Double?
    let color: Color
    let isStale: Bool

    var body: some View {
        GeometryReader { proxy in
            let clamped = probability.flatMap { $0.isFinite ? max(0, min(1, $0)) : nil } ?? 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ActivityPalette.raised)
                if clamped > 0 {
                    Capsule()
                        .fill(isStale ? ActivityPalette.textSecondary : color)
                        .frame(width: max(proxy.size.height, proxy.size.width * CGFloat(clamped)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
