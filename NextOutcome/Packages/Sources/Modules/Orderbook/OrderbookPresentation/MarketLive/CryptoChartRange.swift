import Foundation
import OrderbookDomain

/// A rolling live trace is not the same range as the whole market round.
enum CryptoChartRange: String, CaseIterable, Hashable {
    case realtime, window, oneHour, oneDay, oneWeek, oneMonth, all
    var title: String {
        switch self {
        case .realtime: "Realtime"
        case .window: "This round"
        case .oneHour: "1H"
        case .oneDay: "1D"
        case .oneWeek: "1W"
        case .oneMonth: "1M"
        case .all: "All"
        }
    }
    var isHistory: Bool { self != .realtime && self != .window }
    var duration: TimeInterval {
        switch self {
        case .realtime: 60
        case .window: 0
        case .oneHour: 3600
        case .oneDay: 86400
        case .oneWeek: 604800
        case .oneMonth: 30 * 86_400
        case .all: .infinity
        }
    }
    var historyInterval: PriceHistoryInterval {
        switch self {
        case .realtime, .window, .oneHour: .oneHour
        case .oneDay: .oneDay
        case .oneWeek: .oneWeek
        case .oneMonth: .oneMonth
        case .all: .max
        }
    }
}

struct LivePriceTimeDomain {
    static func range(start: Date, end: Date, latest: Date, liveDuration: TimeInterval?) -> ClosedRange<Date> {
        guard let liveDuration else { return start...max(start.addingTimeInterval(1), end) }
        let upper = max(start.addingTimeInterval(1), min(latest, end))
        return max(start, upper.addingTimeInterval(-max(1, liveDuration)))...upper
    }
}
