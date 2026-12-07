import Foundation

/// Exact public REST parameters for one oracle-priced market window.
struct CryptoRoundPriceQuery {
    static func items(symbol: String, start: Date, end: Date, twap: Int?, variant: String?, isHistory: Bool) throws -> [URLQueryItem] {
        let duration = end.timeIntervalSince(start)
        guard duration.isFinite, duration > 0, duration < Double(Int.max) else { throw CryptoPriceRequestError.unsupportedWindow }
        let selected = variant ?? [300: "fiveminute", 900: "fifteen", 3600: "onehour", 14400: "fourhour", 86400: "oneday"][Int(duration.rounded())]
        guard let selected, ["fiveminute", "fifteen", "onehour", "fourhour", "oneday", "hourly", "daily"].contains(selected) else { throw CryptoPriceRequestError.unsupportedWindow }
        if let twap, ![30, 60].contains(twap) { throw CryptoPriceRequestError.unsupportedOracle }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = isHistory && twap != nil ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        let selection = [URLQueryItem(name: "symbol", value: symbol), .init(name: "eventStartTime", value: formatter.string(from: start))]
        formatter.formatOptions = [.withInternetDateTime]
        let range = [URLQueryItem(name: "variant", value: selected), .init(name: "endDate", value: formatter.string(from: end))]
        let feed = twap.map { [URLQueryItem(name: "twapEnabled", value: "true"), .init(name: "twapLookbackSeconds", value: String($0))] } ?? []
        // historySeed selects a separate viewer-gated API, not the public round history.
        return selection + (isHistory ? feed + range : range + feed)
    }
}

enum CryptoPriceRequestError: Error { case unsupportedWindow, unsupportedOracle }
