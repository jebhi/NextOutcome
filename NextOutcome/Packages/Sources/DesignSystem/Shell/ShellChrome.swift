import SwiftUI

/// Public tab-root chrome; pushed details retain their own navigation/back items.
/// Personal controls belong to the Account tab, not a duplicate header sheet.
public struct ShellChrome<Content: View>: View {
    @State private var railProgress = HomeRailProgress()
    private let tabs: [HubTab]
    @Binding private var selectedCategory: HubTab
    private let showsCategoryRail: Bool
    private let content: Content
    @Environment(\.rootHeaderScrollScope) private var scrollScope

    public init(
        tabs: [HubTab] = HubTab.fallbackNav,
        selectedCategory: Binding<HubTab>,
        showsCategoryRail: Bool = true,
        showsTopBar: Bool = true,
        // Source-compatible with existing previews/clients. Public chrome no longer
        // renders these account/rewards/notifications entry points.
        onGift: @escaping () -> Void = {},
        onBell: @escaping () -> Void = {},
        onAvatar: @escaping () -> Void = {},
        @ViewBuilder content: () -> Content
    ) {
        self.tabs = tabs
        self._selectedCategory = selectedCategory
        self.showsCategoryRail = showsCategoryRail
        self.content = content()
    }

    private var collapseProgress: Double {
        scrollScope?.collapseProgress ?? 0
    }

    public var body: some View {
        let brandHeight = CGFloat(RootHeaderLayout.brandHeight)
        let collapsedHeight = -CGFloat(RootHeaderLayout.translation(progress: collapseProgress))
        AccentGlowBackground {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .rootContentUnderlap()
                // Follow only the active collapse travel instead of a static -brandHeight
                // shift so returning from another tab/page never clips top cards under the rail.
                .padding(.top, -collapsedHeight)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                RootHeaderBrand()
                    .frame(maxWidth: .infinity)
                    .frame(height: brandHeight)
                    .frame(height: brandHeight - collapsedHeight, alignment: .bottom)
                    .clipped()
                    .allowsHitTesting(false)
                if showsCategoryRail {
                    CategoryRail(tabs: tabs, selected: $selectedCategory)
                }
            }
            .background(DSColor.background)
            // Keep the feed viewport steady while the rail and its touch area
            // move together directly below the visible part of the brand.
            .padding(.bottom, collapsedHeight)
        }
        .environment(\.homeRailProgress, showsCategoryRail ? railProgress : nil)
        .toolbar(.hidden, for: .navigationBar)
    }
}
