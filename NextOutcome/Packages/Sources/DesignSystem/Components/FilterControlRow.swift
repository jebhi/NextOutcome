import SwiftUI

/// One horizontal level of native glass menus below a section's featured markets.
public struct FilterControlRow<Content: View>: View {
    private let horizontalInset: CGFloat
    private let content: Content

    public init(horizontalInset: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.horizontalInset = horizontalInset
        self.content = content()
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) { content }
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, 8)
            }
        }
    }
}
