import SwiftUI
import MarketsDomain
import DesignSystem

/// The common match page: one identity outside page content, a stats-sheet entry and a compact
/// score bug after collapse. Neither the layout nor the sheet opens a data subscription.
struct SportsMatchPage<Content: View>: View {
    let model: SportsMatchHeaderModel
    let onStats: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isCompact = false

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: DSLayout.spacingLarge) {
                    SportsMatchHeader(model: model)
                        .background(GeometryReader { geometry in
                            Color.clear.preference(key: SportsMatchHeaderOffsetKey.self,
                                value: geometry.frame(in: .named("sportsMatchPage")).maxY)
                        })
                    Button(action: onStats) {
                        HStack(spacing: 10) {
                            Image(systemName: "list.bullet.rectangle")
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Match statistics").font(.subheadline.bold())
                                Text("Stats, players, lineups and timeline").font(.caption).foregroundStyle(DSColor.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .foregroundStyle(DSColor.textPrimary)
                        .padding(14)
                        .background(DSColor.surfaceElevated, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sports.stats.open")
                    content()
                }
                .padding(.horizontal, DSLayout.margin)
                .padding(.top, DSLayout.spacing)
            }
            .coordinateSpace(name: "sportsMatchPage")
            .scrollDismissesKeyboard(.interactively)
            .onPreferenceChange(SportsMatchHeaderOffsetKey.self) { isCompact = $0 < 0 }
            if isCompact {
                SportsMatchHeader(model: model, compact: true)
                    .padding(.horizontal, DSLayout.margin).padding(.vertical, 10)
                    .background(DSColor.background)
            }
        }
        .background(DSColor.background)
    }
}

private struct SportsMatchHeaderOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

struct SportsMatchHeader: View {
    let model: SportsMatchHeaderModel
    var compact = false
    var body: some View {
        VStack(spacing: compact ? 5 : 14) {
            if !compact {
                Text(verbatim: model.title)
                    .font(.title2.bold())
                    .foregroundStyle(DSColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            HStack(alignment: .center, spacing: 12) {
                participant(model.home)
                VStack(spacing: 4) {
                    if let home = model.home.score, let away = model.away.score {
                        Text("\(home) – \(away)").font(compact ? .subheadline.bold() : .title.bold()).monospacedDigit()
                            .foregroundStyle(DSColor.textPrimary)
                    } else {
                        Text("vs").font(.subheadline.bold()).foregroundStyle(DSColor.textSecondary)
                    }
                    Text(model.status).font(.caption.bold()).foregroundStyle(DSColor.textSecondary)
                    if let detail = model.detail, !detail.isEmpty {
                        Text(detail).font(.caption2).foregroundStyle(DSColor.textSecondary).multilineTextAlignment(.center)
                    }
                }
                participant(model.away)
            }
            if !compact, !model.goals.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(model.goals.enumerated()), id: \.offset) { _, goal in
                        HStack(spacing: 6) {
                            Image(systemName: "soccerball").accessibilityHidden(true)
                            Text(goal.home ? model.home.name : model.away.name)
                            Spacer()
                            Text("\(goal.minute)′").monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                    }
                }
                .accessibilityIdentifier("sports.match.goals")
            }
            if !compact, !model.isLive, model.home.score == nil, let start = model.startsAt {
                Text(start, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    .font(.caption).foregroundStyle(DSColor.textSecondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(compact ? "sports.match.compact" : "sports.match.header")
    }

    private func participant(_ team: SportsMatchHeaderModel.Participant) -> some View {
        VStack(spacing: compact ? 3 : 6) {
            CardIcon(url: team.logoURL, size: compact ? 22 : 44)
            Text(compact ? team.abbreviation ?? team.name : team.name)
                .font(compact ? .caption.bold() : .subheadline.bold()).foregroundStyle(DSColor.textPrimary)
                .lineLimit(2).multilineTextAlignment(.center)
            if !compact {
                if let record = team.record { Text(record).font(.caption2).foregroundStyle(DSColor.textSecondary) }
                if let chance = team.chance { ProbabilityReadout(price: chance, showsMultiplier: false) }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
