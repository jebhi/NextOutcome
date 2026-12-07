import Foundation

/// A multi-topic union must show an event once and preserve the chosen feed order.
public enum EventFeedMerge {
    public static func events(_ input: [Event], sort: EventSort) -> [Event] {
        let latest = Dictionary(input.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        return latest.values.sorted { a, b in
            let left: Double, right: Double
            switch sort {
            case .volume24h: left = NSDecimalNumber(decimal: a.volume24hr).doubleValue; right = NSDecimalNumber(decimal: b.volume24hr).doubleValue
            case .volume1wk: left = NSDecimalNumber(decimal: a.volume1wk).doubleValue; right = NSDecimalNumber(decimal: b.volume1wk).doubleValue
            case .volume1mo: left = NSDecimalNumber(decimal: a.volume1mo).doubleValue; right = NSDecimalNumber(decimal: b.volume1mo).doubleValue
            case .volumeTotal: left = NSDecimalNumber(decimal: a.volume).doubleValue; right = NSDecimalNumber(decimal: b.volume).doubleValue
            case .liquidity: left = NSDecimalNumber(decimal: a.liquidity).doubleValue; right = NSDecimalNumber(decimal: b.liquidity).doubleValue
            case .newest: left = a.creationDate?.timeIntervalSince1970 ?? 0; right = b.creationDate?.timeIntervalSince1970 ?? 0
            case .competitive: left = a.competitive ?? 0; right = b.competitive ?? 0
            case .endingSoon: left = -(a.endDate?.timeIntervalSince1970 ?? Double.greatestFiniteMagnitude); right = -(b.endDate?.timeIntervalSince1970 ?? Double.greatestFiniteMagnitude)
            case .closedTime: left = a.endDate?.timeIntervalSince1970 ?? 0; right = b.endDate?.timeIntervalSince1970 ?? 0
            }
            return left == right ? a.id < b.id : left > right
        }
    }
}
