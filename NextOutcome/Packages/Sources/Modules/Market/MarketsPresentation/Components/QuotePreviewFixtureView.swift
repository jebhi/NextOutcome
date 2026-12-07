import SwiftUI
import MarketsDomain
import DesignSystem
import TradingPresentation

/// Explicitly labelled, locally controlled visual fixture. The app may route
/// -quotePreviewFixture here; it never subscribes fake token IDs or saves paper fills.
public struct QuotePreviewFixtureView: View {
    @State private var step = 0
    @State private var reduced = false
    @State private var largeText = false
    @State private var tradeContext: TradeSheetContext?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.tradeSubmitter) private var submitter
    public init() {}

    private static let probabilities: [Decimal] = [0.09, 0.10, 0.99, 1, 0, 0.33, 0.5, Decimal(string: "0.000000001")!,
                                                   0.004, 0.996, 0.123456, Decimal(string: "0.999999999")!]
    private static let payouts: [Decimal?] = [54.12, 82.63, 96.19, 10.12, 127.76, nil, 2063]
    private var price: Decimal { Self.probabilities[step % Self.probabilities.count] }
    private var market: Market { Self.market("fixture-market", price: price) }
    private var event: Event { Self.event("binary", markets: [market]) }
    private var mover: Mover {
        Mover(id: market.id, question: "Fixture Breaking probability", eventSlug: event.slug,
              eventTitle: event.title, imageURL: nil, probability: price, dayChange: 0.01, volume24h: 1000)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Deterministic fixture prices · no network · no saved fills")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                    HStack {
                        Button("Next quote") { step += 1 }.accessibilityIdentifier("quote.fixture.next")
                        Button("Reset") { step = 0 }.accessibilityIdentifier("quote.fixture.reset")
                        Spacer()
                        Text("Step \(step)").font(.caption.monospacedDigit())
                    }
                    Toggle("Reduce motion", isOn: $reduced).accessibilityIdentifier("quote.fixture.reduceMotion")
                    Toggle("Large text", isOn: $largeText).accessibilityIdentifier("quote.fixture.largeText")
                    Text("Home · binary").font(.headline)
                    EventQuoteCard(source: event)
                    Text("Home · grouped candidates").font(.headline)
                    EventQuoteCard(source: Self.event("grouped", markets: [market,
                        Self.market("candidate-b", price: 0.33), Self.market("candidate-c", price: 0.01)]))
                    Text("Home · unavailable / invalid").font(.headline)
                    EventQuoteCard(source: Self.event("missing", markets: [Self.emptyMarket(), Self.market("invalid", price: .nan)]))
                    Text("Hot").font(.headline)
                    HotMarketsCarousel(events: [event, Self.event("certain", markets: [Self.market("certain", price: 1)])])
                    Text("Breaking").font(.headline)
                    MoverRow(rank: 1, mover: mover)
                    MoverCandidateRow(market: market, eventID: event.id) { market, side in
                        tradeContext = .init(market: market, side: side)
                    }
                    HotMoversCarousel(movers: [mover])
                    HStack {
                        Text("Payout wheel").font(.headline)
                        Spacer()
                        GlyphMotionNumber(value: Self.payouts[step % Self.payouts.count],
                                          pointSize: largeText ? 32 : 20, role: .payout, alignment: .leading)
                            .accessibilityLabel("Payout wheel")
                            .accessibilityIdentifier("quote.fixture.payout")
                    }
                }.padding(16)
            }
            .background(DSColor.background)
            .navigationTitle("Quote fixtures")
            .tradeSheet(item: $tradeContext) { context in
                TradeSheet(viewModel: .init(market: context.market, side: context.side, submitter: submitter))
                    .environment(\.paperAccount, nil)
            }
            .environment(\.previewPurchase, PreviewPurchaseAction(market: { market, side in
                tradeContext = .init(market: market, side: side)
            }, mover: { _ in
                tradeContext = .init(market: market, side: .yes)
            }))
            .environment(\.isHomeFeedActive, false)
            .environment(\.moversDetailFactory, nil)
            .environment(\.sportsTeamDirectory, nil)
            .environment(\.glyphNumberReduceMotionOverride, reduced || systemReduceMotion)
            .environment(\.dynamicTypeSize, largeText ? .accessibility1 : .large)
        }
        .accessibilityIdentifier("quote.fixture.screen")
    }

    private static func market(_ id: String, price: Decimal) -> Market {
        Market(id: id, question: "Fixture \(id)", slug: id,
               outcomes: [Outcome(id: id + "-yes-token", title: "Yes", price: price),
                          Outcome(id: id + "-no-token", title: "No", price: price.isNaN ? .nan : 1 - price)],
               volume: 1000, liquidity: 500, endDate: nil, isResolved: false, imageURL: nil)
    }
    private static func emptyMarket() -> Market {
        Market(id: "missing", question: "Fixture missing outcome", slug: "missing", outcomes: [],
               volume: 0, liquidity: 0, endDate: nil, isResolved: false, imageURL: nil)
    }
    private static func event(_ id: String, markets: [Market]) -> Event {
        Event(id: "fixture-" + id, title: "Fixture " + id, slug: "fixture-" + id,
              markets: markets, volume: 1000, imageURL: nil)
    }
}
