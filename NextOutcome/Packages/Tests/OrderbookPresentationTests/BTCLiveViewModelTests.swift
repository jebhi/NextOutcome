//
//  BTCLiveViewModelTests.swift
//  NextOutcome
//
//  Created by Sok Pich on 03/07/2026.
//

import XCTest
@testable import OrderbookPresentation
import OrderbookDomain
import SharedDomain
import Foundation
import Observation

/// Deterministic gate used to hold a fake repository call open until the test explicitly
/// releases it, so races (e.g. teardown vs. a late-completing load) don't depend on
/// sleep timing. Mirrors the pattern used in EventChartViewModelTests.
private actor Gate {
    private var isReleased = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isReleased { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        isReleased = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

/// Minimal fake `OrderbookRepository`. `historyGate`, when set, blocks `priceHistory`
/// until released, so tests can control exactly when `load()` completes.
private final class FakeOrderbookRepository: OrderbookRepository, @unchecked Sendable {
    private let requestLock = NSLock()
    private var _bookRequestCount = 0
    private var _tradeRequestScopes: [([String], [String]?, Int)] = []
    var bookRequestCount: Int { requestLock.withLock { _bookRequestCount } }
    var tradeRequestCount: Int { requestLock.withLock { _tradeRequestScopes.count } }
    var tradeRequestScopes: [([String], [String]?, Int)] { requestLock.withLock { _tradeRequestScopes } }
    var tradeFixtures: [RecentTrade] = []
    var points: [PriceHistoryPoint] = []
    var serverNow: Date = Date()
    var historyGate: Gate?
    var historyError: Error?
    var timeError: Error?
    var snapshotBook = OrderBook(assetID: "asset-1")

    func book(assetID: String) async throws -> OrderBook {
        requestLock.withLock { _bookRequestCount += 1 }
        return snapshotBook
    }

    func priceHistory(assetID: String, interval: PriceHistoryInterval) async throws -> [PriceHistoryPoint] {
        if let historyGate {
            await historyGate.wait()
        }
        if let historyError { throw historyError }
        return points
    }

    func serverTime() async throws -> Date {
        if let timeError { throw timeError }
        return serverNow
    }

    func recentTrades(eventID: String, limit: Int) async throws -> [RecentTrade] {
        requestLock.withLock { _tradeRequestScopes.append(([eventID], nil, limit)) }
        return tradeFixtures
    }

    func recentTrades(conditionIDs: [String], assetIDs: [String]?, limit: Int) async throws -> [RecentTrade] {
        requestLock.withLock { _tradeRequestScopes.append((conditionIDs, assetIDs, limit)) }
        return tradeFixtures
    }
}

/// No-op streaming source: never yields, so `streamBook()` just idles until cancelled.
private struct FakeMarketStreaming: MarketStreaming {
    func events(assetID: String) -> AsyncStream<OrderBookEvent> {
        AsyncStream { _ in }
    }
}

/// Preset crypto-price streamer: emits the given live points (in order) and stays open,
/// matching the production subscription until the consuming page is stopped.
private struct FakeCryptoSpotPriceStreaming: CryptoSpotPriceStreaming {
    var points: [CryptoSpotPricePoint] = []
    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        AsyncStream { continuation in
            points.forEach { continuation.yield($0) }
        }
    }
}

/// Minimal fake `CryptoSpotPriceRepository`. Returns whatever's currently set on
/// `points`/`window`, so a test can mutate them between polls to simulate a live update.
///
/// The view model calls this from several concurrently running tasks (spot seed, window
/// poll, candle pages), so every touch of the mutable state goes through `lock` — the
/// `@unchecked Sendable` is otherwise a lie that segfaults the suite intermittently.
private final class FakeCryptoSpotPriceRepository: CryptoSpotPriceRepository, @unchecked Sendable {
    private let lock = NSLock()

    private var _points: [CryptoSpotPricePoint] = []
    var points: [CryptoSpotPricePoint] {
        get { lock.withLock { _points } }
        set { lock.withLock { _points = newValue } }
    }

    private var _window = CryptoPriceWindow(
        openPrice: 0, closePrice: nil, timestamp: Date(), completed: false
    )
    var window: CryptoPriceWindow {
        get { lock.withLock { _window } }
        set { lock.withLock { _window = newValue } }
    }

    /// The `symbol` argument each call was actually invoked with, so tests can assert
    /// the view model doesn't hardcode "BTC" for a non-Bitcoin market.
    private var _requestedSymbols: [String] = []
    var requestedSymbols: [String] { lock.withLock { _requestedSymbols } }

    /// Successive pages returned by `candles` (first call gets the first page, and so
    /// on); once exhausted, further calls return `[]`. Defaults to no pages, so tests
    /// that don't care about candle history exercise the bucketing fallback.
    private var _candlePages: [[Candle]] = []
    var candlePages: [[Candle]] {
        get { lock.withLock { _candlePages } }
        set { lock.withLock { _candlePages = newValue } }
    }

    /// The `before` cursor of each `candles` call, so pagination tests can assert the
    /// view model walks backwards from its oldest loaded candle.
    private var _candleBeforeCursors: [Date?] = []
    var candleBeforeCursors: [Date?] { lock.withLock { _candleBeforeCursors } }

    func spotPriceHistory(symbol: String, eventStart: Date, eventEnd: Date) async throws -> [CryptoSpotPricePoint] {
        lock.withLock {
            _requestedSymbols.append(symbol)
            return _points
        }
    }

    func priceWindow(symbol: String, eventStart: Date, eventEnd: Date) async throws -> CryptoPriceWindow {
        lock.withLock {
            _requestedSymbols.append(symbol)
            return _window
        }
    }

    func candles(symbol: String, interval: CandleInterval, before: Date?) async throws -> [Candle] {
        lock.withLock {
            _requestedSymbols.append(symbol)
            _candleBeforeCursors.append(before)
            guard !_candlePages.isEmpty else { return [] }
            return _candlePages.removeFirst()
        }
    }
}

final class BTCLiveViewModelTests: XCTestCase {
    @MainActor
    private func makeVM(
        repository: FakeOrderbookRepository,
        windowEnd: Date,
        tradeAssetIDs: [String] = [],
        conditionID: String? = nil,
        eventID: String = "event-1",
        symbol: String = "BTC",
        windowInterval: TimeInterval = 300,
        spotRepository: FakeCryptoSpotPriceRepository = FakeCryptoSpotPriceRepository(),
        spotStreamer: any CryptoSpotPriceStreaming = FakeCryptoSpotPriceStreaming(),
        fetchSettlement: @escaping @Sendable () async throws -> BTCLiveViewModel.Settlement? = { nil },
        onQuickBet: @escaping @MainActor (BTCLiveViewModel.BetSide, Int) -> Void = { _, _ in }
    ) -> BTCLiveViewModel {
        BTCLiveViewModel(
            assetID: "asset-1",
            tradeAssetIDs: tradeAssetIDs,
            conditionID: conditionID,
            eventID: eventID,
            windowEnd: windowEnd,
            title: "BTC Up or Down 5m",
            iconURL: nil,
            symbol: symbol,
            windowInterval: windowInterval,
            fetchHistory: FetchPriceHistoryUseCase(repository: repository),
            fetchServerTime: FetchServerTimeUseCase(repository: repository),
            fetchRecentTrades: FetchRecentTradesUseCase(repository: repository),
            observeBook: ObserveOrderBookUseCase(repository: repository, stream: FakeMarketStreaming()),
            observeSpotPrice: ObserveCryptoSpotPriceUseCase(repository: spotRepository, stream: spotStreamer),
            fetchPriceWindow: FetchCryptoPriceWindowUseCase(repository: spotRepository),
            fetchCandles: FetchCryptoCandlesUseCase(repository: spotRepository),
            // Unthrottled: these tests drive the feeds with `Task.yield()` loops, which
            // advance cooperative scheduling but not the wall clock the throttle waits on.
            // The throttle itself is covered by `AsyncThrottleTests`.
            updateInterval: .zero,
            fetchSettlement: fetchSettlement,
            onQuickBet: onQuickBet
        )
    }

    /// A page of `count` flat 5-minute candles ending with the bucket that starts at
    /// `lastStart`, oldest first.
    private func candlePage(endingAt lastStart: Date, count: Int, price: Decimal = 63_000) -> [Candle] {
        (0..<count).map { offset in
            let start = lastStart.addingTimeInterval(-300 * Double(count - 1 - offset))
            return Candle(open: price, high: price, low: price, close: price, start: start)
        }
    }

    /// Regression test for the sliding-window bug: `priceToBeat` must be pinned to the
    /// window's fixed open time (`windowEnd - windowInterval`), not to the server-time
    /// anchor (`now`). We drive the VM's notion of "now" via the fake repository's
    /// `serverTime()` seam — first close to window open, then re-anchored far later
    /// (well past every sample-point boundary, crossing the 30s/90s spacing). Under the
    /// old buggy implementation (`now.addingTimeInterval(-windowInterval)`), advancing
    /// `now` by 90s+ would slide the window forward and pick a later sample; the fix
    /// derives `windowStart` from the fixed `windowEnd` alone, so `priceToBeat` must be
    /// bit-for-bit identical across both anchors.
    @MainActor
    func test_priceToBeat_staysConstant_asServerTimeAdvancesWithinWindow() async {
        let windowEnd = Date(timeIntervalSince1970: 1_000_000)
        let windowOpen = windowEnd.addingTimeInterval(-300) // windowInterval = 300s

        let repository = FakeOrderbookRepository()
        repository.points = [
            PriceHistoryPoint(date: windowOpen.addingTimeInterval(-120), price: 0.10), // before window
            PriceHistoryPoint(date: windowOpen, price: 0.42),                          // window open — expected pick
            PriceHistoryPoint(date: windowOpen.addingTimeInterval(30), price: 0.55),
            PriceHistoryPoint(date: windowOpen.addingTimeInterval(90), price: 0.61),
        ]
        repository.serverNow = windowOpen.addingTimeInterval(10)

        let spot = FakeCryptoSpotPriceRepository()
        spot.window = .init(openPrice: 63_945.94, closePrice: nil, timestamp: windowOpen, completed: false)
        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spot)
        defer { vm.stop() }
        await vm.retry() // drives load() synchronously to completion (awaited)

        let first = vm.priceToBeat
        XCTAssertEqual(first, 63_945.94)

        // Re-anchor the server-time seam far forward within the window (past the 30s and
        // 90s sample points) and re-load. A sliding window would now pick 0.55 or 0.61;
        // the fixed-anchor implementation must still pick 0.42.
        repository.serverNow = windowOpen.addingTimeInterval(180)
        await vm.retry()
        XCTAssertEqual(
            vm.priceToBeat, 63_945.94,
            "priceToBeat must stay pinned to the window open even after the server-time anchor advances 180s"
        )

        // Push the anchor all the way to windowEnd itself — the most aggressive case for
        // a sliding window (it would pick the very last sample, 0.61).
        repository.serverNow = windowEnd
        await vm.retry()
        XCTAssertEqual(
            vm.priceToBeat, 63_945.94,
            "priceToBeat must stay pinned to the window open even when the server-time anchor reaches windowEnd"
        )
        XCTAssertEqual(vm.priceToBeat, first)
    }

    /// Regression test for the hardcoded 5-minute window: the chart card used to be
    /// labelled "BTC 5m" no matter which market opened it, so tapping "ETH Up or Down
    /// Daily" produced a Bitcoin five-minute heading over an Ethereum daily chart.
    @MainActor
    func test_chartTitle_followsTheAssetAndCadenceItWasOpenedWith() {
        let repository = FakeOrderbookRepository()
        let windowEnd = Date(timeIntervalSince1970: 1_000_000)

        XCTAssertEqual(makeVM(repository: repository, windowEnd: windowEnd).chartTitle, "BTC 5m")
        XCTAssertEqual(
            makeVM(repository: repository, windowEnd: windowEnd, symbol: "ETH", windowInterval: 86_400).chartTitle,
            "ETH Daily"
        )
        XCTAssertEqual(
            makeVM(repository: repository, windowEnd: windowEnd, symbol: "SOL", windowInterval: 3_600).chartTitle,
            "SOL 1h"
        )
    }

    /// Regression test for the crushed candle chart: `candleWidth` is the width of one
    /// candle, which is only the same as `windowInterval` for the 5-minute series. The
    /// chart scales its visible x-domain by `candleWidth * visibleCandleCount`, so reading
    /// the betting window there laid a daily market's 22 hours of 15-minute candles out
    /// across 24 days — every candle stacked on the plot's left edge, no x-axis labels.
    @MainActor
    func test_candleWidth_isTheCandleIntervalNotTheBettingWindow() {
        let repository = FakeOrderbookRepository()
        let windowEnd = Date(timeIntervalSince1970: 1_000_000)

        let fiveMinute = makeVM(repository: repository, windowEnd: windowEnd)
        XCTAssertEqual(fiveMinute.candleWidth, 300)
        XCTAssertEqual(fiveMinute.candleWidth, fiveMinute.windowInterval)

        let daily = makeVM(repository: repository, windowEnd: windowEnd, symbol: "ETH", windowInterval: 86_400)
        let hourly = makeVM(repository: repository, windowEnd: windowEnd, symbol: "SOL", windowInterval: 3_600)
        defer { fiveMinute.stop(); daily.stop(); hourly.stop() }
        XCTAssertEqual(daily.candleWidth, 300, "The default one-hour history uses five-minute candles independently of the betting cadence")
        daily.selectHistoryRange(.oneDay)
        hourly.selectHistoryRange(.oneDay)
        XCTAssertEqual(daily.candleWidth, 900, "One-day history uses fifteen-minute candles, not a day-sized candle")
        XCTAssertEqual(hourly.candleWidth, 900)
    }

    /// The window length isn't only cosmetic — the window's *open* is `windowEnd` minus it,
    /// and that's what picks the price to beat. A daily market left on the 5-minute default
    /// took its price to beat from the final five minutes of a 24-hour window.
    @MainActor
    func test_priceToBeat_usesTheInjectedWindowLength() async {
        let windowEnd = Date(timeIntervalSince1970: 1_000_000)
        let repository = FakeOrderbookRepository()
        repository.serverNow = windowEnd.addingTimeInterval(-10)
        let dailySpot = FakeCryptoSpotPriceRepository()
        dailySpot.window = .init(openPrice: 3_000, closePrice: nil, timestamp: windowEnd.addingTimeInterval(-86400), completed: false)
        let shortSpot = FakeCryptoSpotPriceRepository()
        shortSpot.window = .init(openPrice: 63_000, closePrice: nil, timestamp: windowEnd.addingTimeInterval(-300), completed: false)
        let daily = makeVM(repository: repository, windowEnd: windowEnd, symbol: "ETH", windowInterval: 86_400, spotRepository: dailySpot)
        let fiveMinute = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: shortSpot)
        defer { daily.stop(); fiveMinute.stop() }
        await daily.retry(); await fiveMinute.retry()
        XCTAssertEqual(daily.windowStart, windowEnd.addingTimeInterval(-86_400))
        XCTAssertEqual(fiveMinute.windowStart, windowEnd.addingTimeInterval(-300))
        XCTAssertEqual(daily.priceToBeat, 3_000)
        XCTAssertEqual(fiveMinute.priceToBeat, 63_000)
    }

    /// Regression test for the teardown leak: calling `stop()` while the initial
    /// `load()` is still in flight must prevent that load from resurrecting the
    /// countdown ticker once it resolves. We gate `priceHistory` open, start the VM,
    /// stop it before the gate is released, then release the gate and verify the VM
    /// stays torn down (no ticking resumes, `isStopped` remains true).
    @MainActor
    func test_stopBeforeLoadCompletes_preventsTickerFromStartingAfterTeardown() async {
        let windowEnd = Date().addingTimeInterval(300)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: Date(), price: 0.5)]
        repository.serverNow = Date()
        let gate = Gate()
        repository.historyGate = gate

        let vm = makeVM(repository: repository, windowEnd: windowEnd)

        vm.start()
        // Let the unstructured load task actually start and block on the gate.
        for _ in 0..<10 { await Task.yield() }

        vm.stop()
        XCTAssertTrue(vm.isStopped)
        let countdownAtStop = vm.countdown

        // Now let the late load resolve. Per the fix, it must observe `isStopped` and
        // bail out before calling `startTicking()`.
        await gate.release()
        for _ in 0..<20 { await Task.yield() }

        // The VM must remain torn down: still stopped, and the countdown must not have
        // been mutated by a resurrected ticker (it never got the chance to start
        // ticking, so refreshCountdown never re-ran after teardown).
        XCTAssertTrue(vm.isStopped, "stop() state must not be undone by a late-completing load()")
        XCTAssertEqual(vm.countdown, countdownAtStop, "no ticker should have resumed updating the countdown after stop()")
    }

    /// `start()` must poll the spot-price feed and populate `spotState`/`currentPrice`
    /// from it — there's no other way this data reaches the VM (no WebSocket source).
    @MainActor
    func test_start_pollsSpotPrice_andPopulatesCurrentPrice() async {
        let windowEnd = Date().addingTimeInterval(180)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: Date(), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        spotRepository.points = [
            CryptoSpotPricePoint(date: Date().addingTimeInterval(-60), price: 63_945.94),
            CryptoSpotPricePoint(date: Date(), price: 63_961.25)
        ]
        spotRepository.window = CryptoPriceWindow(
            openPrice: 63_945.94, closePrice: nil, timestamp: Date(), completed: false
        )

        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spotRepository)
        vm.start()
        for _ in 0..<20 { await Task.yield() }
        vm.stop()

        XCTAssertEqual(vm.currentPrice, 63_961.25)
        XCTAssertEqual(vm.priceToBeat, 63_945.94, "priceToBeat must prefer the polled dollar window over the probability fallback")
        XCTAssertEqual(vm.priceDelta, 63_961.25 - 63_945.94)
    }

    /// `currentPrice` must follow the live RTDS socket tick, not just the REST seed — this is
    /// the whole point of moving off the 5-second poll. We seed the REST history with one
    /// stale sample, then have the fake streamer emit a newer tick; `currentPrice` must be the
    /// streamed value.
    @MainActor
    func test_start_streamsLiveSpotPrice_updatesCurrentPriceBeyondTheSeed() async {
        let windowEnd = Date().addingTimeInterval(180)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: Date(), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        spotRepository.points = [CryptoSpotPricePoint(date: Date().addingTimeInterval(-60), price: 63_000)]
        let streamer = FakeCryptoSpotPriceStreaming(points: [
            CryptoSpotPricePoint(date: Date(), price: 63_412.75)
        ])

        let vm = makeVM(
            repository: repository, windowEnd: windowEnd,
            spotRepository: spotRepository, spotStreamer: streamer
        )
        vm.start()
        for _ in 0..<50 { await Task.yield() }
        vm.stop()

        XCTAssertEqual(
            vm.currentPrice, 63_412.75,
            "currentPrice must reflect the live streamed tick, not just the REST seed"
        )
    }

    /// `.candles` mode builds from the dollar spot series, not the 0…1 probability
    /// series — a regression guard for the "repurposed to dollars" change.
    @MainActor
    func test_candles_bucketDollarSpotPrices_notProbability() async {
        let windowEnd = Date(timeIntervalSince1970: 1_000_000)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let bucketStart = windowEnd.addingTimeInterval(-300)
        spotRepository.points = [
            CryptoSpotPricePoint(date: bucketStart, price: 63_900),
            CryptoSpotPricePoint(date: bucketStart.addingTimeInterval(30), price: 64_100)
        ]

        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spotRepository)
        vm.start()
        for _ in 0..<20 { await Task.yield() }
        vm.stop()

        let candles = vm.candles
        XCTAssertEqual(candles.count, 1)
        XCTAssertEqual(candles.first?.open, 63_900)
        XCTAssertEqual(candles.first?.close, 64_100)
        XCTAssertEqual(candles.first?.high, 64_100)
    }

    /// Regression test: `spotPriceHistory` only ever returns ~1 sample per minute for
    /// this round (a checkpointed oracle price, not tick data). Bucketing those by a
    /// fixed time interval put at most one sample per bucket, so every candle degenerated
    /// to a flat dot with no visible body/wick ("candles not doing anything"). Each
    /// consecutive pair of real samples must become its own candle instead, so N samples
    /// produce N-1 candles, each reflecting an actual price move.
    @MainActor
    func test_candles_oneMinuteSpacedSamples_produceNonDegenerateCandles() async {
        let windowEnd = Date(timeIntervalSince1970: 1_000_200)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let start = windowEnd.addingTimeInterval(-300)
        spotRepository.points = [
            CryptoSpotPricePoint(date: start, price: 63_900),
            CryptoSpotPricePoint(date: start.addingTimeInterval(60), price: 63_950),
            CryptoSpotPricePoint(date: start.addingTimeInterval(120), price: 63_890),
            CryptoSpotPricePoint(date: start.addingTimeInterval(180), price: 64_010)
        ]

        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spotRepository)
        defer { vm.stop() }
        vm.start()
        await waitUntil { vm.currentPrice == 64_010 }
        // Let an empty server seed complete as well; it must not replace the full fallback.
        for _ in 0..<100 { await Task.yield() }

        // Superseded expectation. This used to assert 3 candles from 4 samples, because
        // candles were one-per-consecutive-pair — chosen to avoid the flat dots that a 60s
        // bucket produced on this ~1-sample-per-minute feed. That model was wrong: a candle
        // is the betting window itself, so four samples inside one 5-minute window are one
        // candle, forming in place. It still spans a real move (the wick carries the extremes
        // across the whole window), which is what the old assertion was really protecting.
        let candles = vm.candles
        guard let candle = candles.first else { return XCTFail("Window prices must produce a candle") }
        XCTAssertEqual(candles.count, 1, "four samples inside one 5-minute window are one candle")
        XCTAssertNotEqual(candle.high, candle.low, "the candle must still span a real price move")
        XCTAssertEqual(candle.open, 63_900, "opens at the window's first price")
        XCTAssertEqual(candle.close, 64_010, "closes at the latest price")
        XCTAssertEqual(candle.high, 64_010)
        XCTAssertEqual(candle.low, 63_890)
    }

    /// Regression test: this screen opens for any Up/Down crypto market (BTC, ETH, SOL,
    /// …), not just Bitcoin — `pollSpotPrice` must query the feed with the event's actual
    /// asset symbol, not a hardcoded "BTC". Without this, an Ethereum round's spot-price
    /// requests silently ask the server for BTC data, which never matches, so the chart
    /// (and "Price to beat"/"Current Price") stay empty forever.
    @MainActor
    func test_pollSpotPrice_usesTheProvidedSymbol_notHardcodedBTC() async {
        let windowEnd = Date().addingTimeInterval(300)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: Date(), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        spotRepository.points = [CryptoSpotPricePoint(date: Date(), price: 3_400)]

        let vm = makeVM(repository: repository, windowEnd: windowEnd, symbol: "ETH", spotRepository: spotRepository)
        vm.start()
        for _ in 0..<20 { await Task.yield() }
        vm.stop()

        XCTAssertFalse(spotRepository.requestedSymbols.isEmpty, "expected at least one poll to have fired")
        XCTAssertTrue(
            spotRepository.requestedSymbols.allSatisfy { $0 == "ETH" },
            "expected every spot-price request to use the event's own symbol (ETH), got \(spotRepository.requestedSymbols)"
        )
    }

    // MARK: - Real candle history (chainlink-candles feed)

    /// When the candle feed has history, `candles` must be that history — not candles
    /// bucketed out of the window-scoped spot series, which can only ever produce the
    /// single current window (the "one lone candle" bug).
    @MainActor
    func test_candles_preferServerCandleHistory_overWindowScopedBucketing() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        // The spot seed's last sample lands inside the forming candle's bucket, so it
        // legitimately folds into that candle whenever the candle page loads first. Keep
        // its price equal to the candle's so the fold is value-neutral and the assertion
        // doesn't depend on task ordering.
        spotRepository.points = [CryptoSpotPricePoint(date: windowEnd.addingTimeInterval(-120), price: 63_000)]
        let history = candlePage(endingAt: Date(timeIntervalSince1970: 999_600), count: 3)
        spotRepository.candlePages = [history]

        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spotRepository)
        vm.start()
        for _ in 0..<50 { await Task.yield() }
        vm.stop()

        XCTAssertEqual(vm.candles, history, "candles must come from the candle feed, not window bucketing")
    }

    /// A live tick inside the newest candle's bucket must update that forming candle
    /// (close/high/low), keeping the candle count stable.
    @MainActor
    func test_liveTick_foldsIntoFormingCandle() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        spotRepository.candlePages = [candlePage(endingAt: lastStart, count: 3)]
        let streamer = FakeCryptoSpotPriceStreaming(points: [
            CryptoSpotPricePoint(date: lastStart.addingTimeInterval(30), price: 64_250)
        ])

        let vm = makeVM(
            repository: repository, windowEnd: windowEnd,
            spotRepository: spotRepository, spotStreamer: streamer
        )
        vm.start()
        for _ in 0..<50 { await Task.yield() }
        vm.stop()

        XCTAssertEqual(vm.candles.count, 3, "a tick inside the forming bucket must not add a candle")
        XCTAssertEqual(vm.candles.last?.close, 64_250)
        XCTAssertEqual(vm.candles.last?.high, 64_250)
        XCTAssertEqual(vm.candles.last?.open, 63_000, "the forming candle's open must not move")
    }

    /// A live tick past the newest candle's bucket boundary must roll the chart into a
    /// new forming candle.
    @MainActor
    func test_liveTick_pastBucketBoundary_startsNewCandle() async {
        let windowEnd = Date(timeIntervalSince1970: 1_000_200)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        spotRepository.candlePages = [candlePage(endingAt: lastStart, count: 3)]
        let streamer = FakeCryptoSpotPriceStreaming(points: [
            CryptoSpotPricePoint(date: lastStart.addingTimeInterval(310), price: 63_700)
        ])

        let vm = makeVM(
            repository: repository, windowEnd: windowEnd,
            spotRepository: spotRepository, spotStreamer: streamer
        )
        vm.start()
        for _ in 0..<50 { await Task.yield() }
        vm.stop()

        XCTAssertEqual(vm.candles.count, 4, "a tick past the boundary must start the next candle")
        XCTAssertEqual(vm.candles.last?.start, lastStart.addingTimeInterval(300))
        XCTAssertEqual(vm.candles.last?.open, 63_700)
    }

    /// The seed load must page backwards automatically (up to `seedCandlePages` pages,
    /// exclusive `before` cursor from the oldest loaded candle), prepending older pages
    /// and flipping `hasMoreCandles` off once the server returns a short page. History
    /// depth is fixed up front because scroll-driven pagination proved unreliable (the
    /// chart-scroll binding desyncs under live ticks and teleported the viewport).
    @MainActor
    func test_seed_pagesBackwardsAutomatically_andStopsOnShortPage() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let firstPage = candlePage(endingAt: Date(timeIntervalSince1970: 999_600), count: 30)
        let oldestLoaded = firstPage.first!.start
        let olderPage = candlePage(endingAt: oldestLoaded.addingTimeInterval(-300), count: 2, price: 62_500)
        spotRepository.candlePages = [firstPage, olderPage]

        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spotRepository)
        vm.start()
        for _ in 0..<200 { await Task.yield() }
        vm.stop()

        XCTAssertEqual(vm.candles.count, 32)
        XCTAssertEqual(vm.candles.prefix(2).map(\.close), [62_500, 62_500], "older page must be prepended")
        XCTAssertEqual(spotRepository.candleBeforeCursors.count, 2)
        XCTAssertNil(spotRepository.candleBeforeCursors[0], "the first page has no cursor")
        XCTAssertEqual(spotRepository.candleBeforeCursors[1], oldestLoaded, "paging must cursor from the oldest loaded candle")
        XCTAssertFalse(vm.hasMoreCandles, "a short page means history is exhausted")
    }

    // MARK: - Candle chart y-band stability

    /// A page of `count` 5-minute candles spanning `low`…`high`, so the band has a real
    /// span to quantise (unlike `candlePage`, whose candles are flat).
    private func spreadCandlePage(
        endingAt lastStart: Date, count: Int, low: Decimal, high: Decimal
    ) -> [Candle] {
        (0..<count).map { offset in
            let start = lastStart.addingTimeInterval(-300 * Double(count - 1 - offset))
            return Candle(open: low, high: high, low: low, close: high, start: start)
        }
    }

    /// The regression test for the shimmying chart: live ticks that stay inside the band
    /// must not move the y-domain. Any movement rescales every candle and — via the
    /// y-axis label width — shifts them sideways too.
    @MainActor
    func test_candleDomainSurvivesTicksInsideTheBand() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        spotRepository.candlePages = [
            spreadCandlePage(endingAt: lastStart, count: 5, low: 63_000, high: 64_000)
        ]
        spotRepository.window = CryptoPriceWindow(
            openPrice: 63_500, closePrice: nil, timestamp: windowEnd, completed: false
        )
        // Ticks wandering well inside the loaded 63,000…64,000 series.
        let streamer = FakeCryptoSpotPriceStreaming(points: (0..<20).map { step in
            CryptoSpotPricePoint(
                date: lastStart.addingTimeInterval(Double(step) * 10),
                price: 63_400 + Decimal(step % 7) * 10
            )
        })

        let vm = makeVM(
            repository: repository, windowEnd: windowEnd,
            spotRepository: spotRepository, spotStreamer: streamer
        )
        vm.start()
        for _ in 0..<200 { await Task.yield() }
        let settled = vm.candleDomain
        for _ in 0..<200 { await Task.yield() }
        vm.stop()

        XCTAssertNotNil(settled)
        XCTAssertEqual(vm.candleDomain, settled, "an in-band tick must not move the y-domain")
        XCTAssertTrue(settled!.contains(63_000), "the band must still show the series' low")
        XCTAssertTrue(settled!.contains(64_000), "the band must still show the series' high")
    }

    /// Scrolling back into hours that traded at a different level must re-fit the band to
    /// that slice — the whole point of moving the fit out of the chart body was to keep this
    /// behaviour while paying for it only when the viewport actually moves.
    @MainActor
    func test_visibleRangeScrolledBackRefitsTheDomainToThatSlice() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        // Two eras: the older half traded near 50,000, the newer half near 63,000.
        let old = spreadCandlePage(
            endingAt: lastStart.addingTimeInterval(-300 * 5), count: 5, low: 50_000, high: 51_000
        )
        let recent = spreadCandlePage(endingAt: lastStart, count: 5, low: 63_000, high: 64_000)
        spotRepository.candlePages = [old + recent]

        let vm = makeVM(
            repository: repository, windowEnd: windowEnd, spotRepository: spotRepository
        )
        vm.start()
        for _ in 0..<200 { await Task.yield() }

        // Scrolled all the way back to the old era, live edge off screen.
        vm.updateVisibleCandleRange(
            old.first!.start...old.last!.start, includesLiveEdge: false
        )
        let scrolledBack = vm.candleDomain
        vm.stop()

        XCTAssertNotNil(scrolledBack)
        XCTAssertTrue(scrolledBack!.contains(50_000), "the historical slice must be in frame")
        XCTAssertTrue(scrolledBack!.contains(51_000))
        XCTAssertFalse(
            scrolledBack!.contains(63_500),
            "today's prices must not stretch a band fitted to history"
        )
    }

    /// Re-reporting the same viewport must be free: the chart's scroll handler fires on
    /// every frame of a drag, and a domain that republished each time would put the
    /// per-frame refit straight back.
    @MainActor
    func test_repeatedVisibleRangeReportsDoNotMoveTheDomain() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        spotRepository.candlePages = [
            spreadCandlePage(endingAt: lastStart, count: 5, low: 63_000, high: 64_000)
        ]

        let vm = makeVM(
            repository: repository, windowEnd: windowEnd, spotRepository: spotRepository
        )
        vm.start()
        for _ in 0..<200 { await Task.yield() }

        let range = lastStart.addingTimeInterval(-1_200)...lastStart.addingTimeInterval(300)
        vm.updateVisibleCandleRange(range, includesLiveEdge: true)
        let settled = vm.candleDomain
        for _ in 0..<10 { vm.updateVisibleCandleRange(range, includesLiveEdge: true) }
        vm.stop()

        XCTAssertNotNil(settled)
        XCTAssertEqual(vm.candleDomain, settled)
    }

    /// The band is stable, not frozen: a price that genuinely escapes it must widen it,
    /// or the live line would draw outside the plot.
    @MainActor
    func test_candleDomainWidensWhenAPriceEscapesIt() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        spotRepository.candlePages = [
            spreadCandlePage(endingAt: lastStart, count: 5, low: 63_000, high: 64_000)
        ]
        spotRepository.window = CryptoPriceWindow(
            openPrice: 63_500, closePrice: nil, timestamp: windowEnd, completed: false
        )
        let streamer = FakeCryptoSpotPriceStreaming(points: [
            CryptoSpotPricePoint(date: lastStart.addingTimeInterval(30), price: 70_000)
        ])

        let vm = makeVM(
            repository: repository, windowEnd: windowEnd,
            spotRepository: spotRepository, spotStreamer: streamer
        )
        vm.start()
        for _ in 0..<200 { await Task.yield() }
        vm.stop()

        XCTAssertNotNil(vm.candleDomain)
        XCTAssertTrue(vm.candleDomain!.contains(70_000), "a breakout price must stay on-screen")
    }

    /// The price-to-beat line must never sit off-screen, so the window's dollar open is
    /// folded into the band even when it lies outside the candles' own extremes.
    @MainActor
    func test_candleDomainAlwaysContainsThePriceToBeat() async {
        let windowEnd = Date(timeIntervalSince1970: 999_900)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        spotRepository.candlePages = [
            spreadCandlePage(endingAt: lastStart, count: 5, low: 63_000, high: 64_000)
        ]
        // Well below every candle the chart has loaded.
        spotRepository.window = CryptoPriceWindow(
            openPrice: 61_000, closePrice: nil, timestamp: windowEnd, completed: false
        )

        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spotRepository)
        vm.start()
        for _ in 0..<200 { await Task.yield() }
        vm.stop()

        XCTAssertNotNil(vm.candleDomain)
        XCTAssertTrue(vm.candleDomain!.contains(61_000), "the price-to-beat line must stay on-screen")
        XCTAssertTrue(vm.candleDomain!.contains(64_000))
    }

    /// Regression test for dynamic value range scaling: when older historical candles have
    /// a large price swing (e.g. 50,000 to 70,000) hours ago, the dynamic candle domain
    /// must scale to the recent visible window (e.g. 63,800 to 63,900) rather than the whole
    /// archive. This keeps the Y-range compact so visible candles are rendered with prominent height.
    @MainActor
    func test_candleDomain_usesRecentVisibleCandles_notEntireMultiHourArchive() async {
        let windowEnd = Date(timeIntervalSince1970: 1_000_000)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]

        let spotRepository = FakeCryptoSpotPriceRepository()
        let lastStart = Date(timeIntervalSince1970: 999_600)
        // 50 candles: the oldest 26 have extreme low/high (50,000 to 70,000), while the recent
        // 24 candles are tightly bounded around 63,800...63,900.
        var allCandles: [Candle] = []
        for i in (0..<50).reversed() {
            let start = lastStart.addingTimeInterval(-300 * Double(i))
            let isOld = i >= BTCLiveViewModel.visibleCandleCount
            let low: Decimal = isOld ? 50_000 : 63_800
            let high: Decimal = isOld ? 70_000 : 63_900
            allCandles.append(Candle(open: low, high: high, low: low, close: high, start: start))
        }
        spotRepository.candlePages = [allCandles]
        spotRepository.window = CryptoPriceWindow(
            openPrice: 63_850, closePrice: nil, timestamp: windowEnd, completed: false
        )

        let vm = makeVM(repository: repository, windowEnd: windowEnd, spotRepository: spotRepository)
        vm.start()
        for _ in 0..<200 { await Task.yield() }
        vm.stop()

        guard let domain = vm.candleDomain else {
            XCTFail("candleDomain should be populated")
            return
        }
        // Domain span should be compact (around recent ~100-200 span) and NOT 20,000+
        let span = domain.upperBound - domain.lowerBound
        XCTAssertLessThan(span, 1_000, "domain span should be sized to recent candles, not historical 20,000 range")
        XCTAssertTrue(domain.contains(63_800))
        XCTAssertTrue(domain.contains(63_900))
    }

    /// `@Observable` republishes on every setter call, so an unguarded countdown write
    /// invalidated the whole screen — candle chart included — once a second even when the
    /// value was identical. Only a genuine second change may notify.
    @MainActor
    func test_countdownDoesNotRepublishAnUnchangedSecond() async {
        let windowEnd = Date(timeIntervalSince1970: 1_000_000)
        let repository = FakeOrderbookRepository()
        repository.points = [PriceHistoryPoint(date: windowEnd.addingTimeInterval(-60), price: 0.5)]
        repository.serverNow = windowEnd.addingTimeInterval(-120)

        let vm = makeVM(repository: repository, windowEnd: windowEnd)
        vm.start()
        for _ in 0..<50 { await Task.yield() }
        vm.stop()

        var notified = false
        withObservationTracking {
            _ = vm.countdown
            _ = vm.remainingSeconds
        } onChange: {
            notified = true
        }
        // The monotonic clock has barely advanced, so both values are unchanged.
        vm.refreshCountdown()

        XCTAssertFalse(notified, "an unchanged countdown must not invalidate observers")
    }

    @MainActor
    func test_resumeKeepsCountdownRunningWhenClockRefreshFails() async throws {
        let repository = FakeOrderbookRepository()
        let now = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = now
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120))
        defer { vm.stop() }

        vm.start()
        await waitUntil { vm.isClockSynchronized }
        vm.stop()
        let stoppedTime = try XCTUnwrap(vm.estimatedServerTime)
        repository.timeError = URLError(.notConnectedToInternet)
        try await Task.sleep(for: .milliseconds(20))

        vm.start()
        let resumedTime = try XCTUnwrap(vm.estimatedServerTime)
        XCTAssertGreaterThan(resumedTime, stoppedTime, "Resume must refresh from the existing anchor immediately")
        let resumedCountdown = vm.remainingSeconds
        await waitUntil { vm.clockFailure != nil }
        await waitUntil {
            (vm.estimatedServerTime?.timeIntervalSince(resumedTime) ?? 0) >= 0.5
        }
        XCTAssertLessThan(vm.remainingSeconds, resumedCountdown, "The ticker must continue after recalibration fails")
        XCTAssertFalse(vm.isStopped)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock().now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock().now < deadline { await Task.yield() }
        XCTAssertTrue(condition())
    }

    @MainActor
    func test_historyFailureDoesNotStopServerClockOrOpeningPrice() async {
        let repository = FakeOrderbookRepository()
        let now = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = now
        repository.historyError = URLError(.notConnectedToInternet)
        let spot = FakeCryptoSpotPriceRepository()
        spot.window = .init(openPrice: 100, closePrice: nil, timestamp: now, completed: false)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120), spotRepository: spot)
        defer { vm.stop() }
        await vm.retry()
        XCTAssertTrue(vm.isClockSynchronized)
        XCTAssertNotEqual(vm.countdown, "--:--")
        XCTAssertEqual(vm.priceToBeat, 100)
        guard case .failed = vm.state else { return XCTFail("History failure should remain scoped to the probability chart") }
    }

    @MainActor
    func test_lastTickCannotAnnounceWinnerWhenTheRoundIsClosed() async {
        let repository = FakeOrderbookRepository()
        let end = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = end.addingTimeInterval(1)
        let spot = FakeCryptoSpotPriceRepository()
        spot.points = [.init(date: end.addingTimeInterval(-1), price: 200)]
        spot.window = .init(openPrice: 100, closePrice: 90, timestamp: end, completed: true)
        let vm = makeVM(repository: repository, windowEnd: end, spotRepository: spot)
        defer { vm.stop() }
        vm.start(); await vm.retry()
        XCTAssertTrue(vm.hasWindowClosed)
        XCTAssertFalse(vm.hasSettled)
        XCTAssertEqual(vm.settlement, .undetermined)
        XCTAssertEqual(vm.currentPrice, 90)
        XCTAssertFalse(vm.canTrade)
        XCTAssertEqual(vm.displayedSpotPoints.last?.date, end)
        XCTAssertEqual(vm.displayedSpotPoints.last?.price, 90)
    }

    @MainActor
    func test_confirmedMarketResultIsIndependentOfTheLastPriceTick() async {
        let repository = FakeOrderbookRepository()
        let end = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = end.addingTimeInterval(1)
        let spot = FakeCryptoSpotPriceRepository()
        spot.window = .init(openPrice: 100, closePrice: 90, timestamp: end, completed: true)
        let vm = makeVM(repository: repository, windowEnd: end, spotRepository: spot, fetchSettlement: { .down })
        defer { vm.stop() }
        vm.start(); await vm.retry()
        await waitUntil { vm.hasSettled }
        XCTAssertEqual(vm.settlement, .down)
    }

    @MainActor
    func test_wideBookUsesLastTradeForBothButtonsAndChanceSeries() async {
        let repository = FakeOrderbookRepository()
        let now = Date()
        repository.serverNow = now
        repository.snapshotBook = .init(
            assetID: "asset-1", bids: [.init(price: 0.01, size: 10)],
            asks: [.init(price: 0.99, size: 10)], lastTradePrice: 0.27
        )
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120))
        defer { vm.stop() }
        vm.start()
        await vm.retry()
        await waitUntil { vm.upProbability != nil }
        XCTAssertEqual(vm.upProbability, Decimal(string: "0.27"))
        XCTAssertEqual(vm.downProbability, Decimal(string: "0.73"))
        XCTAssertEqual(vm.upCents, 27)
        XCTAssertEqual(vm.downCents, 73)
        guard case .loaded(let points) = vm.state else {
            return XCTFail("Chance series must receive the displayed quote")
        }
        XCTAssertEqual(points.last?.price, Decimal(string: "0.27"))
    }

    @MainActor
    func test_nearBoundaryQuotesKeepRawProbabilitiesAndRemainTradable() async {
        for quoteText in ["0.004", "0.996"] {
            let quote = Decimal(string: quoteText)!
            let repository = FakeOrderbookRepository()
            let now = Date()
            repository.serverNow = now
            repository.snapshotBook = .init(
                assetID: "asset-1", bids: [.init(price: quote, size: 10)],
                asks: [.init(price: quote, size: 10)]
            )
            let spot = FakeCryptoSpotPriceRepository()
            spot.window = .init(openPrice: 100, closePrice: nil, timestamp: now, completed: false)
            var tradedSides: [BTCLiveViewModel.BetSide] = []
            let vm = makeVM(
                repository: repository, windowEnd: now.addingTimeInterval(120), spotRepository: spot,
                onQuickBet: { side, _ in tradedSides.append(side) }
            )
            vm.start()
            await vm.retry()
            await waitUntil { vm.upProbability != nil }
            XCTAssertEqual(vm.upProbability, quote)
            XCTAssertEqual(vm.downProbability, 1 - quote)
            XCTAssertEqual(vm.upCents, quoteText == "0.004" ? 0 : 100)
            XCTAssertEqual(vm.downCents, quoteText == "0.004" ? 100 : 0)
            XCTAssertTrue(vm.canTrade(.up))
            XCTAssertTrue(vm.canTrade(.down))
            vm.trade(.up)
            vm.trade(.down)
            XCTAssertEqual(tradedSides, [.up, .down])
            vm.select(.up)
            XCTAssertEqual(vm.potentialWin(dollars: 25), PayoutCalculator.potential(
                amountUSD: 25, priceCents: quote * 100
            ).payoutUSD)
            vm.stop()
        }
    }

    @MainActor
    func test_exactBoundaryQuotesCannotOpenTradeFlow() async {
        for quote in [Decimal.zero, Decimal(1)] {
            let repository = FakeOrderbookRepository()
            let now = Date()
            repository.serverNow = now
            repository.snapshotBook = .init(
                assetID: "asset-1", bids: [.init(price: quote, size: 10)],
                asks: [.init(price: quote, size: 10)]
            )
            let spot = FakeCryptoSpotPriceRepository()
            spot.window = .init(openPrice: 100, closePrice: nil, timestamp: now, completed: false)
            var received = false
            let vm = makeVM(
                repository: repository, windowEnd: now.addingTimeInterval(120), spotRepository: spot,
                onQuickBet: { _, _ in received = true }
            )
            vm.start()
            await vm.retry()
            await waitUntil { vm.upProbability != nil }
            XCTAssertFalse(vm.canTrade(.up))
            XCTAssertFalse(vm.canTrade(.down))
            vm.trade(.up)
            vm.trade(.down)
            vm.placeBet(dollars: 25)
            XCTAssertFalse(received)
            XCTAssertNil(vm.potentialWin(dollars: 25))
            vm.stop()
        }
    }

    // MARK: - Spot stream recovery

    @MainActor
    func testFutureSpotQuoteRecoversHeaderAndChartWithoutMovingTheServerCountdown() async throws {
        let repository = FakeOrderbookRepository()
        repository.serverNow = Date(timeIntervalSince1970: 100)
        let end = Date(timeIntervalSince1970: 200)
        let earlier = CryptoSpotPricePoint(date: Date(timeIntervalSince1970: 99), price: 60_099)
        let future = CryptoSpotPricePoint(date: Date(timeIntervalSince1970: 130), price: 60_130)
        let current = CryptoSpotPricePoint(date: Date(timeIntervalSince1970: 101), price: 60_101)
        let spot = FakeCryptoSpotPriceRepository()
        spot.points = [earlier]
        let vm = makeVM(repository: repository, windowEnd: end, spotRepository: spot)
        defer { vm.stop() }

        // A subscription can deliver a quote before the authoritative clock has loaded.
        vm.applySpotSnapshot(.init(points: [earlier, future], latest: future))
        XCTAssertEqual(vm.spotQuote, future)
        XCTAssertEqual(vm.displayedSpotPoints.last, future)
        await vm.retry()
        let initialClock = try XCTUnwrap(vm.estimatedServerTime)
        XCTAssertGreaterThanOrEqual(initialClock.timeIntervalSince1970, 100)
        XCTAssertLessThan(initialClock.timeIntervalSince1970, 101)
        XCTAssertEqual(vm.currentPrice, earlier.price)
        XCTAssertEqual(vm.spotQuote, earlier)
        XCTAssertEqual(vm.displayedSpotPoints, [earlier])
        let initialCountdown = vm.remainingSeconds

        vm.applySpotSnapshot(.init(points: [earlier, future], latest: future))
        XCTAssertEqual(vm.currentPrice, earlier.price)
        XCTAssertEqual(vm.spotQuote, earlier)
        XCTAssertEqual(vm.displayedSpotPoints, [earlier])
        XCTAssertEqual(vm.estimatedServerTime, initialClock)
        XCTAssertEqual(vm.remainingSeconds, initialCountdown)
        XCTAssertEqual(vm.remainingSeconds, 100)

        await waitUntil { (vm.estimatedServerTime?.timeIntervalSince1970 ?? 0) >= 101 }
        let advancedClock = try XCTUnwrap(vm.estimatedServerTime)
        XCTAssertLessThan(advancedClock.timeIntervalSince1970, 102)
        vm.applySpotSnapshot(.init(points: [earlier, future, current], latest: future))

        XCTAssertEqual(vm.currentPrice, current.price)
        XCTAssertEqual(vm.spotQuote, current)
        XCTAssertEqual(vm.displayedSpotPoints, [earlier, current])
        XCTAssertEqual(vm.estimatedServerTime, advancedClock)
        XCTAssertEqual(vm.remainingSeconds, 99)
        XCTAssertFalse(vm.hasWindowClosed)
        XCTAssertFalse(vm.hasReportedCountdownEnd)
    }

    @MainActor
    func testSlowSpotSubscriptionSurvivesUntilFirstLivePriceAndStopsWithPage() async throws {
        let now = Date()
        let repository = FakeOrderbookRepository()
        repository.serverNow = now
        repository.snapshotBook = .init(
            assetID: "asset-1", bids: [.init(price: 0.49, size: 10)],
            asks: [.init(price: 0.51, size: 10)]
        )
        let spot = FakeCryptoSpotPriceRepository()
        let seed = CryptoSpotPricePoint(date: now.addingTimeInterval(-30), price: 60_100)
        let latest = CryptoSpotPricePoint(date: now.addingTimeInterval(20), price: 60_101)
        spot.points = [seed]
        let stream = DelayedSpotStream(point: latest, delay: .seconds(20))
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120),
                        spotRepository: spot, spotStreamer: stream)
        defer { vm.stop() }

        vm.start()
        await waitUntil { stream.subscriptionCount == 1 && vm.currentPrice == seed.price && vm.upProbability != nil }
        // Exercise the running lifecycle beyond the old 15-second replacement deadline.
        // Every replacement subscription would have to wait its own full 20 seconds.
        try await Task.sleep(for: .seconds(21))
        await waitUntil { vm.currentPrice == latest.price }

        XCTAssertEqual(stream.subscriptionCount, 1, "A pending connection must be allowed to deliver its first live price")
        XCTAssertEqual(stream.terminationCount, 0)
        XCTAssertEqual(vm.spotQuote, latest)
        XCTAssertTrue(vm.displayedSpotPoints.contains(seed))
        XCTAssertTrue(vm.displayedSpotPoints.contains(latest))
        XCTAssertNotNil(vm.upProbability)

        vm.stop()
        await waitUntil { stream.terminationCount == 1 }
        XCTAssertEqual(stream.subscriptionCount, 1)
    }

    @MainActor
    func testPendingFiveMinuteMarketShowsChangingCurrentPriceAlongsideItsProbability() async {
        let now = Date()
        let repository = FakeOrderbookRepository()
        repository.serverNow = now
        repository.snapshotBook = .init(
            assetID: "asset-1", bids: [.init(price: 0.49, size: 10)],
            asks: [.init(price: 0.51, size: 10)]
        )
        let first = CryptoSpotPricePoint(date: now.addingTimeInterval(-1), price: 60_100)
        let latest = CryptoSpotPricePoint(date: now, price: 60_101)
        let stream = FakeCryptoSpotPriceStreaming(points: [first, latest])
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(600), spotStreamer: stream)
        defer { vm.stop() }
        vm.start()
        await waitUntil { vm.currentPrice == latest.price && vm.upProbability != nil && vm.isClockSynchronized }
        XCTAssertTrue(vm.isPending)
        XCTAssertEqual(vm.currentPrice, latest.price)
        XCTAssertEqual(vm.spotQuote, latest)
        XCTAssertTrue(vm.displayedSpotPoints.isEmpty)
        XCTAssertNotNil(vm.upProbability)
        XCTAssertFalse(vm.isSpotPriceStale)
        XCTAssertFalse(vm.canTrade)
    }

    @MainActor
    func testStaleQuoteOffersRetryUntilAFreshSourceTimestampArrives() async {
        let now = Date()
        let repository = FakeOrderbookRepository()
        repository.serverNow = now
        let initial = CryptoSpotPricePoint(date: now.addingTimeInterval(-30), price: 60_100)
        let latest = CryptoSpotPricePoint(date: now, price: 60_101)
        let stream = RestartingSpotStream(initial: initial, latest: latest)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120), spotStreamer: stream)
        defer { vm.stop() }
        vm.start()
        await waitUntil { vm.currentPrice == initial.price && vm.isClockSynchronized }
        XCTAssertTrue(vm.needsSpotPriceRetry)
        XCTAssertEqual(vm.spotQuote?.date, initial.date)
        await vm.retry()
        await waitUntil { vm.currentPrice == latest.price }
        XCTAssertFalse(vm.needsSpotPriceRetry)
        XCTAssertEqual(vm.spotQuote?.date, latest.date)
    }

    @MainActor
    func testSpotStreamRestartsAfterItEndsWithoutDiscardingTheSeed() async {
        let now = Date()
        let repository = FakeOrderbookRepository()
        repository.serverNow = now
        let spot = FakeCryptoSpotPriceRepository()
        let open = CryptoSpotPricePoint(date: now.addingTimeInterval(-50), price: 60_000)
        let initial = CryptoSpotPricePoint(date: now, price: 60_100)
        let latest = CryptoSpotPricePoint(date: now.addingTimeInterval(1), price: 60_101)
        spot.points = [open]
        let stream = RestartingSpotStream(initial: initial, latest: latest, finishesFirst: true)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120),
                        spotRepository: spot, spotStreamer: stream)
        defer { vm.stop() }
        vm.start()
        await waitUntil { vm.currentPrice == latest.price && vm.displayedSpotPoints.contains(open) }
        XCTAssertTrue(vm.displayedSpotPoints.contains(open))
        XCTAssertTrue(vm.displayedSpotPoints.contains(initial))
        XCTAssertEqual(stream.subscriptionCount, 2)
    }

    @MainActor
    func testStoppedSpotPageResumesWithOneNewSubscription() async {
        let now = Date()
        let repository = FakeOrderbookRepository()
        repository.serverNow = now
        let initial = CryptoSpotPricePoint(date: now.addingTimeInterval(-1), price: 60_100)
        let latest = CryptoSpotPricePoint(date: now, price: 60_101)
        let stream = RestartingSpotStream(initial: initial, latest: latest)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120), spotStreamer: stream)
        defer { vm.stop() }
        vm.start()
        await waitUntil { vm.currentPrice == initial.price }
        vm.stop()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(stream.subscriptionCount, 1)
        XCTAssertEqual(vm.currentPrice, initial.price)

        vm.start()
        await waitUntil { vm.currentPrice == latest.price }
        XCTAssertEqual(stream.subscriptionCount, 2)
        XCTAssertTrue(vm.displayedSpotPoints.contains(initial))
    }

    @MainActor
    func testImmediateStopAndRestartOpensOnlyTheCurrentSpotSubscription() async {
        let now = Date()
        let repository = FakeOrderbookRepository()
        repository.serverNow = now
        let initial = CryptoSpotPricePoint(date: now, price: 60_100)
        let latest = CryptoSpotPricePoint(date: now.addingTimeInterval(1), price: 60_101)
        let stream = RestartingSpotStream(initial: initial, latest: latest)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120), spotStreamer: stream)
        defer { vm.stop() }

        vm.start()
        vm.stop()
        vm.start()
        await waitUntil { stream.subscriptionCount == 1 && vm.currentPrice == initial.price }
        for _ in 0..<20 { await Task.yield() }

        XCTAssertEqual(stream.subscriptionCount, 1)
        XCTAssertEqual(vm.currentPrice, initial.price)
        XCTAssertFalse(vm.isStopped)
    }

    @MainActor
    func testRetryReopensSpotStreamAndPreservesHistoryWhileNewTickArrives() async {
        let now = Date()
        let repository = FakeOrderbookRepository()
        repository.serverNow = now
        let spot = FakeCryptoSpotPriceRepository()
        let open = CryptoSpotPricePoint(date: now.addingTimeInterval(-50), price: 60_000)
        let initial = CryptoSpotPricePoint(date: now.addingTimeInterval(-1), price: 60_100)
        let latest = CryptoSpotPricePoint(date: now, price: 60_101)
        spot.points = [open]
        let stream = RestartingSpotStream(initial: initial, latest: latest)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120),
                        spotRepository: spot, spotStreamer: stream)
        defer { vm.stop() }
        vm.start()
        await waitUntil { vm.currentPrice == initial.price }
        XCTAssertEqual(vm.currentPrice, initial.price)
        await vm.retry()
        await waitUntil { vm.currentPrice == latest.price }
        XCTAssertEqual(vm.currentPrice, latest.price)
        XCTAssertTrue(vm.displayedSpotPoints.contains(open))
        XCTAssertTrue(vm.displayedSpotPoints.contains(initial))
        XCTAssertGreaterThanOrEqual(stream.subscriptionCount, 2)
    }

    @MainActor
    func testCountdownEndStopsTimerAndReportsOnceBeforeReentrantCallback() async {
        let repository = FakeOrderbookRepository()
        let end = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = end.addingTimeInterval(-120)
        let vm = makeVM(repository: repository, windowEnd: end)
        defer { vm.stop() }
        await vm.retry()
        XCTAssertTrue(vm.isCountdownTimerRunning)
        XCTAssertTrue(vm.showsCountdownRing)
        var reports = 0
        vm.onCountdownEnded = { [weak vm] in
            reports += 1
            XCTAssertEqual(vm?.hasReportedCountdownEnd, true)
            XCTAssertEqual(vm?.isCountdownTimerRunning, false)
            XCTAssertEqual(vm?.showsCountdownRing, false)
            XCTAssertEqual(vm?.countdownPillText, "Ended")
            vm?.refreshCountdown()
        }
        repository.serverNow = end.addingTimeInterval(1)
        await vm.retry()
        vm.refreshCountdown()
        XCTAssertEqual(reports, 1)
        XCTAssertFalse(vm.isCountdownTimerRunning)
        XCTAssertNil(vm.countdownPhase)
        repository.serverNow = end.addingTimeInterval(-120)
        await vm.retry()
        XCTAssertEqual(reports, 1)
        XCTAssertTrue(vm.hasWindowClosed)
        XCTAssertEqual(vm.countdownPillText, "Ended")
        XCTAssertFalse(vm.isCountdownTimerRunning)
    }

    @MainActor
    func testCountdownEndCallbackStopsStartupBeforeAnyLiveTasksLaunch() async throws {
        let repository = FakeOrderbookRepository()
        let end = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = end.addingTimeInterval(1)
        let spot = FakeCryptoSpotPriceRepository()
        spot.points = [.init(date: end.addingTimeInterval(-1), price: 60_100)]
        let vm = makeVM(repository: repository, windowEnd: end, spotRepository: spot)
        defer { vm.stop() }
        try await vm.prepareForPresentation()
        let preparedRequests = spot.requestedSymbols.count
        vm.onCountdownEnded = { [weak vm] in vm?.stop() }

        vm.start()
        for _ in 0..<100 { await Task.yield() }

        XCTAssertTrue(vm.isStopped)
        XCTAssertFalse(vm.isCountdownTimerRunning)
        XCTAssertEqual(repository.bookRequestCount, 0)
        XCTAssertEqual(repository.tradeRequestCount, 0)
        XCTAssertEqual(spot.requestedSymbols.count, preparedRequests)
    }

    @MainActor
    func testCountdownEndCallbackRestartLaunchesOnlyOneSetOfLiveTasks() async throws {
        let repository = FakeOrderbookRepository()
        let end = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = end.addingTimeInterval(1)
        let spot = FakeCryptoSpotPriceRepository()
        spot.points = [.init(date: end.addingTimeInterval(-1), price: 60_100)]
        let vm = makeVM(repository: repository, windowEnd: end, spotRepository: spot)
        defer { vm.stop() }
        try await vm.prepareForPresentation()
        var reports = 0
        vm.onCountdownEnded = { [weak vm] in
            reports += 1
            vm?.stop()
            vm?.start()
        }

        vm.start()
        await waitUntil { repository.bookRequestCount > 0 }
        for _ in 0..<100 { await Task.yield() }

        XCTAssertFalse(vm.isStopped)
        XCTAssertFalse(vm.isCountdownTimerRunning)
        XCTAssertEqual(reports, 1)
        XCTAssertEqual(repository.bookRequestCount, 1)
        XCTAssertEqual(repository.tradeRequestCount, 0)
    }

    @MainActor
    func testOpenRoundPollsOnceForBothOutcomeTokensWithLargerSnapshot() async {
        let repository = FakeOrderbookRepository()
        let now = Date()
        repository.serverNow = now
        let end = now.addingTimeInterval(60)
        repository.tradeFixtures = [
            RecentTrade(id: "up", side: .buy, price: 0.5, size: 20, outcome: "Up", timestamp: now, assetID: "asset-1"),
            RecentTrade(id: "down", side: .buy, price: 0.5, size: 20, outcome: "Down", timestamp: now, assetID: "asset-2"),
            RecentTrade(id: "unrelated", side: .buy, price: 0.5, size: 20, outcome: "Other", timestamp: now, assetID: "other"),
            RecentTrade(id: "unscoped", side: .buy, price: 0.5, size: 20, outcome: "Unknown", timestamp: now)
        ]
        let vm = makeVM(repository: repository, windowEnd: end, tradeAssetIDs: ["asset-2", "asset-1"],
                        conditionID: "condition-1")
        defer { vm.stop() }
        vm.start()
        vm.start()
        await waitUntil { !vm.recentTrades.isEmpty }

        XCTAssertEqual(vm.tradeAssetIDs, ["asset-1", "asset-2"])
        XCTAssertEqual(vm.recentTrades.map(\.id), ["up", "down"])
        XCTAssertEqual(repository.tradeRequestScopes.count, 1)
        XCTAssertEqual(repository.tradeRequestScopes.first?.0, ["condition-1"])
        XCTAssertEqual(repository.tradeRequestScopes.first?.1, ["asset-1", "asset-2"])
        XCTAssertEqual(repository.tradeRequestScopes.first?.2, 50)
    }

    @MainActor
    func testLegacyRoundWithoutConditionUsesScopedEventSnapshotAndFiltersOutcomeTokens() async {
        let repository = FakeOrderbookRepository()
        let now = Date()
        repository.serverNow = now
        repository.tradeFixtures = [
            RecentTrade(id: "up", side: .buy, price: 0.5, size: 20, outcome: "Up", timestamp: now, assetID: "asset-1"),
            RecentTrade(id: "down", side: .sell, price: 0.5, size: 20, outcome: "Down", timestamp: now, assetID: "asset-2"),
            RecentTrade(id: "unrelated", side: .buy, price: 0.5, size: 20, outcome: "Other", timestamp: now, assetID: "other"),
            RecentTrade(id: "unscoped", side: .buy, price: 0.5, size: 20, outcome: "Unknown", timestamp: now)
        ]
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(60),
                        tradeAssetIDs: ["asset-2"], eventID: "legacy-event")
        defer { vm.stop() }

        vm.start()
        vm.start()
        await waitUntil { !vm.recentTrades.isEmpty }

        XCTAssertNil(vm.conditionID)
        XCTAssertEqual(vm.recentTrades.map(\.id), ["up", "down"])
        XCTAssertEqual(repository.tradeRequestScopes.count, 1)
        XCTAssertEqual(repository.tradeRequestScopes.first?.0, ["legacy-event"])
        XCTAssertNil(repository.tradeRequestScopes.first?.1)
        XCTAssertEqual(repository.tradeRequestScopes.first?.2, 50)
    }

    @MainActor
    func testLegacyRoundWithoutConditionOrEventDoesNotRequestRecentTrades() async {
        let repository = FakeOrderbookRepository()
        let now = Date()
        repository.serverNow = now
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(60), eventID: "  ")
        defer { vm.stop() }

        vm.start()
        await waitUntil { repository.bookRequestCount > 0 }

        XCTAssertNil(vm.conditionID)
        XCTAssertEqual(repository.tradeRequestCount, 0)
    }

    @MainActor
    func testPreparationSeedsChartWithoutStartingCountdownOrReportingEnd() async throws {
        let repository = FakeOrderbookRepository()
        let end = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = end.addingTimeInterval(1)
        repository.points = [.init(date: end.addingTimeInterval(-1), price: 0.5)]
        let spot = FakeCryptoSpotPriceRepository()
        spot.points = [.init(date: end.addingTimeInterval(-2), price: 60_123)]
        let vm = makeVM(repository: repository, windowEnd: end, spotRepository: spot)
        defer { vm.stop() }
        var reports = 0
        vm.onCountdownEnded = { reports += 1 }
        try await vm.prepareForPresentation()
        XCTAssertEqual(vm.displayedSpotPoints, spot.points)
        XCTAssertTrue(vm.isClockSynchronized)
        XCTAssertFalse(vm.isCountdownTimerRunning)
        XCTAssertFalse(vm.hasReportedCountdownEnd)
        XCTAssertEqual(reports, 0)
        XCTAssertTrue(vm.matches(.init(assetID: "asset-1", eventID: "event-1", windowEnd: end,
                                       title: "Round", iconURL: nil, symbol: "BTC")))
        XCTAssertFalse(vm.matches(.init(assetID: "asset-2", eventID: "event-2", windowEnd: end,
                                        title: "Round", iconURL: nil, symbol: "BTC")))
        vm.start()
        XCTAssertEqual(reports, 1)
        XCTAssertFalse(vm.isCountdownTimerRunning)
    }

    @MainActor
    func testCancelledPreparationCannotRestartTimerWhenHistoryArrivesLate() async {
        let repository = FakeOrderbookRepository()
        let end = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = end.addingTimeInterval(-120)
        let gate = Gate()
        repository.historyGate = gate
        let vm = makeVM(repository: repository, windowEnd: end)
        let preparation = Task { try await vm.prepareForPresentation() }
        await waitUntil { vm.isClockSynchronized }
        preparation.cancel()
        vm.stop()
        await gate.release()
        do {
            try await preparation.value
            XCTFail("A cancelled candidate must not become a prepared destination")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(vm.isStopped)
        XCTAssertFalse(vm.isCountdownTimerRunning)
        XCTAssertFalse(vm.hasReportedCountdownEnd)
    }

    @MainActor
    func testStoppingClearsInspectionWithoutChangingLivePrice() async {
        let repository = FakeOrderbookRepository()
        let now = Date(timeIntervalSince1970: 2_000_000)
        repository.serverNow = now
        let spot = FakeCryptoSpotPriceRepository()
        spot.points = [.init(date: now, price: 60_100)]
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120), spotRepository: spot)
        do { try await vm.prepareForPresentation() } catch { return XCTFail("Preparation failed") }
        vm.inspectedSpotPrice = 59_000
        XCTAssertEqual(vm.currentPrice, 60_100)
        vm.stop()
        XCTAssertNil(vm.inspectedSpotPrice)
        XCTAssertEqual(vm.currentPrice, 60_100)
    }

    // MARK: - Quick bet

    /// Up is the side the screen opens on, matching web — the amount tiles below always
    /// quote *some* side, so there is no unselected state.
    @MainActor
    func test_selectedSide_defaultsToUp() {
        let vm = makeVM(repository: FakeOrderbookRepository(), windowEnd: Date())
        XCTAssertEqual(vm.selectedSide, .up)
    }

    @MainActor
    func test_select_switchesTheSideTheAmountTilesQuote() {
        let vm = makeVM(repository: FakeOrderbookRepository(), windowEnd: Date())
        vm.select(.down)
        XCTAssertEqual(vm.selectedSide, .down)
    }

    /// The amount tile is what places the bet now, so it must carry both the selected side
    /// and the tapped amount out to the host's trade sheet.
    @MainActor
    func test_placeBet_forwardsSelectedSideAndAmount() async {
        var received: (side: BTCLiveViewModel.BetSide, dollars: Int)?
        let repository = FakeOrderbookRepository()
        let now = Date()
        repository.serverNow = now
        repository.snapshotBook = .init(assetID: "asset-1", bids: [.init(price: 0.49, size: 10)], asks: [.init(price: 0.51, size: 10)])
        let spot = FakeCryptoSpotPriceRepository()
        spot.window = .init(openPrice: 100, closePrice: nil, timestamp: now, completed: false)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120), spotRepository: spot,
                        onQuickBet: { side, dollars in received = (side, dollars) })
        defer { vm.stop() }
        vm.start(); await vm.retry(); await waitUntil { vm.selectedCents != nil }
        vm.select(.down); vm.placeBet(dollars: 25)
        XCTAssertEqual(received?.side, .down)
        XCTAssertEqual(received?.dollars, 25)
    }

    /// Before a book arrives there is no price to win against, so the tile shows the stake
    /// alone rather than a made-up payout.
    @MainActor
    func test_potentialWin_withoutABook_isNil() {
        let vm = makeVM(repository: FakeOrderbookRepository(), windowEnd: Date())
        XCTAssertNil(vm.potentialWin(dollars: 25))
    }

    /// Tapping Trade Up or Trade Down selects that side and invokes the quick-bet / trade callback.
    @MainActor
    func test_trade_selectsSideAndInvokesQuickBet() async {
        var received: (side: BTCLiveViewModel.BetSide, dollars: Int)?
        let repository = FakeOrderbookRepository()
        let now = Date()
        repository.serverNow = now
        repository.snapshotBook = .init(assetID: "asset-1", bids: [.init(price: 0.49, size: 10)], asks: [.init(price: 0.51, size: 10)])
        let spot = FakeCryptoSpotPriceRepository()
        spot.window = .init(openPrice: 100, closePrice: nil, timestamp: now, completed: false)
        let vm = makeVM(repository: repository, windowEnd: now.addingTimeInterval(120), spotRepository: spot,
                        onQuickBet: { side, dollars in received = (side, dollars) })
        defer { vm.stop() }
        vm.start(); await vm.retry(); await waitUntil { vm.selectedCents != nil }
        vm.trade(.down)
        XCTAssertEqual(vm.selectedSide, .down)
        XCTAssertEqual(received?.side, .down)
        XCTAssertEqual(received?.dollars, 0)
        vm.trade(.up, dollars: 50)
        XCTAssertEqual(vm.selectedSide, .up)
        XCTAssertEqual(received?.side, .up)
        XCTAssertEqual(received?.dollars, 50)
    }

    @MainActor
    func test_tradeBeforeClockAndPricesAreReadyDoesNotOpenTheFlow() {
        var received = false
        let vm = makeVM(repository: FakeOrderbookRepository(), windowEnd: Date().addingTimeInterval(120),
                        onQuickBet: { _, _ in received = true })
        vm.trade(.up); vm.placeBet(dollars: 25)
        XCTAssertFalse(received)
    }

}

private final class RestartingSpotStream: CryptoSpotPriceStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let initial: CryptoSpotPricePoint
    let latest: CryptoSpotPricePoint
    let finishesFirst: Bool

    init(initial: CryptoSpotPricePoint, latest: CryptoSpotPricePoint, finishesFirst: Bool = false) {
        self.initial = initial
        self.latest = latest
        self.finishesFirst = finishesFirst
    }
    var subscriptionCount: Int { lock.withLock { count } }

    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        let attempt = lock.withLock { count += 1; return count }
        return AsyncStream { continuation in
            continuation.yield(attempt == 1 ? initial : latest)
            if attempt == 1 && finishesFirst { continuation.finish() }
        }
    }
}

private final class DelayedSpotStream: CryptoSpotPriceStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var subscriptions = 0
    private var terminations = 0
    private let point: CryptoSpotPricePoint
    private let delay: Duration

    init(point: CryptoSpotPricePoint, delay: Duration) {
        self.point = point
        self.delay = delay
    }

    var subscriptionCount: Int { lock.withLock { subscriptions } }
    var terminationCount: Int { lock.withLock { terminations } }

    func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        lock.withLock { subscriptions += 1 }
        return AsyncStream { continuation in
            let task = Task { [point, delay] in
                do { try await Task.sleep(for: delay) } catch { return }
                guard !Task.isCancelled else { return }
                continuation.yield(point)
            }
            continuation.onTermination = { [self] _ in
                task.cancel()
                lock.withLock { terminations += 1 }
            }
        }
    }
}
