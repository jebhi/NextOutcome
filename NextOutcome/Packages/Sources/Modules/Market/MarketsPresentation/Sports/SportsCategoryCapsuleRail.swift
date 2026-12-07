import SwiftUI
import MarketsDomain
import DesignSystem

/// The horizontally scrolling sport categories above the Sports hub's popular markets.
/// Entries come from the live sports catalogue so IDs, labels, and available artwork stay
/// tied to the same source that drives the feed.
struct SportsCategoryCapsuleRail: View {
    let groups: [SportGroup]
    let selectedID: String?
    var isFlushToTop = false
    var onPress: ((String) -> Void)?
    var onTap: (String?) -> Void
    var onVisibleTagsChanged: (([String]) -> Void)?

    @State private var visibleIDs: [String] = []
    @State private var lastReportedIDs: [String]?
    @State private var isScrolling = false

    private let capsuleHeight: CGFloat = 43
    private let rowSpacing: CGFloat = 6
    private let itemSpacing: CGFloat = 4
    private let horizontalInset: CGFloat = 16
    private let allPillID = "__sports_all__"

    private var rowCount: Int { groups.count > 8 ? 2 : 1 }
    private var topInset: CGFloat { isFlushToTop ? 0 : 20 }
    private var railHeight: CGFloat {
        topInset + CGFloat(rowCount) * capsuleHeight + CGFloat(rowCount - 1) * rowSpacing
    }
    private var rows: [GridItem] {
        Array(repeating: GridItem(.fixed(capsuleHeight), spacing: rowSpacing, alignment: .center),
              count: rowCount)
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHGrid(rows: rows, alignment: .center, spacing: itemSpacing) {
                SubSectionPillButton(
                    "All",
                    isSelected: selectedID == nil,
                    minHeight: 36,
                    horizontalPadding: 14,
                    pillID: allPillID
                ) {
                    onTap(nil)
                }
                .accessibilityIdentifier("sports.category.all")
                ForEach(groups) { group in
                    SportsCategoryCapsule(
                        group: group,
                        isSelected: selectedID == group.id,
                        onPress: { onPress?(group.id) },
                        onTap: { onTap(group.id) }
                    )
                    .id(group.id)
                }
            }
            .subSectionPillTrack(selectedID: selectedID ?? allPillID)
            .padding(.horizontal, horizontalInset - 3.5)
            .padding(.top, topInset)
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .frame(height: railHeight)
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) { visibleIDs = $0 }
        .onScrollPhaseChange { _, phase in
            isScrolling = phase != .idle
            if phase == .idle { reportVisibleTags() }
        }
        .onChange(of: visibleIDs) { _, _ in
            if !isScrolling { reportVisibleTags() }
        }
        .accessibilityIdentifier("sports.categoryCapsules")
    }

    private func reportVisibleTags() {
        let visibleSet = Set(visibleIDs)
        let orderedIDs = groups.map(\.id).filter { visibleSet.contains($0) }
        guard !orderedIDs.isEmpty, lastReportedIDs != orderedIDs else { return }
        lastReportedIDs = orderedIDs
        onVisibleTagsChanged?(orderedIDs)
    }
}

private struct SportsCategoryCapsule: View {
    let group: SportGroup
    let isSelected: Bool
    let onPress: () -> Void
    let onTap: () -> Void

    var body: some View {
        SubSectionPillButton(
            isSelected: isSelected,
            minHeight: 36,
            horizontalPadding: 13,
            pillID: group.id,
            onPress: onPress,
            action: onTap
        ) {
            HStack(spacing: 7) {
                categoryImage
                    .frame(width: 18, height: 18)
                Text(group.name)
            }
        }
        .accessibilityLabel(group.name)
        .accessibilityIdentifier("sports.category.\(group.id)")
    }

    @ViewBuilder private var categoryImage: some View {
        if let imageURL = group.leagues.compactMap(\.iconURL).first {
            CachedRemoteImage(url: imageURL, maxPointSize: 18) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                fallbackImage
            }
        } else {
            fallbackImage
        }
    }

    private var fallbackImage: some View {
        Image(systemName: group.glyph)
            .resizable()
            .scaledToFit()
            .foregroundStyle(DSColor.textSecondary)
            .padding(1)
    }
}
