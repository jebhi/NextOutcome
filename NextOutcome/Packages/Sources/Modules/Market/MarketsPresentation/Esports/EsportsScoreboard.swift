import SwiftUI
import MarketsDomain
import DesignSystem

/// One team row per map. Missing historical winners are explicitly unknown, not implied by price.
struct EsportsScoreboardView: View {
    let model: EsportsScoreboardBuilder.Model

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DSLayout.spacing) {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(spacing: DSLayout.spacingSmall) {
                        HStack(spacing: 0) {
                            Text("Map").frame(width: 130, alignment: .leading)
                            ForEach(model.columns) { column in
                                Text("M\(column.number)").frame(width: Self.columnWidth)
                            }
                        }.font(DSFont.caption2.bold()).foregroundStyle(DSColor.textSecondary)
                        teamRow(model.home, side: .home)
                        teamRow(model.away, side: .away)
                    }
                }
                if let seriesLine = model.seriesLine {
                    Text(seriesLine).font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("esports.scoreboard")
    }

    private func teamRow(_ team: EsportsScoreboardBuilder.TeamRow, side: EsportsScoreboardBuilder.Side) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                EsportsTeamLogo(url: team.logoURL, name: team.name, size: 24)
                Text(team.name).font(DSFont.caption.bold()).foregroundStyle(DSColor.textPrimary).lineLimit(2)
            }.frame(width: 130, alignment: .leading)
            ForEach(model.columns) { column in
                cell(column.state, for: side)
                    .frame(width: Self.columnWidth)
                    .accessibilityLabel("\(team.name), map \(column.number)")
                    .accessibilityValue(value(column.state, for: side))
            }
        }
    }

    @ViewBuilder private func cell(_ state: EsportsScoreboardBuilder.MapState, for side: EsportsScoreboardBuilder.Side) -> some View {
        switch state {
        case .won(let winner) where winner == side:
            Image(systemName: "checkmark").font(DSFont.caption.bold()).foregroundStyle(DSColor.textPrimary)
        case .won:
            Text("·").foregroundStyle(DSColor.textSecondary)
        case .inProgress(let home, let away), .completed(let home, let away):
            Text("\(side == .home ? home : away)").font(DSFont.subheadline.bold()).monospacedDigit()
                .foregroundStyle(DSColor.textPrimary)
        case .unknown:
            Text("?").foregroundStyle(DSColor.textSecondary)
        case .unplayed, .void:
            Text("–").foregroundStyle(DSColor.textSecondary)
        }
    }

    private func value(_ state: EsportsScoreboardBuilder.MapState, for side: EsportsScoreboardBuilder.Side) -> String {
        switch state {
        case .won(let winner): winner == side ? "Won" : "Lost"
        case .inProgress(let home, let away), .completed(let home, let away): "\(side == .home ? home : away)"
        case .unknown: "Winner unknown"
        case .unplayed: "Not played"
        case .void: "Not needed"
        }
    }
    private static let columnWidth: CGFloat = 36
}
