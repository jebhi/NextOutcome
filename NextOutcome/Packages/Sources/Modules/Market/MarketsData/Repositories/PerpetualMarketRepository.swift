import Foundation
import MarketsDomain
import Networking

public struct PerpetualMarketRepository: Sendable {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }
    public func largestPositions(instrumentID: Int, limit: Int = 20) async throws -> PerpetualHolderSnapshot {
        let response: PerpetualHolderResponseDTO = try await client.fetch(Endpoint(host: .perps, path: "/v1/info/largest-positions", query: [
            "instrument_id": String(instrumentID), "limit": String(min(50, max(1, limit)))
        ]))
        guard response.instrumentId == instrumentID else { throw APIError.badURL }
        let snapshot = response.snapshot
        guard !snapshot.holders.isEmpty else { return snapshot }
        let accounts = Set(snapshot.holders.map { $0.account.lowercased() }).sorted()
        // The official page resolves largest-position accounts with one batched Gamma request.
        let profiles: PublicProfilesResponse
        do {
            profiles = try await client.fetch(Endpoint(host: .gamma, path: "/public-profiles",
                extraQueryItems: accounts.map { URLQueryItem(name: "address", value: $0) }))
        } catch {
            try Task.checkCancellation()
            return snapshot
        }
        var byAccount: [String: PublicProfile] = [:]
        for profile in profiles.profiles {
            for address in [profile.address, profile.proxyWallet].compactMap({ $0 }) {
                byAccount[address.lowercased()] = profile
            }
        }
        return .init(instrumentID: snapshot.instrumentID, symbol: snapshot.symbol,
                     timestamp: snapshot.timestamp, total: snapshot.total,
                     holders: snapshot.holders.map { holder in
            guard let profile = byAccount[holder.account.lowercased()] else { return holder }
            return holder.withProfile(name: profile.displayName, imageURL: profile.imageURL)
        })
    }

    private struct PublicProfilesResponse: Decodable { let profiles: [PublicProfile] }
    private struct PublicProfile: Decodable {
        let address: String?
        let proxyWallet: String?
        let displayUsernamePublic: Bool?
        let name: String?
        let pseudonym: String?
        let profileImage: String?
        let profileImageOptimized: String?
        var displayName: String? {
            let values = displayUsernamePublic == false ? [pseudonym] : [name, pseudonym]
            return values.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        }
        var imageURL: URL? {
            [profileImageOptimized, profileImage].compactMap { $0 }.compactMap(URL.init(string:)).first
        }
    }

    public func markHistory(instrumentId: Int, range: PerpetualChartRange) async throws -> [PerpetualMarkPoint] {
        let start = range == .all ? Date(timeIntervalSince1970: 0) : Date.now.addingTimeInterval(-range.duration)
        let primary = try await markHistory(instrumentId: instrumentId, interval: range.markInterval, start: start)
        guard range == .all || range == .year, primary.count < 16 else { return primary }
        // A new listing can occupy just one daily bucket. Keep the requested time
        // horizon and ask the mark feed for finer observations within it.
        var best = primary
        for interval in ["1h", "5m", "1m"] {
            try Task.checkCancellation()
            do {
                let finer = try await markHistory(instrumentId: instrumentId, interval: interval, start: start)
                if finer.count > best.count { best = finer }
                if best.count >= 16 { break }
            } catch {
                try Task.checkCancellation()
                if best.isEmpty { throw error }
                break
            }
        }
        return best
    }

    public func sparkline(instrumentId: Int) async throws -> [PerpetualMarkPoint] {
        try await markHistory(instrumentId: instrumentId, interval: "1h", start: .now.addingTimeInterval(-86_400))
    }

    private func markHistory(instrumentId: Int, interval: String, start: Date) async throws -> [PerpetualMarkPoint] {
        var cursor = Int64(start.timeIntervalSince1970 * 1000)
        var byDate: [Date: PerpetualMarkPoint] = [:]
        while true {
            try Task.checkCancellation()
            let endpoint = Endpoint(host: .perps, path: "/v1/info/mark-history", query: [
                "instrument_id": String(instrumentId), "interval": interval, "start_timestamp": String(cursor)
            ])
            let response: MarkHistoryResponse = try await client.fetch(endpoint)
            for row in response.data {
                if let point = row.point { byDate[point.date] = point }
            }
            guard response.more == true else { break }
            guard let last = response.data.compactMap(\.timestamp).max(), last >= cursor, last < Int64.max else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Mark history cursor did not advance"))
            }
            cursor = last + 1
        }
        return byDate.values.sorted { $0.date < $1.date }
    }

    private struct MarkHistoryResponse: Decodable {
        let data: [MarkHistoryRow]
        let more: Bool?
    }

    private struct MarkHistoryRow: Decodable {
        let timestamp: Int64?
        let point: PerpetualMarkPoint?

        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            timestamp = try? row.decode(Int64.self)
            let value = (try? row.decode(Double.self)) ?? (try? row.decode(String.self)).flatMap(Double.init)
            if let timestamp, timestamp >= 0, let value, value.isFinite, value > 0 {
                point = .init(date: Date(timeIntervalSince1970: Double(timestamp) / 1000), price: value)
            } else {
                point = nil
            }
        }
    }

    public func candles(instrumentId: Int, range: PerpetualChartRange) async throws -> [PerpetualCandle] {
        let start = range == .all ? Date(timeIntervalSince1970: 0) : Date.now.addingTimeInterval(-range.duration)
        let endpoint = Endpoint(host: .perps, path: "/v1/info/klines", query: [
            "instrument_id": String(instrumentId),
            "interval": range.candleInterval,
            "start_timestamp": String(Int64(start.timeIntervalSince1970 * 1000))
        ])
        let response: CandleResponse = try await client.fetch(endpoint)
        return response.data.map(\.candle).sorted { $0.date < $1.date }
    }

    private struct CandleResponse: Decodable {
        let data: [CandleRow]
    }

    private struct CandleRow: Decodable {
        let candle: PerpetualCandle

        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            let timestamp = try row.decode(Double.self)
            func number(_ row: inout UnkeyedDecodingContainer) throws -> Double {
                if let value = try? row.decode(Double.self), value.isFinite { return value }
                if let value = Double(try row.decode(String.self)), value.isFinite { return value }
                throw DecodingError.dataCorruptedError(in: row, debugDescription: "Invalid candle value")
            }
            candle = try PerpetualCandle(
                date: Date(timeIntervalSince1970: timestamp / 1000),
                open: number(&row), high: number(&row), low: number(&row),
                close: number(&row), volume: number(&row)
            )
        }
    }

    public func markets() async throws -> [PerpetualMarket] {
        async let instruments: [Instrument] = client.fetch(feed("instruments"))
        async let tickers: [Ticker] = client.fetch(feed("tickers"))
        async let statistics: [Statistics] = client.fetch(feed("statistics"))
        async let curatedLists: [CuratedList]? = try? client.fetch(feed("curated-lists"))
        let (catalog, quotes, stats) = try await (instruments, tickers, statistics)
        let lists = await curatedLists ?? []
        let featuredIDs = ["discover_pinned", "discover_featured"].flatMap { name in
            lists.first { $0.name == name }?.activeInstrumentIds ?? []
        }
        let featuredRanks = Dictionary(featuredIDs.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let quoteById = Dictionary(quotes.map { ($0.instrumentId, $0) }, uniquingKeysWith: { first, _ in first })
        let statsById = Dictionary(stats.map { ($0.instrumentId, $0) }, uniquingKeysWith: { first, _ in first })

        return catalog.map { instrument in
            let quote = quoteById[instrument.instrumentId]
            let stat = statsById[instrument.instrumentId]
            let mark = decimal(quote?.markPrice)
            let dayOpen = decimal(stat?.openPrice)
            let change = mark.flatMap { mark in dayOpen.flatMap { $0 > 0 ? (mark - $0) / $0 : nil } }
            return PerpetualMarket(
                id: instrument.instrumentId,
                symbol: instrument.displaySymbol ?? instrument.symbol,
                category: instrument.category,
                markPrice: mark,
                indexPrice: decimal(quote?.indexPrice),
                change24h: change,
                volume24h: decimal(stat?.volume),
                fundingRate: decimal(quote?.fundingRate),
                fundingInterval: instrument.fundingInterval,
                openInterest: decimal(quote?.openInterest),
                updatedAt: quote?.timestamp.map { Date(timeIntervalSince1970: $0 / 1000) },
                logoLightURL: instrument.logo?.light.flatMap(URL.init(string:)),
                logoDarkURL: instrument.logo?.dark.flatMap(URL.init(string:)),
                maxLeverage: instrument.maxLeverage,
                priceDecimals: instrument.priceDecimals,
                listedAt: instrument.uiLiveTime.map { Date(timeIntervalSince1970: $0 / 1000) },
                featuredRank: featuredRanks[instrument.instrumentId]
            )
        }
        .sorted { ($0.volume24h ?? 0) > ($1.volume24h ?? 0) }
    }

    public func quotes() async throws -> [PerpetualQuote] {
        let tickers: [Ticker] = try await client.fetch(feed("tickers"))
        return tickers.map { ticker in
            PerpetualQuote(instrumentID: ticker.instrumentId, markPrice: decimal(ticker.markPrice),
                           indexPrice: decimal(ticker.indexPrice), fundingRate: decimal(ticker.fundingRate),
                           openInterest: decimal(ticker.openInterest), timestamp: ticker.timestamp.map { Date(timeIntervalSince1970: $0 / 1000) })
        }
    }

    private func feed(_ route: String) -> Endpoint {
        Endpoint(host: .perps, path: "/v1/info/\(route)")
    }

    private func decimal(_ value: String?) -> Decimal? {
        value.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
    }

    private struct Instrument: Decodable {
        struct Logo: Decodable { let light: String?; let dark: String? }
        let instrumentId: Int
        let symbol: String
        let displaySymbol: String?
        let category: String
        let fundingInterval: String
        let logo: Logo?
        let maxLeverage: Int?
        let priceDecimals: Int?
        let uiLiveTime: Double?
    }

    private struct CuratedList: Decodable {
        let name: String
        let activeInstrumentIds: [Int]
    }

    private struct Ticker: Decodable {
        let instrumentId: Int
        let markPrice: String?
        let indexPrice: String?
        let fundingRate: String?
        let openInterest: String?
        let timestamp: Double?
    }

    private struct Statistics: Decodable {
        let instrumentId: Int
        let volume: String?
        let openPrice: String?
    }
}
