import Foundation

/// The authoritative asset, duration and oracle configuration of an up/down market.
public struct CryptoMarketConfiguration: Hashable, Sendable {
    public let asset: String?
    public let duration: TimeInterval?
    public let twapEnabled: Bool?
    public let twapLookbackSeconds: Int?

    public init(asset: String?, duration: TimeInterval?, twapEnabled: Bool?, twapLookbackSeconds: Int?) {
        self.asset = asset
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.twapEnabled = twapEnabled
        self.twapLookbackSeconds = twapLookbackSeconds
    }

    public static func seconds(for duration: String?) -> TimeInterval? {
        guard let duration else { return nil }
        let value = duration.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let named: [String: Double] = ["fiveminute": 300, "fifteenminute": 900, "hourly": 3600,
                                      "fourhour": 14400, "daily": 86400, "weekly": 604800]
        if let seconds = named[value] { return seconds }
        if let seconds = Double(value), seconds.isFinite, seconds > 0 { return seconds }
        guard let suffix = value.last, let amount = Double(value.dropLast()), amount.isFinite, amount > 0 else { return nil }
        let multiplier: Double
        switch suffix {
        case "s": multiplier = 1
        case "m": multiplier = 60
        case "h": multiplier = 3600
        case "d": multiplier = 86400
        case "w": multiplier = 604800
        default: return nil
        }
        let seconds = amount * multiplier
        return seconds.isFinite ? seconds : nil
    }
}
