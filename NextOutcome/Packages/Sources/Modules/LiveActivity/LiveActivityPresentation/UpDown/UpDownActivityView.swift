import Foundation
import SwiftUI
import LiveActivityDomain

/// Flighty-inspired Live Activity & Dynamic Island presentation for recurring crypto
/// Up/Down rounds (5m, 15m, 1h, …), combining live USD spot price vs. TARGET, a
/// reference-anchored sparkline, Up/Down probability split, and round rollover status.
struct UpDownActivityView: View {
    let region: ActivityRegion
    let context: ActivityRenderContext

    static func keylineTint(for context: ActivityRenderContext) -> Color {
        guard let upDown = context.attributes.upDown, let upDownState = context.state.upDown else {
            return ActivityPalette.priceLine
        }
        return UpDownRenderModel(context: context, upDown: upDown, upDownState: upDownState).activeColor
    }

    var body: some View {
        if let upDown = context.attributes.upDown, let upDownState = context.state.upDown {
            let model = UpDownRenderModel(context: context, upDown: upDown, upDownState: upDownState)
            content(for: model)
        } else {
            fallbackView
        }
    }

    @ViewBuilder
    private func content(for model: UpDownRenderModel) -> some View {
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
    }

    // MARK: - Compact & Minimal Island

    private func compactLeadingView(_ model: UpDownRenderModel) -> some View {
        HStack(spacing: 4) {
            if let direction = model.activeDirection {
                Text(verbatim: direction == .up ? "▲" : "▼")
                    .font(.system(size: 10, weight: .heavy))
                    .activityValue(isStale: model.isStale, color: model.activeColor)
            } else {
                Circle()
                    .fill(model.isStale ? ActivityPalette.textSecondary : ActivityPalette.priceLine)
                    .frame(width: 6, height: 6)
            }
            Text(verbatim: model.symbolText)
                .font(ActivityType.compact)
                .lineLimit(1)
                .activityValue(isStale: model.isStale)
        }
    }

    private func compactTrailingView(_ model: UpDownRenderModel) -> some View {
        HStack(spacing: 3) {
            Text(verbatim: ActivityFormat.percent(model.activeChance))
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .activityValue(isStale: model.isStale, color: model.activeColor)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            ActivityChanceRing(
                probability: model.activeChance,
                tint: model.isStale ? ActivityPalette.textSecondary : model.activeColor,
                lineWidth: 2,
                showsNumber: false
            )
            .frame(width: 12, height: 12)
        }
    }

    private func minimalView(_ model: UpDownRenderModel) -> some View {
        ActivityChanceRing(
            probability: model.activeChance,
            tint: model.isStale ? ActivityPalette.textSecondary : model.activeColor,
            lineWidth: 2.5,
            showsNumber: true
        )
        .frame(width: 22, height: 22)
    }

    // MARK: - Expanded Island

    private func expandedLeadingView(_ model: UpDownRenderModel) -> some View {
        HStack(spacing: 6) {
            if model.phase == .live {
                ActivityLiveBadge(language: model.language, isStale: model.isStale)
                    .fixedSize()
            }
            Text(verbatim: model.headerTitle(includeWindowClock: false))
                .font(ActivityType.header)
                .foregroundStyle(ActivityPalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if let prevBadge = model.previousRoundShortText {
                Text(verbatim: prevBadge)
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(model.previousRoundColor)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    private func expandedTrailingView(_ model: UpDownRenderModel) -> some View {
        Text(verbatim: model.windowClockText)
            .font(ActivityType.header)
            .foregroundStyle(ActivityPalette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    private func expandedBottomView(_ model: UpDownRenderModel) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 10) {
                priceTelemetryColumn(
                    model,
                    priceFont: .system(size: 24, weight: .bold).monospacedDigit(),
                    compact: true
                )

                Spacer(minLength: 6)

                directionQuoteStack(model, compact: true)
            }

            splitBar(model)

            ActivityDivider()

            bottomStatusRow(model, statusFont: ActivityType.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Lock Screen Card

    private func lockScreenView(_ model: UpDownRenderModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ActivityHeaderRow {
                HStack(spacing: 6) {
                    if model.phase == .live {
                        ActivityLiveBadge(language: model.language, isStale: model.isStale)
                    }
                    Text(verbatim: model.headerTitle(includeWindowClock: true))
                        .lineLimit(1)
                    if let prevBadge = model.previousRoundShortText {
                        Text(verbatim: prevBadge)
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(model.previousRoundColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(ActivityPalette.raised))
                    }
                }
            }

            HStack(alignment: .center, spacing: 12) {
                priceTelemetryColumn(
                    model,
                    priceFont: .system(size: 26, weight: .bold).monospacedDigit(),
                    compact: false
                )

                Spacer(minLength: 6)

                directionQuoteStack(model, compact: false)
            }

            splitBar(model)

            ActivityDivider()

            bottomStatusRow(model, statusFont: ActivityType.status)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Subviews

    private func priceTelemetryColumn(_ model: UpDownRenderModel, priceFont: Font, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: ActivityFormat.assetPrice(model.upDownState.currentPrice))
                .font(priceFont)
                .activityValue(isStale: model.isStale)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            HStack(spacing: 5) {
                Text(verbatim: "TARGET \(ActivityFormat.assetPrice(model.upDownState.priceToBeat))")
                    .font(compact ? .system(size: 11.5, weight: .semibold).monospacedDigit() : ActivityType.caption)
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let deltaText = model.priceDeltaText, let deltaColor = model.priceDeltaColor {
                    Text(verbatim: deltaText)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .bold).monospacedDigit())
                        .activityValue(isStale: model.isStale, color: deltaColor)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill((model.isStale ? ActivityPalette.textSecondary : deltaColor).opacity(0.16))
                        )
                }
            }
            .lineLimit(1)
        }
    }

    @ViewBuilder
    private func directionQuoteStack(_ model: UpDownRenderModel, compact: Bool) -> some View {
        if compact {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 3) {
                    Text(verbatim: model.activeDirection == .down ? "▼" : "▲")
                        .font(.system(size: 12, weight: .heavy))
                    Text(verbatim: ActivityFormat.percent(model.activeChance))
                        .font(ActivityType.heroSmall)
                        .contentTransition(.numericText())
                }
                .activityValue(isStale: model.isStale, color: model.activeColor)
                .fixedSize(horizontal: true, vertical: false)

                Text(verbatim: model.oppositeSummaryText)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .contentTransition(.numericText())
                    .fixedSize(horizontal: true, vertical: false)
            }
        } else {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 4) {
                    Text(verbatim: model.language.text("Up", "涨"))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(model.isSideDimmed(.up) ? ActivityPalette.textSecondary : ActivityPalette.cryptoUp)
                    Text(verbatim: ActivityFormat.percent(model.upDownState.upChance))
                        .font(.system(size: 16, weight: .heavy).monospacedDigit())
                        .activityValue(
                            isStale: model.isStale,
                            color: model.isSideDimmed(.up) ? ActivityPalette.textSecondary : ActivityPalette.cryptoUp
                        )
                        .contentTransition(.numericText())
                        .frame(minWidth: 40, alignment: .trailing)
                }
                HStack(spacing: 4) {
                    Text(verbatim: model.language.text("Down", "跌"))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(model.isSideDimmed(.down) ? ActivityPalette.textSecondary : ActivityPalette.cryptoDown)
                    Text(verbatim: ActivityFormat.percent(model.upDownState.downChance))
                        .font(.system(size: 16, weight: .heavy).monospacedDigit())
                        .activityValue(
                            isStale: model.isStale,
                            color: model.isSideDimmed(.down) ? ActivityPalette.textSecondary : ActivityPalette.cryptoDown
                        )
                        .contentTransition(.numericText())
                        .frame(minWidth: 40, alignment: .trailing)
                }
            }
        }
    }

    private func splitBar(_ model: UpDownRenderModel) -> some View {
        let staleOpacity = model.isStale ? 0.6 : 1.0
        var segments: [ActivitySegmentBar.Segment] = []
        if let up = model.upDownState.upChance, up.isFinite {
            segments.append(.init(value: up, color: ActivityPalette.cryptoUp.opacity(staleOpacity)))
        }
        if let down = model.upDownState.downChance, down.isFinite {
            segments.append(.init(value: down, color: ActivityPalette.cryptoDown.opacity(staleOpacity)))
        }
        return ActivitySegmentBar(segments, height: 6)
    }

    private func bottomStatusRow(_ model: UpDownRenderModel, statusFont: Font) -> some View {
        HStack(alignment: .center, spacing: 8) {
            bottomStatusText(model, font: statusFont)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let position = context.state.position {
                positionPill(position, language: model.language, isStale: model.isStale)
                    .layoutPriority(1)
            }
        }
    }

    @ViewBuilder
    private func bottomStatusText(_ model: UpDownRenderModel, font: Font) -> some View {
        if model.isStale && (model.phase == .live || model.phase == .awaitingResult) {
            ActivityStaleNote(language: model.language, updatedAt: context.state.updatedAt)
        } else {
            switch model.phase {
            case .upcoming:
                if model.upDownState.windowStart > context.state.updatedAt {
                    (Text(verbatim: model.language.text("Opens in ", "距开盘 "))
                        + Text(timerInterval: context.state.updatedAt...model.upDownState.windowStart, countsDown: true))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textPrimary)
                        .lineLimit(1)
                } else {
                    Text(verbatim: model.language.text("Next round starting", "新一轮即将开始"))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textSecondary)
                        .lineLimit(1)
                }

            case .live:
                if model.upDownState.windowEnd > context.state.updatedAt {
                    let start = min(model.upDownState.windowStart, context.state.updatedAt)
                    (Text(verbatim: model.language.text("Closes in ", "距收盘 "))
                        + Text(timerInterval: start...model.upDownState.windowEnd, countsDown: true))
                        .font(font)
                        .foregroundStyle(ActivityPalette.textPrimary)
                        .lineLimit(1)
                } else {
                    Text(verbatim: model.language.text("Round closing…", "本轮即将收盘…"))
                        .font(font)
                        .foregroundStyle(ActivityPalette.caution)
                        .lineLimit(1)
                }

            case .awaitingResult:
                Text(verbatim: model.language.text("Round closed · confirming result", "本轮已收盘 · 等待预言机确认"))
                    .font(font)
                    .foregroundStyle(ActivityPalette.caution)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

            case .resolved:
                let settledDirection = model.upDownState.settlement
                let text: String = switch settledDirection {
                case .up:
                    model.language.text("Settled: UP ▲", "本轮结算：看涨 ▲")
                case .down:
                    model.language.text("Settled: DOWN ▼", "本轮结算：看跌 ▼")
                case nil:
                    model.language.text("Round settled", "本轮已结算")
                }
                let color: Color = switch settledDirection {
                case .up: ActivityPalette.cryptoUp
                case .down: ActivityPalette.cryptoDown
                case nil: ActivityPalette.textPrimary
                }
                Text(verbatim: text)
                    .font(font)
                    .foregroundStyle(color)
                    .lineLimit(1)

            case .unavailable:
                Text(verbatim: model.language.text("Price feed unavailable", "暂无实时行情"))
                    .font(font)
                    .foregroundStyle(ActivityPalette.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private func positionPill(_ position: ActivityPosition, language: ActivityLanguage, isStale: Bool) -> some View {
        ActivityPill(fill: ActivityPalette.raised, foreground: ActivityPalette.textPrimary) {
            Text(verbatim: language.text("My ", "持仓 ") + localizedPositionSide(position.sideLabel, language: language))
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

    private func localizedPositionSide(_ raw: String, language: ActivityLanguage) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.caseInsensitiveCompare("up") == .orderedSame {
            return language.text("Up", "涨")
        }
        if trimmed.caseInsensitiveCompare("down") == .orderedSame {
            return language.text("Down", "跌")
        }
        return trimmed.isEmpty ? "—" : trimmed
    }

    @ViewBuilder
    private var fallbackView: some View {
        let language = context.language
        switch region {
        case .compactLeading:
            Text(verbatim: "BTC")
                .font(ActivityType.compact)
                .foregroundStyle(ActivityPalette.textPrimary)
        case .compactTrailing:
            Text(verbatim: "—")
                .font(ActivityType.compact)
                .foregroundStyle(ActivityPalette.textSecondary)
        case .minimal:
            ActivityChanceRing(probability: nil, tint: ActivityPalette.priceLine, lineWidth: 2.5, showsNumber: true)
                .frame(width: 22, height: 22)
        case .expandedLeading:
            Text(verbatim: language.text("UP / DOWN", "涨跌盘"))
                .font(ActivityType.header)
                .foregroundStyle(ActivityPalette.textSecondary)
        case .expandedTrailing:
            EmptyView()
        case .expandedCenter:
            EmptyView()
        case .expandedBottom:
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: context.attributes.title)
                    .font(ActivityType.status)
                    .foregroundStyle(ActivityPalette.textPrimary)
                    .lineLimit(1)
                ActivityDivider()
                Text(verbatim: language.text("Price feed unavailable", "暂无实时行情"))
                    .font(ActivityType.caption)
                    .foregroundStyle(ActivityPalette.textSecondary)
            }
        case .lockScreen:
            VStack(alignment: .leading, spacing: 10) {
                ActivityHeaderRow {
                    Text(verbatim: language.text("UP / DOWN", "涨跌盘"))
                }
                Text(verbatim: context.attributes.title)
                    .font(ActivityType.status)
                    .foregroundStyle(ActivityPalette.textPrimary)
                    .lineLimit(1)
                ActivityDivider()
                Text(verbatim: language.text("Price feed unavailable", "暂无实时行情"))
                    .font(ActivityType.status)
                    .foregroundStyle(ActivityPalette.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }
}

private struct UpDownRenderModel {
    let upDown: UpDownAttributes
    let upDownState: UpDownActivityState
    let phase: MarketActivityState.Phase
    let language: ActivityLanguage
    let isStale: Bool
    let validSamples: [Double]

    init(context: ActivityRenderContext, upDown: UpDownAttributes, upDownState: UpDownActivityState) {
        self.upDown = upDown
        self.upDownState = upDownState
        self.phase = context.state.phase
        self.language = context.language
        self.isStale = context.isStale
        self.validSamples = upDownState.priceSamples.filter(\.isFinite)
    }

    var symbolText: String {
        let trimmed = upDown.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty ? "BTC" : trimmed
    }

    var cadenceText: String {
        switch upDown.cadenceSeconds {
        case 300: return "5M"
        case 900: return "15M"
        case 3_600: return "1H"
        case 14_400: return "4H"
        case 86_400: return language.text("1D", "日线")
        default:
            if upDown.cadenceSeconds > 0, upDown.cadenceSeconds < 3_600 {
                return "\(max(1, upDown.cadenceSeconds / 60))M"
            }
            return "\(max(1, upDown.cadenceSeconds / 3_600))H"
        }
    }

    var activeDirection: UpDownDirection? {
        if phase == .resolved, let settlement = upDownState.settlement {
            return settlement
        }
        if let focus = upDownState.focus {
            return focus
        }
        if let upChance = upDownState.upChance, upChance.isFinite {
            return upChance >= 0.5 ? .up : .down
        }
        if let current = upDownState.currentPrice, let target = upDownState.priceToBeat,
           current.isFinite, target.isFinite, current != target {
            return current > target ? .up : .down
        }
        return nil
    }

    var activeChance: Double? {
        switch activeDirection {
        case .down: return upDownState.downChance
        case .up, nil: return upDownState.upChance
        }
    }

    var activeColor: Color {
        switch activeDirection {
        case .up: return ActivityPalette.cryptoUp
        case .down: return ActivityPalette.cryptoDown
        case nil: return ActivityPalette.priceLine
        }
    }

    var oppositeSummaryText: String {
        switch activeDirection {
        case .down:
            return "\(language.text("Up", "涨")) \(ActivityFormat.percent(upDownState.upChance))"
        case .up, nil:
            return "\(language.text("Down", "跌")) \(ActivityFormat.percent(upDownState.downChance))"
        }
    }

    func isSideDimmed(_ side: UpDownDirection) -> Bool {
        guard phase == .resolved, let settlement = upDownState.settlement else { return false }
        return settlement != side
    }

    var priceDelta: Double? {
        guard let current = upDownState.currentPrice, let target = upDownState.priceToBeat,
              current.isFinite, target.isFinite else { return nil }
        return current - target
    }

    var priceDeltaText: String? {
        guard let priceDelta else { return nil }
        return ActivityFormat.signedAssetDelta(priceDelta, reference: upDownState.priceToBeat ?? upDownState.currentPrice)
    }

    var priceDeltaColor: Color? {
        guard let priceDelta else { return nil }
        let scale = max(abs(upDownState.priceToBeat ?? 0), abs(upDownState.currentPrice ?? 0))
        let epsilon = scale >= 10 ? 0.005 : scale >= 1 ? 0.00005 : 0.0000005
        if abs(priceDelta) < epsilon { return ActivityPalette.textSecondary }
        return priceDelta > 0 ? ActivityPalette.positive : ActivityPalette.negative
    }

    var windowClockText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "HH:mm"
        return "\(formatter.string(from: upDownState.windowStart))–\(formatter.string(from: upDownState.windowEnd))"
    }

    var previousRoundShortText: String? {
        guard let prev = upDownState.previousResult else { return nil }
        return prev == .up ? language.text("Prev ▲", "上轮 ▲") : language.text("Prev ▼", "上轮 ▼")
    }

    var previousRoundColor: Color {
        switch upDownState.previousResult {
        case .up: return ActivityPalette.cryptoUp
        case .down: return ActivityPalette.cryptoDown
        case nil: return ActivityPalette.textSecondary
        }
    }

    func headerTitle(includeWindowClock: Bool) -> String {
        let base = "\(symbolText) · \(cadenceText)"
        guard includeWindowClock else { return base }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "HH:mm"
        let windowText = "\(formatter.string(from: upDownState.windowStart))–\(formatter.string(from: upDownState.windowEnd))"
        return "\(base) · \(windowText)"
    }
}
