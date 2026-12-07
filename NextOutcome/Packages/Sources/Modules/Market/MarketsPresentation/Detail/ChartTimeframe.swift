import SwiftUI
import OrderbookDomain
import DesignSystem

/// User-facing chart timeframe pills, mapped to the domain price-history interval.
public enum ChartTimeframe: String, CaseIterable {
    case h1, h6, d1, w1, m1, max

    /// The short pill label (e.g. "1H").
    public var title: String {
        switch self {
        case .h1: return "1H"
        case .h6: return "6H"
        case .d1: return "1D"
        case .w1: return "1W"
        case .m1: return "1M"
        case .max: return "ALL"
        }
    }

    /// The domain price-history interval this timeframe maps to.
    public var interval: PriceHistoryInterval {
        switch self {
        case .h1: return .oneHour
        case .h6: return .sixHour
        case .d1: return .oneDay
        case .w1: return .oneWeek
        case .m1: return .oneMonth
        case .max: return .max
        }
    }
}

/// Uses the shared checkbox dropdown for choosing the chart timeframe.
public struct TimeframePicker: View {
    /// The currently-selected timeframe (two-way bound).
    @Binding private var selected: ChartTimeframe
    /// Creates the picker.
    /// - Parameter selected: A binding to the selected timeframe.
    public init(selected: Binding<ChartTimeframe>) { self._selected = selected }

    public var body: some View {
        FilterDropdown("Time range", options: ChartTimeframe.allCases.map { .init(id: $0, title: $0.title) },
                       selected: [selected]) { selected = $0 }
    }
}
