import SwiftUI
import MarketsDomain

public struct CryptoStrikeCard: View {
    private let event: Event
    public init(event: Event, kind: CryptoMarketKind) { self.event = event }
    public var body: some View { EventQuoteCard(source: event) }
}
