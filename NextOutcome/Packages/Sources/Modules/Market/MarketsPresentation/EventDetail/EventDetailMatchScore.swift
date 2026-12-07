import SwiftUI
import DesignSystem

/// Compact score context keeps the event title and market history above the trade list.
struct EventDetailMatchScore: View {
    let model: SportsMatchHeaderModel
    let onStats: () -> Void

    var body: some View {
        Button(action: onStats) {
            HStack(spacing: 10) {
                participant(model.home, alignment: .leading)
                VStack(spacing: 3) {
                    if let home = model.home.score, let away = model.away.score {
                        Text("\(home) – \(away)")
                            .font(.headline.weight(.heavy)).monospacedDigit()
                    } else {
                        Text("vs").font(.subheadline.bold())
                    }
                    HStack(spacing: 4) {
                        if model.isLive {
                            Circle().fill(DSColor.negative).frame(width: 4, height: 4)
                        }
                        Text(model.detail ?? model.status)
                            .font(.caption2.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(DSColor.textSecondary)
                }
                .layoutPriority(1)
                participant(model.away, alignment: .trailing)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DSColor.textSecondary.opacity(0.6))
            }
            .foregroundStyle(DSColor.textPrimary)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(minHeight: 54)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Match statistics")
        .accessibilityIdentifier("sports.stats.open")
    }

    private func participant(_ participant: SportsMatchHeaderModel.Participant, alignment: HorizontalAlignment) -> some View {
        HStack(spacing: 6) {
            if alignment == .leading { CardIcon(url: participant.logoURL, size: 22) }
            Text(participant.name)
                .font(.caption.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
            if alignment == .trailing { CardIcon(url: participant.logoURL, size: 22) }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
        .accessibilityLabel(participant.name)
    }
}
