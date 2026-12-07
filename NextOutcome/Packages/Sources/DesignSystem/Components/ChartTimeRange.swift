import Foundation

public enum ChartTimeRange: String, CaseIterable, Hashable, Sendable {
    case realtime, oneHour, sixHour, oneDay, oneWeek, oneMonth, all
    public static let historicalRanges: [Self] = [.all, .oneHour, .oneDay, .oneWeek, .oneMonth]
    public var title: String {
        switch self {
        case .realtime: "Realtime"
        case .oneHour: "1H"
        case .sixHour: "6H"
        case .oneDay: "1D"
        case .oneWeek: "1W"
        case .oneMonth: "1M"
        case .all: "All"
        }
    }
    public var duration: TimeInterval {
        switch self {
        case .realtime: 60
        case .oneHour: 3600
        case .sixHour: 6 * 3600
        case .oneDay: 86400
        case .oneWeek: 604800
        case .oneMonth: 30 * 86_400
        case .all: .infinity
        }
    }
}
