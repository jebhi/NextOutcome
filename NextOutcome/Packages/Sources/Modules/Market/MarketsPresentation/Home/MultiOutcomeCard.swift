import SwiftUI
import MarketsDomain
import DesignSystem

public struct MultiOutcomeCard: View {
    private let event: Event
    public init(event: Event) { self.event = event }
    public var body: some View { EventQuoteCard(source: event) }
}

struct CardIcon: View {
    let url: URL?
    var size: CGFloat = 36
    var body: some View {
        CachedRemoteImage(url: url, maxPointSize: size) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.white.opacity(0.07))
                .overlay {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .foregroundStyle(.secondary)
                }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}
