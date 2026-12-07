import SwiftUI
import MarketsDomain

public struct LiveUpDownCard: View {
    private let event: Event
    public init(event: Event) { self.event = event }
    public var body: some View { UpDownQuoteCard(source: event) }
}
