import SwiftUI
import DesignSystem

struct PoliticalCandidatePortrait: View {
    let url: URL?
    var size: CGFloat = 24

    var body: some View {
        CachedRemoteImage(url: url, maxPointSize: size) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Circle().fill(.secondary.opacity(0.1))
                .overlay(Image(systemName: "person.fill").font(.system(size: size * 0.5)).foregroundStyle(.secondary))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
