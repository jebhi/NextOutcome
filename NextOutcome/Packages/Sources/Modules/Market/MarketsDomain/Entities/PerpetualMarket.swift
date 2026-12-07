import Foundation

public struct PerpetualMarkPoint: Identifiable, Sendable, Hashable {
    public let date: Date
    public let price: Double
    public var id: Date { date }
    public init(date: Date, price: Double) { self.date = date; self.price = price }
}

public struct PerpetualCandle: Identifiable, Sendable {
    public let date: Date
    public let open: Double
    public let high: Double
    public let low: Double
    public let close: Double
    public let volume: Double
    public let updatedAt: Date?
    public var id: Date { date }

    public init(date: Date, open: Double, high: Double, low: Double, close: Double, volume: Double, updatedAt: Date? = nil) {
        self.date = date
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.updatedAt = updatedAt
    }
}

public enum PerpetualChartRange: String, CaseIterable, Sendable {
    case realtime = "Realtime"
    case hour = "1H"
    case day = "1D"
    case week = "1W"
    case month = "1M"
    case year = "1Y"
    case all = "All"

    public var duration: TimeInterval {
        switch self {
        case .realtime: 180
        case .hour: 3_600
        case .day: 86_400
        case .week: 604_800
        case .month: 2_592_000
        case .year: 31_536_000
        case .all: .infinity
        }
    }

    public var candleInterval: String {
        switch self {
        case .realtime: "1m"
        case .hour: "1m"
        case .day: "15m"
        case .week: "1h"
        case .month: "4h"
        case .year, .all: "1d"
        }
    }
    /// The official area chart reads mark-price history, separate from trade-price OHLC.
    public var markInterval: String {
        switch self { case .realtime: "1s"; case .hour: "1m"; case .day: "5m"; case .week: "30m"; case .month: "1h"; case .year, .all: "1d" }
    }
}

public struct PerpetualMarket: Identifiable, Sendable {
    public let id: Int
    public let symbol: String
    public let category: String
    public let markPrice: Decimal?
    public let indexPrice: Decimal?
    public let change24h: Decimal?
    public let volume24h: Decimal?
    public let fundingRate: Decimal?
    public let fundingInterval: String
    public let openInterest: Decimal?
    public let updatedAt: Date?
    public let logoLightURL: URL?
    public let logoDarkURL: URL?
    public let maxLeverage: Int?
    public let priceDecimals: Int?
    public let listedAt: Date?
    public let featuredRank: Int?

    public init(id: Int, symbol: String, category: String, markPrice: Decimal?, indexPrice: Decimal?,
                change24h: Decimal?, volume24h: Decimal?, fundingRate: Decimal?, fundingInterval: String,
                openInterest: Decimal?, updatedAt: Date?, logoLightURL: URL? = nil, logoDarkURL: URL? = nil,
                maxLeverage: Int? = nil, priceDecimals: Int? = nil, listedAt: Date? = nil, featuredRank: Int? = nil) {
        self.id = id
        self.symbol = symbol
        self.category = category
        self.markPrice = markPrice
        self.indexPrice = indexPrice
        self.change24h = change24h
        self.volume24h = volume24h
        self.fundingRate = fundingRate
        self.fundingInterval = fundingInterval
        self.openInterest = openInterest
        self.updatedAt = updatedAt
        self.logoLightURL = logoLightURL
        self.logoDarkURL = logoDarkURL
        self.maxLeverage = maxLeverage
        self.priceDecimals = priceDecimals
        self.listedAt = listedAt
        self.featuredRank = featuredRank
    }
}
