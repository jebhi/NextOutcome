import SwiftUI
import MarketsDomain
import DesignSystem

struct SportsNavBar: View {
    @Binding var mode: SportsHubViewModel.Mode
    let groups: [SportGroup]
    @Binding var selectedGroup: SportGroup?
    @Binding var isShowingAllSports: Bool
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                iconButton("Live", glyph: "dot.radiowaves.left.and.right", url: nil,
                           selected: mode == .live && selectedGroup == nil) { mode = .live; selectedGroup = nil }
                iconButton("Futures", glyph: "chart.bar", url: nil,
                           selected: mode == .futures && selectedGroup == nil) { mode = .futures; selectedGroup = nil }
                ForEach(groups) { group in
                    iconButton(group.name, glyph: group.glyph, url: group.leagues.first?.iconURL,
                               selected: selectedGroup?.id == group.id) { selectedGroup = group }
                }
                iconButton("More", glyph: "ellipsis", url: nil, selected: false) { isShowingAllSports = true }
            }
            .padding(.horizontal, DSLayout.margin).padding(.vertical, 8)
        }
    }
    private func iconButton(_ title: String, glyph: String, url: URL?, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Group {
                    if let url {
                        CachedRemoteImage(url: url, maxPointSize: 25) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Image(systemName: glyph).font(.title3)
                        }
                    } else { Image(systemName: glyph).font(.title3) }
                }
                .frame(width: 25, height: 25).padding(10)
                .glassEffect(.regular.tint(selected ? DSColor.accent.opacity(0.3) : .clear).interactive(), in: .circle)
                Text(LocalizedStringKey(title)).font(.caption.weight(selected ? .semibold : .medium))
                    .lineLimit(2).multilineTextAlignment(.center)
            }
            .foregroundStyle(selected ? DSColor.accent : DSColor.textSecondary)
            .frame(width: 68).frame(minHeight: 80, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
