import SwiftUI
import Charts

/// One labeled, colored price line. `points` are 0…1 fractions.
///
/// Used to describe a single outcome's price history when charting a
/// multi-outcome market (e.g. a World Cup market with several competing teams),
/// where each outcome gets its own colored line with a label in the legend.
public struct PriceSeries: Identifiable, Sendable {
    /// A stable identifier for this series (e.g. the outcome's token ID).
    public let id: String
    /// The label shown in the chart legend for this series, e.g. a team name.
    public let label: String
    /// The line/legend-dot color for this series.
    public let color: Color
    /// The price history points to plot, each with a price as a 0…1 fraction
    /// (i.e. implied probability).
    public let points: [PricePoint]
    public let iconURL: URL?
    /// Creates a price series.
    /// - Parameters:
    ///   - id: A stable identifier for the series.
    ///   - label: The legend label.
    ///   - color: The line/legend color.
    ///   - points: The price history to plot.
    public init(id: String, label: String, color: Color, points: [PricePoint], iconURL: URL? = nil) {
        self.id = id
        self.label = label
        self.color = color
        self.points = points
        self.iconURL = iconURL
    }
}

/// Multi-outcome line chart with a legend (colored dot + label + latest %). No area fill.
///
/// Used on multi-outcome market/event pages (e.g. "who will win the World Cup") to
/// show several outcomes' price histories overlaid on one chart, each with its
/// own color, plus a legend listing each outcome's current price.
public struct MultiSeriesChart: View {
    /// The set of price series to plot, one per outcome.
    private let series: [PriceSeries]
    @State private var selectedTime: Date?
    /// Creates the chart.
    /// - Parameter series: The outcome price series to display.
    public init(series: [PriceSeries]) { self.series = series }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            legend
            Chart {
                ForEach(series) { s in
                    ForEach(s.points) { p in
                        LineMark(x: .value("Date", p.date), y: .value("Probability", p.price),
                                 series: .value("Outcome", s.id))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(s.color)
                    }
                    if let point = readout(for: s) {
                        PointMark(x: .value("Date", point.date), y: .value("Probability", point.price))
                            .foregroundStyle(s.color)
                            .symbolSize(32)
                    }
                }
                if let selectedTime {
                    RuleMark(x: .value("Selected time", selectedTime))
                        .foregroundStyle(DSColor.textSecondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartLegend(.hidden)
            .chartYScale(domain: yDomain)
            .chartTimeScrubbing($selectedTime)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisValueLabel()
                        .foregroundStyle(DSColor.textSecondary)
                        .font(DSFont.caption2)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                        .foregroundStyle(DSColor.separator)
                    AxisValueLabel {
                        if let probability = value.as(Double.self) {
                            Text(verbatim: PredictionProbabilityQuote(probability).percentText)
                                .foregroundStyle(DSColor.textSecondary)
                                .font(DSFont.caption2)
                        }
                    }
                }
            }
            .onChange(of: series.map { $0.points.first?.date }) { _, _ in selectedTime = nil }
        }
    }

    /// Y range scaled to the data (lowest→highest across every series) with ~10%
    /// headroom, clamped to 0…1 — so lines fill the chart instead of hugging the
    /// bottom of a fixed 0…1 axis.
    private var yDomain: ClosedRange<Double> {
        let prices = series.flatMap { $0.points.map(\.price) }
        guard let minP = prices.min(), let maxP = prices.max() else { return 0...1 }
        guard maxP > minP else {
            // Flat data: center a small window around the single value.
            let lower = Swift.max(0, minP - 0.05)
            let upper = Swift.min(1, maxP + 0.05)
            return lower...Swift.max(upper, lower + 0.01)
        }
        let pad = Swift.max((maxP - minP) * 0.1, 0.01)
        return Swift.max(0, minP - pad)...Swift.min(1, maxP + pad)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: "chart.xyaxis.line")
                    .accessibilityHidden(true)
                if let selectedTime {
                    Text(selectedTime, format: .dateTime.month().day().hour().minute().second())
                    Spacer()
                    Button("Latest") { self.selectedTime = nil }
                        .buttonStyle(.borderless)
                } else {
                    Text("Probability")
                }
            }
            .font(.caption)
            .foregroundStyle(DSColor.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(series) { line in
                        HStack(spacing: 4) {
                            if let url = line.iconURL {
                                CachedRemoteImage(url: url, maxPointSize: 15) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: { Color.clear }
                                .frame(width: 15, height: 15)
                                .clipShape(Circle())
                            }
                            Circle().fill(line.color).frame(width: 6, height: 6)
                            Text(LocalizedStringKey(line.label)).foregroundStyle(DSColor.textSecondary)
                            if let point = readout(for: line) {
                                Text(verbatim: PredictionProbabilityQuote(point.price).percentText)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(DSColor.textPrimary)
                            }
                        }
                        .font(.caption)
                        .lineLimit(1)
                        .monospacedDigit()
                    }
                }
            }
        }
    }

    private func readout(for line: PriceSeries) -> PricePoint? {
        guard let selectedTime else { return line.points.last }
        return line.points.min { abs($0.date.timeIntervalSince(selectedTime)) < abs($1.date.timeIntervalSince(selectedTime)) }
    }
}
