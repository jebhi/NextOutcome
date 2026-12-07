import SwiftUI
import DesignSystem
import LiveStatsDomain

/// Aggregate team statistics, not per-period numbers. A one-sided value stays visible beside “—”.
struct StatsSection: View {
    let match: MatchState?
    var kind: SportKind? = nil

    var body: some View {
        if let table = SportDetailsProjection.aggregate(match: match, kind: kind ?? match?.sportKind ?? .unknown) {
            VStack(alignment: .leading, spacing: DSLayout.spacingSmall) {
                Text("Team statistics (aggregate)").font(.caption.bold()).foregroundStyle(DSColor.textSecondary)
                SportStatsTable(table: table)
            }
            .accessibilityIdentifier("sports.stats.aggregate")
        } else {
            UnavailableRow()
        }
    }
}

/// Text tokens, explicit team labels and accessible cell values; color is not an encoding here.
struct SportStatsTable: View {
    let table: SportDetailsProjection.Table
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Text("Team").frame(width: 96, alignment: .leading)
                    ForEach(table.columns) { column in
                        Text(LocalizedStringKey(column.title)).frame(minWidth: 54).multilineTextAlignment(.center)
                    }
                }.font(.caption.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
                ForEach(table.rows) { row in
                    GridRow {
                        Text(row.name).font(.caption.bold()).frame(width: 96, alignment: .leading)
                        ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, column in
                            Text(row.values[index].map(String.init) ?? "—").monospacedDigit()
                                .frame(minWidth: 54)
                                .accessibilityLabel("\(row.name), \(column.title)")
                                .accessibilityValue(row.values[index].map(String.init) ?? "Not available")
                        }
                    }.font(.caption).foregroundStyle(DSColor.textPrimary)
                }
            }.padding(.vertical, 6)
        }
    }
}
