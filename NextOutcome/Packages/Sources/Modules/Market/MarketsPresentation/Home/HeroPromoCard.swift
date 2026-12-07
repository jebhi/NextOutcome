import SwiftUI
import MarketsDomain

public struct HeroPromoCard: View {
    private let event: Event
    public init(event: Event) { self.event = event }
    public var body: some View { EventQuoteCard(source: event) }
}
