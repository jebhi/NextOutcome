import SwiftUI
import DesignSystem

/// The Breaking type selector: one horizontally scrolling row of category capsules.
/// Capsules toggle like the former category menu, and "All" clears the selection.
/// Capsule geometry follows `SportsCategoryCapsuleRail` (36 pt high, 8 pt apart); the
/// selected capsule uses the page surface and a subtle outline in both themes.
struct BreakingCategoryCapsuleRail: View {
    let selected: BreakingCategory
    let onSelect: (BreakingCategory) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(BreakingCategory.allCases) { category in
                    BreakingCategoryCapsule(
                        category: category,
                        isSelected: selected == category
                    ) {
                        onSelect(category)
                    }
                }
            }
            .subSectionPillTrack(selectedID: selected)
            .padding(.horizontal, DSLayout.margin - 3.5)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("breaking.categoryCapsules")
    }
}

private struct BreakingCategoryCapsule: View {
    let category: BreakingCategory
    let isSelected: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 36
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 17

    var body: some View {
        SubSectionPillButton(
            isSelected: isSelected,
            minHeight: height,
            horizontalPadding: 13,
            pillID: category,
            action: action
        ) {
            HStack(spacing: 7) {
                Image(systemName: TopicSymbol.name(for: category.rawValue))
                    .resizable()
                    .scaledToFit()
                    .padding(1)
                    .frame(width: iconSize, height: iconSize)
                Text(LocalizedStringKey(category.title))
            }
        }
        .accessibilityLabel(Text(LocalizedStringKey(category.title)))
        .accessibilityIdentifier("breaking.category.\(category.rawValue)")
    }
}
