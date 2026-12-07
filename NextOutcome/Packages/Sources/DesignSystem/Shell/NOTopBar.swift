import SwiftUI

/// Standalone public branding for hosts without a native navigation toolbar.
/// Root's ShellChrome uses its actual `.principal` item instead; no second brand
/// or personal Account button is rendered there.
public struct NOTopBar: View {
    // Retained for source compatibility; the public bar exposes no personal actions.
    public init(onGift: @escaping () -> Void = {}, onBell: @escaping () -> Void = {}, onAvatar: @escaping () -> Void = {}) {}

    public var body: some View {
        RootHeaderBrand()
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, DSLayout.margin)
            .padding(.vertical, DSLayout.spacingSmall)
    }
}
