import SwiftUI
import MarketsDomain

public struct CryptoUpDownCard: View {
    private let event: Event
    public init(event: Event) { self.event = event }
    public var body: some View {
        UpDownQuoteCard(source: event)
            .accessibilityIdentifier("home.liveWindow.\(event.id)")
    }
}
