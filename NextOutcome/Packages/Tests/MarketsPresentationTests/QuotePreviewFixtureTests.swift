#if canImport(UIKit) && canImport(SwiftUI)
import XCTest
import SwiftUI
import UIKit
import MarketsDomain
import DesignSystem
import OrderbookDomain
import OrderbookPresentation
@testable import MarketsPresentation

/// Deterministic production-card fixtures. Unlike the network-driven XCUITests these
/// own catalogue quotes, timestamps and the local stream; no root/launch test hook needed.
@MainActor
final class QuotePreviewFixtureTests: XCTestCase {
    func testHomeAndHotBinaryAndGroupedQuotesRenderWithoutNetwork() async throws {
        let events = Self.events()
        let content = NavigationStack {
            VStack(spacing: 16) {
                EventQuoteCard(source: events[0])
                EventQuoteCard(source: events[1], outcomeLimit: 3)
                EventQuoteCard(source: events[2])
            }.padding(16)
        }
        let hosted = await host(content.environment(\.isHomeFeedActive, false))
        defer { hosted.close() }
        attach(hosted, name: "Home binary grouped missing quotes")
        XCTAssertGreaterThan(hosted.controller.view.bounds.width, 300)
        assertQuoteFramesAndValues(hosted, expected: ["9% probability", "99% probability", "1% probability", "100% probability", "Unavailable probability"])
        let hot = await host(NavigationStack {
            HotMarketsCarousel(events: [events[0], events[1]])
        }.environment(\.isHomeFeedActive, false))
        defer { hot.close() }
        attach(hot, name: "Hot deterministic quote cards")
        assertQuoteFramesAndValues(hot, expected: ["9% probability"])
    }

    func testBreakingNamedAndNonYesCandidatesRenderBothQuotesAtNarrowAndLargeType() async throws {
        let events = Self.events()
        for width in [CGFloat(320), CGFloat(390)] {
            let fixture = NavigationStack {
                VStack(spacing: 16) {
                    MoverRow(rank: 1, mover: Self.mover())
                    MoverCandidateRow(market: events[0].markets[0], eventID: events[0].id, onTrade: { _, _ in })
                    MoverCandidateRow(market: events[3].markets[0], eventID: events[3].id, onTrade: { _, _ in })
                    HotMoversCarousel(movers: [Self.mover()])
                }.padding(16)
            }
            .environment(\.isHomeFeedActive, false)
            .environment(\.dynamicTypeSize, .accessibility1)
            let hosted = await host(fixture, width: width)
            attach(hosted, name: "Breaking deterministic candidates \(Int(width))")
            XCTAssertEqual(hosted.controller.view.bounds.width, width, accuracy: 0.5)
            assertQuoteFramesAndValues(hosted, expected: ["9% probability", "51% probability"])
            hosted.close()
        }
    }

    func testBreakingCandidateRawSubCentPairKeepsBothTitlesAndFitsNarrowLargeType() async throws {
        let raw = Self.market("sub-cent", [("sub-yes", "Yes", 0.004), ("sub-no", "No", 0.996)])
        for width in [CGFloat(320), 390] {
            for type in [DynamicTypeSize.large, .accessibility1] {
                let fixture = NavigationStack {
                    MoverCandidateRow(market: raw, eventID: "sub-cent-event", onTrade: { _, _ in }).padding(16)
                }
                .environment(\.isHomeFeedActive, false)
                .environment(\.dynamicTypeSize, type)
                let hosted = await host(fixture, width: width)
                defer { hosted.close() }
                assertQuoteFramesAndValues(hosted, expected: ["1% probability", "99% probability"], expectedLabels: ["Buy Yes", "Buy No"])
                attach(hosted, name: "Breaking raw sub-cent pair \(Int(width)) \(type)")
            }
        }
    }

    func testPreviewActionGoesDirectlyToPaperBuyWithTheRepricedMarketAndTypedSide() throws {
        let market = Self.events()[0].markets[0].repriced(["fixture-yes-token": 0.10])
        let row = EventQuotePreviewRow(market: market, outcome: market.primaryOutcome)
        var boughtMarket: Market?
        var boughtSide: Side?
        var boughtMover = false
        let purchase = PreviewPurchaseAction(market: { market, side in
            boughtMarket = market; boughtSide = side
        }, mover: { _ in boughtMover = true })
        let action = try XCTUnwrap(quotePreviewPurchaseAction(for: row, purchase: purchase))
        action()
        XCTAssertEqual(boughtMarket?.primaryOutcome?.price, 0.10)
        XCTAssertEqual(boughtMarket?.id, market.id)
        guard case .yes? = boughtSide else { return XCTFail("the paper purchase side must remain Yes") }
        XCTAssertFalse(boughtMover)
        let no = EventQuotePreviewRow(market: market, outcome: market.noOutcome)
        quotePreviewPurchaseAction(for: no, purchase: purchase)?()
        guard case .no? = boughtSide else { return XCTFail("second outcome must remain the paper No side") }
        XCTAssertNil(quotePreviewPurchaseAction(for: row, purchase: nil))
        let unavailable = EventQuotePreviewRow(market: market, outcome: nil)
        XCTAssertNil(quotePreviewPurchaseAction(for: unavailable, purchase: purchase))
    }

    func testBreakingResolvesRealTokenReceivesLocalQuoteAndCancelsOffscreen() async throws {
        let subscribed = expectation(description: "real outcome token subscriptions")
        subscribed.expectedFulfillmentCount = 2
        let cancelled = expectation(description: "offscreen subscriptions cancelled")
        cancelled.expectedFulfillmentCount = 2
        let updated = expectation(description: "local real-token update rendered")
        let stream = QuoteFixtureStream(onSubscribe: { _ in subscribed.fulfill() }, onCancel: { _ in cancelled.fulfill() })
        let event = Self.events()[0]
        let factory = MoversDetailViewModelFactory { mover in
            MoversDetailViewModel(mover: mover, fetchEvent: { _ in event }, makeSocialStrip: { _, _, _ in Self.socialFixture() })
        }
        let fixture = LiveMoverContent(mover: Self.mover()) { row, price in
            ProbabilityQuoteColumns(price: price)
                .onChange(of: row?.quote.percentText) { _, new in if new == "40%" { updated.fulfill() } }
        }
        .environment(\.moversDetailFactory, factory)
        .environment(\.probabilityStream, stream)
        .environment(\.isHomeFeedActive, true)
        .environment(\.scenePhase, .active)
        let hosted = await host(fixture)
        await fulfillment(of: [subscribed], timeout: 3)
        XCTAssertEqual(Set(stream.assets), Set(["fixture-yes-token", "fixture-no-token"]))
        XCTAssertFalse(stream.assets.contains(Self.mover().id))
        stream.send(0.4, asset: "fixture-yes-token")
        await fulfillment(of: [updated], timeout: 3)
        attach(hosted, name: "Breaking real-token deterministic update")
        hosted.close()
        await fulfillment(of: [cancelled], timeout: 3)
    }

    func testMissingBreakingMarketCannotSubscribeToMoverIDOrUnrelatedFirstMarket() async throws {
        let fetched = expectation(description: "catalogue resolved")
        let wrongSubscription = expectation(description: "no fabricated token subscription")
        wrongSubscription.isInverted = true
        let unrelated = Self.events()[3]
        let stream = QuoteFixtureStream(onSubscribe: { _ in wrongSubscription.fulfill() }, onCancel: { _ in })
        let factory = MoversDetailViewModelFactory { mover in
            MoversDetailViewModel(mover: mover, fetchEvent: { _ in fetched.fulfill(); return unrelated },
                                 makeSocialStrip: { _, _, _ in Self.socialFixture() })
        }
        let hosted = await host(LiveMoverContent(mover: Self.mover()) { _, price in ProbabilityQuoteColumns(price: price) }
            .environment(\.moversDetailFactory, factory).environment(\.probabilityStream, stream)
            .environment(\.isHomeFeedActive, true).environment(\.scenePhase, .active))
        defer { hosted.close() }
        await fulfillment(of: [fetched], timeout: 3)
        await fulfillment(of: [wrongSubscription], timeout: 0.25)
        XCTAssertTrue(stream.assets.isEmpty)
    }

    private func host<Content: View>(_ content: Content, width: CGFloat = 390) async -> HostedQuoteFixture {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 844))
        let controller = UIHostingController(rootView: AnyView(content.background(DSColor.background)))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
        await Task.yield()
        return HostedQuoteFixture(window: window, controller: controller)
    }
    private func assertQuoteFramesAndValues(_ hosted: HostedQuoteFixture, expected: [String], expectedLabels: [String] = [],
                                           file: StaticString = #filePath, line: UInt = #line) {
        var seen = Set<ObjectIdentifier>()
        func collect(_ node: NSObject, depth: Int = 0) -> [NSObject] {
            guard depth < 20, seen.insert(ObjectIdentifier(node)).inserted else { return [] }
            var result: [NSObject] = []
            if let value = node.accessibilityValue, value.contains("payout") { result.append(node) }
            if let view = node as? UIView { result += view.subviews.flatMap { collect($0, depth: depth + 1) } }
            let count = node.accessibilityElementCount()
            if count > 0 && count < 500 {
                for index in 0..<count {
                    if let child = node.accessibilityElement(at: index) as? NSObject { result += collect(child, depth: depth + 1) }
                }
            }
            return result
        }
        let elements = collect(hosted.controller.view)
        for label in expectedLabels {
            XCTAssertTrue(elements.contains { $0.accessibilityLabel == label }, "missing visible/accessibility purchase title \(label)", file: file, line: line)
        }
        let values = elements.compactMap(\.accessibilityValue)
        for expected in expected {
            XCTAssertTrue(values.contains { $0.contains(expected) }, "missing actual quote accessibility value \(expected)", file: file, line: line)
        }
        let bounds = UIAccessibility.convertToScreenCoordinates(hosted.controller.view.bounds, in: hosted.controller.view)
        for element in elements where element.accessibilityFrame.intersects(bounds) {
            let frame = element.accessibilityFrame
            XCTAssertGreaterThan(frame.width, 0, file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.minX, bounds.minX - 1, "left quote edge cropped", file: file, line: line)
            XCTAssertLessThanOrEqual(frame.maxX, bounds.maxX + 1, "right quote edge cropped", file: file, line: line)
        }
    }

    private func attach(_ hosted: HostedQuoteFixture, name: String) {
        let image = UIGraphicsImageRenderer(bounds: hosted.controller.view.bounds).image { _ in
            hosted.controller.view.drawHierarchy(in: hosted.controller.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
    private static func market(_ id: String, _ quotes: [(String, String, Decimal)]) -> Market {
        Market(id: id, question: "Deterministic \(id)", slug: id,
               outcomes: quotes.map { Outcome(id: $0.0, title: $0.1, price: $0.2) },
               volume: 1000, liquidity: 500, endDate: nil, isResolved: false, imageURL: nil)
    }
    private static func events() -> [Event] {
        let binary = market("fixture-market-id", [("fixture-no-token", "No", 0.91), ("fixture-yes-token", "Yes", 0.09)])
        let low = market("low", [("low-yes", "Yes", 0.01), ("low-no", "No", 0.99)])
        let high = market("high", [("high-yes", "Yes", 0.99), ("high-no", "No", 0.01)])
        let certain = market("certain", [("certain-yes", "Yes", 1), ("certain-no", "No", 0)])
        let missing = market("missing", [])
        let direction = market("direction", [("up", "Up", 0.51), ("down", "Down", 0.49)])
        return [[binary], [low, high, certain], [missing], [direction]].enumerated().map { index, markets in
            Event(id: "fixture-event-\(index)", title: "Deterministic quote fixture \(index)", slug: "fixture-event-\(index)",
                  markets: markets, volume: 1000, imageURL: nil)
        }
    }
    private static func mover() -> Mover {
        Mover(id: "fixture-market-id", question: "Deterministic Breaking quote", eventSlug: "fixture-event-0",
              eventTitle: "Deterministic Breaking", imageURL: nil, probability: 0.09, dayChange: 0.01, volume24h: 1000)
    }
    private static func socialFixture() -> SocialStripViewModel {
        let repository = StubMarketRepository()
        return SocialStripViewModel(eventID: "fixture-event-0", conditionId: nil,
            fetchComments: .init(repository: repository), fetchHolders: .init(repository: repository),
            fetchActivity: .init(repository: repository), fetchCommenterPositions: .init(repository: repository))
    }
}

@MainActor
private struct HostedQuoteFixture {
    let window: UIWindow
    let controller: UIHostingController<AnyView>
    func close() {
        controller.rootView = AnyView(EmptyView())
        window.isHidden = true
        window.rootViewController = nil
    }
}

private final class QuoteFixtureStream: ProbabilityStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var subscriptions: [String: AsyncStream<Decimal>.Continuation] = [:]
    private let onSubscribe: @Sendable (String) -> Void
    private let onCancel: @Sendable (String) -> Void
    init(onSubscribe: @escaping @Sendable (String) -> Void, onCancel: @escaping @Sendable (String) -> Void) {
        self.onSubscribe = onSubscribe; self.onCancel = onCancel
    }
    var assets: [String] { lock.withLock { Array(subscriptions.keys) } }
    func prices(assetID: String) -> AsyncStream<Decimal> {
        AsyncStream { continuation in
            lock.withLock { subscriptions[assetID] = continuation }
            continuation.onTermination = { [onCancel] _ in onCancel(assetID) }
            onSubscribe(assetID)
        }
    }
    func send(_ value: Decimal, asset: String) {
        let continuation = lock.withLock { subscriptions[asset] }
        continuation?.yield(value)
    }
}
#endif
