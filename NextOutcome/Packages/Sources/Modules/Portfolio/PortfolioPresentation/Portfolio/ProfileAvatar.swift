import SwiftUI
import DesignSystem

/// A circular profile picture, or the shared person placeholder when there is none.
/// The simulated owner never has a picture URL, so the Portfolio header and the public
/// profile identity header draw the same placeholder.
public struct ProfileAvatar: View {
    private let url: URL?
    private let size: CGFloat

    public init(url: URL?, size: CGFloat) {
        self.url = url
        self.size = size
    }

    public var body: some View {
        Group {
            if let url {
                CachedRemoteImage(url: url, maxPointSize: size) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var placeholder: some View {
        Circle().fill(DSColor.surfaceElevated)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.375))
                    .foregroundStyle(DSColor.textSecondary.opacity(0.55))
            }
    }
}
