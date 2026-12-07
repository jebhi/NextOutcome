import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OrderbookDomain

/// Seeds a five-minute BTC/USD round from history and follows its US event stream.
public struct USBitcoinRoundPrices: CryptoSpotPriceObserving {
    private let rounds = USBitcoinRoundCache()
    public init() {}

    public func snapshots(symbol: String, eventStart: Date, eventEnd: Date) -> AsyncStream<CryptoSpotPriceSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                defer { continuation.finish() }
                let start = Int64(eventStart.timeIntervalSince1970)
                let end = Int64(eventEnd.timeIntervalSince1970)
                guard symbol.uppercased() == "BTC", end - start == 300, start > 0, start % 300 == 0 else { return }
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.calendar = Calendar(identifier: .gregorian)
                formatter.dateFormat = "yyyy-MM-dd-HHmm'z'"
                let eventSlug = "btc-updown-5m-" + formatter.string(from: eventStart)
                let series = await rounds.series(start: start, end: end)
                let observer = await series.observe(continuation)
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        await USBitcoinRoundStream.follow(eventSlug: eventSlug, start: start, end: end, series: series)
                    }
                    await Self.followHistory(slug: "cpc-" + eventSlug, start: start, end: end, series: series)
                    group.cancelAll()
                }
                await series.remove(observer)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func followHistory(slug: String, start: Int64, end: Int64, series: USBitcoinRoundSeries) async {
        var cursor: Int64?
        var seeded = false
        var retryDelay = 1
        let clock = ContinuousClock()
        while !Task.isCancelled {
            let began = clock.now
            let now = Int64(Date().timeIntervalSince1970)
            let streaming = await series.hasRecentTick(now: now)
            if !seeded || now >= end || !streaming {
                let lower = now < start ? now - 5 : max(start, (cursor ?? start) - 2)
                do {
                    let rows = try await fetch(from: lower, end: now >= end ? end : nil, slug: slug)
                    try Task.checkCancellation()
                    let valid = rows.filter { point in
                        let second = Int64(point.date.timeIntervalSince1970)
                        return second >= lower && second < end
                    }
                    await series.receiveHistory(valid)
                    if let last = valid.map({ Int64($0.date.timeIntervalSince1970) }).max() {
                        cursor = max(cursor ?? last, last)
                        seeded = last >= start
                    }
                    retryDelay = 1
                } catch {
                    guard !Task.isCancelled else { return }
                    await series.receiveHistory([])
                    retryDelay = min(30, retryDelay * 2)
                }
            } else {
                retryDelay = 1
            }
            if now >= end, await series.hasFinalSecond() { return }
            if now > end + 30 { return }
            do { try await clock.sleep(until: began.advanced(by: .seconds(retryDelay))) } catch { return }
        }
    }

    private static func fetch(from: Int64, end: Int64?, slug: String) async throws -> [CryptoSpotPricePoint] {
        let url = URL(string: "https://unified-api.polymarket.us/gateway.asset_prices.v1.AssetPricesService/GetAssetPriceHistory")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/proto", forHTTPHeaderField: "Content-Type")
        request.setValue("application/proto", forHTTPHeaderField: "Accept")
        request.httpBody = requestBody(from: from, end: end, slug: slug)
        let (body, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              body.count <= 1_048_576 else { throw URLError(.badServerResponse) }
        return try decode(body)
    }

    static func requestBody(from: Int64, end: Int64?, slug: String) -> Data {
        var body = Data()
        func appendInt(_ value: UInt64) {
            var value = value
            while value > 127 {
                body.append(UInt8(value & 127) | 128)
                value >>= 7
            }
            body.append(UInt8(value))
        }
        func appendText(_ tag: UInt8, _ value: String) {
            body.append(tag)
            appendInt(UInt64(value.utf8.count))
            body.append(contentsOf: value.utf8)
        }
        appendText(10, "crypto:btc")
        body.append(16)
        appendInt(UInt64(from))
        if let end { body.append(24); appendInt(UInt64(end)) }
        body.append(contentsOf: [32, 1]) // One-second buckets.
        appendText(42, slug)
        return body
    }

    static func decode(_ body: Data) throws -> [CryptoSpotPricePoint] {
        for series in try Fields(body[...]).repeated(1) {
            let row = try Fields(series)
            guard let rawAsset = row.repeated(1).first else { continue }
            let asset = try Fields(rawAsset)
            guard asset.number(1) == 1, asset.string(2) == "btc", row.string(2) == "USD",
                  row.number(3) == 1 else { continue }
            return try row.repeated(6).compactMap { bytes in
                let candle = try Fields(bytes)
                guard (candle.number(6) ?? 0) > 0, let time = candle.number(1),
                      time <= 253_402_300_799, let raw = candle.string(5),
                      let price = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
                      !price.isNaN, price > 0 else { return nil }
                return CryptoSpotPricePoint(date: Date(timeIntervalSince1970: Double(time)), price: price)
            }
        }
        throw URLError(.cannotParseResponse)
    }

    /// The unary RPC uses protobuf. Keep length-delimited fields as slices and
    /// tolerate additional fields without mistaking arbitrary bytes for prices.
    struct Fields {
        private var numbers: [UInt64: UInt64] = [:]
        private var bytes: [UInt64: [Data.SubSequence]] = [:]

        init(_ data: Data.SubSequence) throws {
            var index = data.startIndex
            func varint() throws -> UInt64 {
                var value: UInt64 = 0
                for shift in stride(from: 0, through: 63, by: 7) {
                    guard index < data.endIndex else { throw URLError(.cannotParseResponse) }
                    let byte = data[index]
                    index += 1
                    guard shift != 63 || byte <= 1 else { throw URLError(.cannotParseResponse) }
                    value |= UInt64(byte & 127) << shift
                    if byte < 128 { return value }
                }
                throw URLError(.cannotParseResponse)
            }
            while index < data.endIndex {
                let tag = try varint()
                let field = tag >> 3
                guard field > 0 else { throw URLError(.cannotParseResponse) }
                let kind = tag & 7
                switch kind {
                case 0: numbers[field] = try varint()
                case 1, 2, 5:
                    let size = kind == 2 ? try varint() : (kind == 1 ? 8 : 4)
                    guard size <= UInt64(data.endIndex - index) else { throw URLError(.cannotParseResponse) }
                    let end = index + Int(size)
                    if kind == 2 { bytes[field, default: []].append(data[index..<end]) }
                    index = end
                default: throw URLError(.cannotParseResponse)
                }
            }
        }

        func number(_ key: UInt64) -> UInt64? { numbers[key] }
        func repeated(_ key: UInt64) -> [Data.SubSequence] { bytes[key] ?? [] }
        func string(_ key: UInt64) -> String? { bytes[key]?.last.flatMap { String(data: $0, encoding: .utf8) } }
    }
}
