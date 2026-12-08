import Foundation
import SharedDomain
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(os)
import os
#endif
import OrderbookDomain

/// Public live crypto spot-price observer used now that legacy RTDS (`wss://ws-live-data.polymarket.com`)
/// has retired its unauthenticated price topics in favor of auth-gated PolyBolt.
///
/// Strategy per market oracle:
/// - **Chainlink TWAP (`BTC`, `ETH`, `SOL`, `XRP`)**: streams 1-second USD TWAP buckets from
///   `unified-api.polymarket.us` (zero CDN lag, continuous from `eventStart`), falling back to
///   public exchange WebSockets + rolling TWAP on any error.
/// - **Binance-resolved markets**: streams directly from `wss://data-stream.binance.vision`
///   (`<symbol>usdt@miniTicker`) merged with Polymarket REST history.
/// - **Other USD spot / TWAP markets (`DOGE`, `BNB`, `ZEC`, `HYPE`, or non-TWAP Chainlink)**:
///   streams live USD ticks from Coinbase Exchange (`wss://ws-feed.exchange.coinbase.com`),
///   falling back to Binance public market-data WebSocket (`data-stream.binance.vision`).
public struct PublicCryptoSpotPriceObserver: CryptoSpotPriceObserving {
    private static let polymarketUSSymbols: Set<String> = ["BTC", "ETH", "SOL", "XRP"]
    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 6
        return URLSession(configuration: config)
    }()

    private let repository: CryptoSpotPriceRepository
    private let twapLookbackSeconds: Int?
    private let usesBinance: Bool
    private let fallbackObserver: ObserveCryptoSpotPriceUseCase

    public init(
        repository: CryptoSpotPriceRepository,
        twapLookbackSeconds: Int? = nil,
        usesBinance: Bool = false
    ) {
        self.repository = repository
        self.twapLookbackSeconds = twapLookbackSeconds
        self.usesBinance = usesBinance
        let liveStream = PublicCryptoPriceStream(
            twapLookbackSeconds: twapLookbackSeconds,
            usesBinance: usesBinance
        )
        self.fallbackObserver = ObserveCryptoSpotPriceUseCase(
            repository: repository,
            stream: liveStream
        )
    }

    public func snapshots(symbol: String, eventStart: Date, eventEnd: Date) -> AsyncStream<CryptoSpotPriceSnapshot> {
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let twap = twapLookbackSeconds
        let binanceOnly = usesBinance
        let repo = repository
        let fallback = fallbackObserver

        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                defer { continuation.finish() }
                if !binanceOnly, twap != nil, Self.polymarketUSSymbols.contains(upper) {
                    let succeeded = await Self.followPolymarketUS(
                        symbol: upper,
                        eventStart: eventStart,
                        eventEnd: eventEnd,
                        into: continuation
                    )
                    guard !Task.isCancelled, !succeeded else { return }
                }

                // Seed the current interval at 1-second resolution so Live (~30s rolling)
                // and Window views render immediately on entry rather than starting empty.
                let seed = await Self.fetchExchange1sSeedWithTail(
                    symbol: upper,
                    eventStart: eventStart,
                    eventEnd: eventEnd,
                    twapLookbackSeconds: binanceOnly ? nil : twap,
                    usesBinance: binanceOnly
                )
                guard !Task.isCancelled else { return }

                var mergedByDate: [Date: CryptoSpotPricePoint] = [:]
                var latest: CryptoSpotPricePoint?
                for point in seed.points where point.price > 0 && point.date <= eventEnd {
                    if latest.map({ point.date >= $0.date }) ?? true { latest = point }
                    if point.date >= eventStart { mergedByDate[point.date] = point }
                }
                if !mergedByDate.isEmpty || latest != nil {
                    let initial = Array(mergedByDate.values.sorted { $0.date < $1.date }.suffix(5000))
                    continuation.yield(CryptoSpotPriceSnapshot(points: initial, latest: latest))
                }

                let seedEarliest = mergedByDate.keys.min()
                let seedLatest = mergedByDate.keys.max()

                let seededFallback: ObserveCryptoSpotPriceUseCase
                if !seed.rawTail.isEmpty, !binanceOnly, twap != nil {
                    let warmStream = PublicCryptoPriceStream(
                        twapLookbackSeconds: twap,
                        usesBinance: binanceOnly,
                        initialRawPoints: seed.rawTail
                    )
                    seededFallback = ObserveCryptoSpotPriceUseCase(
                        repository: repo,
                        stream: warmStream
                    )
                } else {
                    seededFallback = fallback
                }

                for await snapshot in seededFallback.snapshots(symbol: upper, eventStart: eventStart, eventEnd: eventEnd) {
                    guard !Task.isCancelled else { return }
                    if mergedByDate.isEmpty {
                        continuation.yield(snapshot)
                        continue
                    }
                    // Keep the continuous 1s seed for [seedEarliest...seedLatest] to avoid
                    // interleaving cached REST points, and append newer live ticks cleanly.
                    var changed = false
                    for point in snapshot.points where point.price > 0 && point.date >= eventStart && point.date <= eventEnd {
                        let outsideSeedRange = seedEarliest.map({ point.date < $0 }) == true
                            || seedLatest.map({ point.date > $0 }) == true
                        if outsideSeedRange || mergedByDate[point.date] == nil {
                            if mergedByDate[point.date] != point {
                                mergedByDate[point.date] = point
                                changed = true
                            }
                        }
                    }
                    if let incomingLatest = snapshot.latest,
                       latest.map({ incomingLatest.date >= $0.date }) ?? true {
                        if latest != incomingLatest {
                            latest = incomingLatest
                            changed = true
                        }
                    }
                    if changed {
                        let sorted = Array(mergedByDate.values.sorted { $0.date < $1.date }.suffix(5000))
                        continuation.yield(CryptoSpotPriceSnapshot(points: sorted, latest: latest))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    struct SeedResult {
        let points: [CryptoSpotPricePoint]
        let rawTail: [CryptoSpotPricePoint]
    }

    static func fetchExchange1sSeed(
        symbol: String,
        eventStart: Date,
        eventEnd: Date,
        twapLookbackSeconds: Int?,
        usesBinance: Bool
    ) async -> [CryptoSpotPricePoint] {
        await fetchExchange1sSeedWithTail(
            symbol: symbol,
            eventStart: eventStart,
            eventEnd: eventEnd,
            twapLookbackSeconds: twapLookbackSeconds,
            usesBinance: usesBinance
        ).points
    }

    /// Fetches 1-second candles from `data-api.binance.vision` covering `[eventStart, min(now, eventEnd)]`
    /// (plus `twapLookbackSeconds` pre-roll when TWAP-settled), calibrated to Coinbase USD when
    /// the market settles on USD rather than USDT.
    static func fetchExchange1sSeedWithTail(
        symbol: String,
        eventStart: Date,
        eventEnd: Date,
        twapLookbackSeconds: Int?,
        usesBinance: Bool
    ) async -> SeedResult {
        let now = Date()
        let end = min(now, eventEnd)
        guard end > eventStart else { return SeedResult(points: [], rawTail: []) }
        let lookback = TimeInterval(twapLookbackSeconds ?? 0)
        let roundDuration = eventEnd.timeIntervalSince(eventStart)
        let max1sSpan: TimeInterval = LowDataPolicy.isLowData
            ? (120 + lookback)
            : (roundDuration <= 900 ? (900 + lookback) : (300 + lookback))
        let fetchStart = max(eventStart.addingTimeInterval(-lookback), end.addingTimeInterval(-max1sSpan))
        let startMs = Int64((fetchStart.timeIntervalSince1970 * 1000).rounded(.down))
        let endMs = Int64((end.timeIntervalSince1970 * 1000).rounded(.up))
        let pair = symbol.hasSuffix("USDT") ? symbol.uppercased() : "\(symbol.uppercased())USDT"
        let estimatedCount = min(1000, max(10, Int((end.timeIntervalSince(fetchStart)).rounded(.up)) + 5))
        guard let url = URL(
            string: "https://data-api.binance.vision/api/v3/klines?symbol=\(pair)&interval=1s&startTime=\(startMs)&endTime=\(endMs)&limit=\(estimatedCount)"
        ) else { return SeedResult(points: [], rawTail: []) }

        let coarseURL: URL?
        if roundDuration > 900 && fetchStart > eventStart {
            let coarseInterval = roundDuration <= 3_600 ? "1m" : "5m"
            let coarseStartMs = Int64((eventStart.timeIntervalSince1970 * 1000).rounded(.down))
            coarseURL = URL(
                string: "https://data-api.binance.vision/api/v3/klines?symbol=\(pair)&interval=\(coarseInterval)&startTime=\(coarseStartMs)&endTime=\(startMs)&limit=500"
            )
        } else {
            coarseURL = nil
        }

        let session = sharedSession

        async let klineData: Data? = {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            req.httpShouldHandleCookies = false
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return data
        }()
        async let coarseKlineData: Data? = {
            guard let coarseURL else { return nil }
            var req = URLRequest(url: coarseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            req.httpShouldHandleCookies = false
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return data
        }()
        async let coinbaseUSDPrice: Double? = {
            guard !usesBinance,
                  PublicCryptoPriceStream.supportsCoinbaseUSD(symbol),
                  let cbURL = URL(string: "https://api.exchange.coinbase.com/products/\(symbol.uppercased())-USD/ticker") else {
                return nil
            }
            var req = URLRequest(url: cbURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
            req.httpShouldHandleCookies = false
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            struct Ticker: Decodable { let price: String? }
            guard let dto = try? JSONDecoder().decode(Ticker.self, from: data),
                  let raw = dto.price, let value = Double(raw), value.isFinite, value > 0 else { return nil }
            return value
        }()

        guard let rawKlines = await klineData else { return SeedResult(points: [], rawTail: []) }
        let finePoints = parseBinance1sKlines(data: rawKlines)
        let coarsePoints = (await coarseKlineData).map(parseBinance1sKlines(data:)) ?? []
        var mergedByDate: [Date: CryptoSpotPricePoint] = [:]
        for pt in coarsePoints { mergedByDate[pt.date] = pt }
        for pt in finePoints { mergedByDate[pt.date] = pt }
        var rawPoints = mergedByDate.values.sorted { $0.date < $1.date }
        guard !rawPoints.isEmpty else { return SeedResult(points: [], rawTail: []) }

        // Calibrate USDT seed to Coinbase USD so transitioning into live Coinbase ticks is seamless.
        if let cbPrice = await coinbaseUSDPrice,
           let lastBinance = rawPoints.last.map({ NSDecimalNumber(decimal: $0.price).doubleValue }),
           lastBinance > 0 {
            let ratio = cbPrice / lastBinance
            if ratio.isFinite, (0.95...1.05).contains(ratio) {
                rawPoints = rawPoints.map { point in
                    let adjusted = NSDecimalNumber(decimal: point.price).doubleValue * ratio
                    return CryptoSpotPricePoint(date: point.date, price: Decimal(adjusted))
                }
            }
        }

        let rawTail: [CryptoSpotPricePoint]
        if let twap = twapLookbackSeconds, twap > 0, let latestDate = rawPoints.last?.date {
            let cutoff = latestDate.addingTimeInterval(-Double(twap + 5))
            rawTail = rawPoints.filter { $0.date >= cutoff }
        } else {
            rawTail = []
        }

        var outputPoints = rawPoints
        if let twap = twapLookbackSeconds, twap > 0 {
            var smoother = RollingTWAPSmoother(windowSeconds: Double(twap))
            outputPoints = rawPoints.map { smoother.ingest($0) }
        }

        let filtered = outputPoints.filter { $0.date >= eventStart && $0.date <= eventEnd && $0.price > 0 }
        return SeedResult(points: filtered, rawTail: rawTail)
    }

    static func parseBinance1sKlines(data: Data) -> [CryptoSpotPricePoint] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else { return [] }
        var result: [CryptoSpotPricePoint] = []
        result.reserveCapacity(rows.count)
        for row in rows where row.count >= 5 {
            let openMs: Double?
            if let num = row[0] as? Double { openMs = num }
            else if let num = row[0] as? Int64 { openMs = Double(num) }
            else if let num = row[0] as? Int { openMs = Double(num) }
            else { openMs = nil }

            let closePrice: Decimal?
            if let str = row[4] as? String {
                closePrice = Decimal(string: str, locale: Locale(identifier: "en_US_POSIX"))
            } else if let num = row[4] as? Double {
                closePrice = Decimal(num)
            } else {
                closePrice = nil
            }

            guard let ms = openMs, ms.isFinite, ms > 0,
                  let price = closePrice, !price.isNaN, price > 0 else { continue }
            result.append(CryptoSpotPricePoint(date: Date(timeIntervalSince1970: ms / 1000), price: price))
        }
        return result.sorted { $0.date < $1.date }
    }

    /// Streams 1-second USD TWAP candles from `unified-api.polymarket.us` for `BTC`/`ETH`/`SOL`/`XRP`.
    /// Returns `true` if the round completed normally, or `false` to fall back to exchange WebSockets.
    private static func followPolymarketUS(
        symbol: String,
        eventStart: Date,
        eventEnd: Date,
        into continuation: AsyncStream<CryptoSpotPriceSnapshot>.Continuation
    ) async -> Bool {
        let lower = symbol.lowercased()
        let startSec = Int64(eventStart.timeIntervalSince1970)
        let endSec = Int64(eventEnd.timeIntervalSince1970)
        guard startSec < endSec else { return true }

        var byDate: [Date: CryptoSpotPricePoint] = [:]
        var latest: CryptoSpotPricePoint?
        var lastFetchedSec: Int64?
        var consecutiveFailures = 0
        var hasEverSucceeded = false
        let clock = ContinuousClock()

        let session = sharedSession

        while !Task.isCancelled {
            let cycleStart = clock.now
            let nowSec = Int64(Date().timeIntervalSince1970)
            let isClosed = nowSec >= endSec

            let fromSec: Int64
            if let last = lastFetchedSec {
                fromSec = max(startSec - 5, last - 1)
            } else if nowSec < startSec {
                fromSec = nowSec - 10
            } else {
                // Seed up to the full current round for 5m/15m (capped at 900s for 1h+ cadences).
                fromSec = max(startSec, nowSec - max(600, min(900, endSec - startSec)))
            }
            let queryEnd: Int64? = isClosed ? endSec : nil

            do {
                let rows = try await fetchPolymarketUSHistory(
                    symbolLower: lower,
                    from: fromSec,
                    end: queryEnd,
                    session: session
                )
                try Task.checkCancellation()
                hasEverSucceeded = true
                consecutiveFailures = 0

                var changed = false
                for point in rows where point.price > 0 && point.date <= eventEnd {
                    let sec = Int64(point.date.timeIntervalSince1970)
                    if lastFetchedSec.map({ sec > $0 }) ?? true {
                        lastFetchedSec = sec
                    }
                    if latest.map({ point.date >= $0.date }) ?? true {
                        if latest != point {
                            latest = point
                            changed = true
                        }
                    }
                    if point.date >= eventStart {
                        if byDate[point.date] != point {
                            byDate[point.date] = point
                            changed = true
                        }
                    }
                }

                if changed || !rows.isEmpty {
                    let sorted = Array(byDate.values.sorted { $0.date < $1.date }.suffix(5000))
                    continuation.yield(CryptoSpotPriceSnapshot(points: sorted, latest: latest))
                }

                if isClosed, let last = lastFetchedSec, last >= endSec - 1 {
                    return true
                }
                if nowSec > endSec + 15 {
                    return true
                }
            } catch {
                if Task.isCancelled { return true }
                consecutiveFailures += 1
                // Fall back quickly if unavailable before first sample, or after 3 consecutive errors.
                if (!hasEverSucceeded && consecutiveFailures >= 2) || consecutiveFailures >= 4 {
                    return false
                }
            }

            let delay: Duration = consecutiveFailures > 0
                ? .seconds(min(5, consecutiveFailures + (LowDataPolicy.isLowData ? 2 : 0)))
                : LowDataPolicy.cryptoUSPollInterval
            do {
                try await clock.sleep(until: cycleStart.advanced(by: delay))
            } catch {
                return true
            }
        }
        return true
    }

    static func fetchPolymarketUSHistory(
        symbolLower: String,
        from: Int64,
        end: Int64?,
        session: URLSession
    ) async throws -> [CryptoSpotPricePoint] {
        let url = URL(string: "https://unified-api.polymarket.us/gateway.asset_prices.v1.AssetPricesService/GetAssetPriceHistory")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/proto", forHTTPHeaderField: "Content-Type")
        request.setValue("application/proto", forHTTPHeaderField: "Accept")
        request.httpBody = polymarketUSRequestBody(symbolLower: symbolLower, from: from, end: end)
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              body.count <= 1_048_576 else {
            throw URLError(.badServerResponse)
        }
        return try decodePolymarketUSHistory(body, expectedSymbolLower: symbolLower)
    }

    static func polymarketUSRequestBody(symbolLower: String, from: Int64, end: Int64?) -> Data {
        var body = Data()
        func appendVarint(_ value: UInt64) {
            var v = value
            while v > 127 {
                body.append(UInt8(v & 127) | 128)
                v >>= 7
            }
            body.append(UInt8(v))
        }
        func appendString(_ tag: UInt8, _ text: String) {
            body.append(tag)
            appendVarint(UInt64(text.utf8.count))
            body.append(contentsOf: text.utf8)
        }
        appendString(10, "crypto:\(symbolLower)")
        body.append(16)
        appendVarint(UInt64(max(0, from)))
        if let end {
            body.append(24)
            appendVarint(UInt64(max(0, end)))
        }
        body.append(contentsOf: [32, 1]) // 1-second buckets.
        return body
    }

    static func decodePolymarketUSHistory(_ body: Data, expectedSymbolLower: String) throws -> [CryptoSpotPricePoint] {
        for series in try USBitcoinRoundPrices.Fields(body[...]).repeated(1) {
            let row = try USBitcoinRoundPrices.Fields(series)
            guard let rawAsset = row.repeated(1).first else { continue }
            let asset = try USBitcoinRoundPrices.Fields(rawAsset)
            guard asset.number(1) == 1,
                  asset.string(2)?.lowercased() == expectedSymbolLower,
                  row.string(2) == "USD",
                  row.number(3) == 1 else { continue }
            return try row.repeated(6).compactMap { bytes in
                let candle = try USBitcoinRoundPrices.Fields(bytes)
                guard (candle.number(6) ?? 0) > 0,
                      let time = candle.number(1),
                      time <= 253_402_300_799,
                      let raw = candle.string(5),
                      let price = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
                      !price.isNaN, price > 0 else { return nil }
                return CryptoSpotPricePoint(date: Date(timeIntervalSince1970: Double(time)), price: price)
            }
        }
        throw URLError(.cannotParseResponse)
    }
}

/// Public exchange WebSocket stream conforming to `CryptoSpotPriceStreaming`.
/// Uses Coinbase Exchange USD tickers for USD/Chainlink markets and Binance public market-data
/// WebSockets (`data-stream.binance.vision`) for Binance markets or fallback pairs (such as `BNB`).
public struct PublicCryptoPriceStream: CryptoSpotPriceStreaming {
    private static let coinbaseSupportedSymbols: Set<String> = [
        "BTC", "ETH", "SOL", "XRP", "DOGE", "HBAR", "ZEC", "HYPE", "ADA", "SUI", "AVAX", "LINK", "LTC"
    ]

    static func supportsCoinbaseUSD(_ symbol: String) -> Bool {
        coinbaseSupportedSymbols.contains(symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    private let twapLookbackSeconds: Int?
    private let usesBinance: Bool
    private let initialRawPoints: [CryptoSpotPricePoint]
    #if canImport(os)
    private let logger = Logger(subsystem: "com.nextoutcome.networking", category: "PublicCryptoPriceStream")
    #endif

    public init(
        twapLookbackSeconds: Int? = nil,
        usesBinance: Bool = false,
        initialRawPoints: [CryptoSpotPricePoint] = []
    ) {
        self.twapLookbackSeconds = twapLookbackSeconds
        self.usesBinance = usesBinance
        self.initialRawPoints = initialRawPoints
    }

    public func prices(symbol: String) -> AsyncStream<CryptoSpotPricePoint> {
        AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                for await update in priceUpdates(symbol: symbol) {
                    guard !Task.isCancelled else { return }
                    if case .tick(let point) = update {
                        continuation.yield(point)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func priceUpdates(symbol: String) -> AsyncStream<CryptoSpotPriceUpdate> {
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let preferBinance = usesBinance || !Self.coinbaseSupportedSymbols.contains(upper)
        let twapWindow = usesBinance ? nil : twapLookbackSeconds
        let warmRawPoints = initialRawPoints

        return AsyncStream { continuation in
            let task = Task {
                defer { continuation.finish() }
                var attempt = 0
                var useBinanceNext = preferBinance
                var smoother = twapWindow.map { window -> RollingTWAPSmoother in
                    var instance = RollingTWAPSmoother(windowSeconds: Double(window))
                    for point in warmRawPoints {
                        _ = instance.ingest(point)
                    }
                    return instance
                }

                while !Task.isCancelled {
                    let receivedTick: Bool
                    if useBinanceNext {
                        receivedTick = await Self.runBinanceConnection(
                            symbol: upper,
                            smoother: &smoother,
                            into: continuation
                        )
                    } else {
                        receivedTick = await Self.runCoinbaseConnection(
                            symbol: upper,
                            smoother: &smoother,
                            into: continuation
                        )
                    }
                    guard !Task.isCancelled else { return }

                    if receivedTick {
                        attempt = 1
                    } else {
                        attempt = min(attempt + 1, 6)
                        // Alternate provider on failure when Coinbase is also supported.
                        if !preferBinance {
                            useBinanceNext.toggle()
                        }
                    }

                    let delay = RTDSSocket.backoff(attempt)
                    do { try await Task.sleep(for: delay) } catch { return }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Coinbase Exchange WebSocket (USD pairs)

    private static func runCoinbaseConnection(
        symbol: String,
        smoother: inout RollingTWAPSmoother?,
        into output: AsyncStream<CryptoSpotPriceUpdate>.Continuation
    ) async -> Bool {
        guard let url = URL(string: "wss://ws-feed.exchange.coinbase.com") else { return false }
        let productID = "\(symbol)-USD"
        let connection = URLSessionRTDSConnection(url: url)
        let activity = RTDSPriceActivity()
        let updates = AsyncStream<CryptoSpotPricePoint>.makeStream()

        let reader = Task {
            defer { updates.continuation.finish() }
            do {
                let subPayload: [String: Any] = [
                    "type": "subscribe",
                    "product_ids": [productID],
                    "channels": ["ticker"]
                ]
                let subData = try JSONSerialization.data(withJSONObject: subPayload)
                try await connection.send(String(decoding: subData, as: UTF8.self))

                let isoWithFrac = ISO8601DateFormatter()
                isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let isoPlain = ISO8601DateFormatter()
                isoPlain.formatOptions = [.withInternetDateTime]

                while !Task.isCancelled {
                    let data = try await connection.receive()
                    try Task.checkCancellation()
                    if let point = parseCoinbaseTicker(
                        data: data,
                        expectedProductID: productID,
                        isoWithFrac: isoWithFrac,
                        isoPlain: isoPlain
                    ) {
                        await activity.recordPrice(sourceTime: point.date)
                        updates.continuation.yield(point)
                    }
                }
            } catch {
                // Reconnect loop handles recovery.
            }
        }

        let watchdog = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if await activity.isExpired(timeout: .seconds(12), liveTimeout: .seconds(15)) {
                    updates.continuation.finish()
                    return
                }
            }
        }

        defer {
            updates.continuation.finish()
            reader.cancel()
            watchdog.cancel()
            connection.close()
        }

        for await point in updates.stream {
            guard !Task.isCancelled else { break }
            let emitted = smoother?.ingest(point) ?? point
            output.yield(.tick(emitted))
        }
        return await activity.hasReceivedPrice
    }

    static func parseCoinbaseTicker(
        data: Data,
        expectedProductID: String,
        isoWithFrac: ISO8601DateFormatter,
        isoPlain: ISO8601DateFormatter
    ) -> CryptoSpotPricePoint? {
        struct TickerDTO: Decodable {
            let type: String?
            let product_id: String?
            let price: String?
            let time: String?
        }
        guard let dto = try? JSONDecoder().decode(TickerDTO.self, from: data),
              dto.type == "ticker",
              dto.product_id?.caseInsensitiveCompare(expectedProductID) == .orderedSame,
              let rawPrice = dto.price,
              let price = Decimal(string: rawPrice, locale: Locale(identifier: "en_US_POSIX")),
              !price.isNaN, price > 0 else {
            return nil
        }
        let date: Date
        if let rawTime = dto.time,
           let parsed = isoWithFrac.date(from: rawTime) ?? isoPlain.date(from: rawTime) {
            date = parsed
        } else {
            date = Date()
        }
        return CryptoSpotPricePoint(date: date, price: price)
    }

    // MARK: - Binance Public Market-Data WebSocket (USDT pairs, global non-geoblocked)

    private static func runBinanceConnection(
        symbol: String,
        smoother: inout RollingTWAPSmoother?,
        into output: AsyncStream<CryptoSpotPriceUpdate>.Continuation
    ) async -> Bool {
        let pair = symbol.hasSuffix("USDT") ? symbol.lowercased() : "\(symbol.lowercased())usdt"
        guard let url = URL(string: "wss://data-stream.binance.vision/ws/\(pair)@miniTicker") else {
            return false
        }
        let connection = URLSessionRTDSConnection(url: url)
        let activity = RTDSPriceActivity()
        let updates = AsyncStream<CryptoSpotPricePoint>.makeStream()

        let reader = Task {
            defer { updates.continuation.finish() }
            do {
                while !Task.isCancelled {
                    let data = try await connection.receive()
                    try Task.checkCancellation()
                    if let point = parseBinanceMiniTicker(data: data, expectedPair: pair) {
                        await activity.recordPrice(sourceTime: point.date)
                        updates.continuation.yield(point)
                    }
                }
            } catch {
                // Reconnect loop handles recovery.
            }
        }

        let watchdog = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if await activity.isExpired(timeout: .seconds(12), liveTimeout: .seconds(15)) {
                    updates.continuation.finish()
                    return
                }
            }
        }

        defer {
            updates.continuation.finish()
            reader.cancel()
            watchdog.cancel()
            connection.close()
        }

        for await point in updates.stream {
            guard !Task.isCancelled else { break }
            let emitted = smoother?.ingest(point) ?? point
            output.yield(.tick(emitted))
        }
        return await activity.hasReceivedPrice
    }

    static func parseBinanceMiniTicker(data: Data, expectedPair: String) -> CryptoSpotPricePoint? {
        struct MiniTickerDTO: Decodable {
            let E: Double?
            let s: String?
            let c: String?
        }
        guard let dto = try? JSONDecoder().decode(MiniTickerDTO.self, from: data),
              dto.s?.caseInsensitiveCompare(expectedPair) == .orderedSame,
              let rawClose = dto.c,
              let price = Decimal(string: rawClose, locale: Locale(identifier: "en_US_POSIX")),
              !price.isNaN, price > 0 else {
            return nil
        }
        let timestamp: Date
        if let ms = dto.E, ms.isFinite, ms > 0 {
            timestamp = Date(timeIntervalSince1970: ms / 1000)
        } else {
            timestamp = Date()
        }
        return CryptoSpotPricePoint(date: timestamp, price: price)
    }
}

/// Computes a rolling time-weighted average price over the trailing `windowSeconds`
/// for exchange fallback ticks on TWAP-settled markets.
private struct RollingTWAPSmoother: Sendable {
    private let windowSeconds: TimeInterval
    private var samples: [(date: Date, price: Double)] = []

    init(windowSeconds: TimeInterval) {
        self.windowSeconds = max(1, windowSeconds)
    }

    mutating func ingest(_ point: CryptoSpotPricePoint) -> CryptoSpotPricePoint {
        let value = NSDecimalNumber(decimal: point.price).doubleValue
        guard value.isFinite, value > 0 else { return point }
        if let last = samples.last, point.date < last.date {
            return point
        }
        if let last = samples.last, last.date == point.date {
            samples[samples.count - 1] = (point.date, value)
        } else {
            samples.append((point.date, value))
        }
        let cutoff = point.date.addingTimeInterval(-windowSeconds)
        while samples.count > 2, samples[1].date <= cutoff {
            samples.removeFirst()
        }
        guard samples.count >= 2 else { return point }

        var weightedSum: Double = 0
        var totalDuration: Double = 0
        for index in 0..<(samples.count - 1) {
            let start = max(samples[index].date, cutoff)
            let end = samples[index + 1].date
            let dt = end.timeIntervalSince(start)
            guard dt > 0 else { continue }
            weightedSum += samples[index].price * dt
            totalDuration += dt
        }
        guard totalDuration > 0 else { return point }
        let average = weightedSum / totalDuration
        guard average.isFinite, average > 0 else { return point }
        return CryptoSpotPricePoint(date: point.date, price: Decimal(average))
    }
}
