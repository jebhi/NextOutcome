#if canImport(UIKit)
import Foundation
import UIKit

/// Guide geometry of the rolling five-minute USD chart, measured in points from the
/// Dec 1 light-mode reference recording (1206 px wide, 3x). Colours are DSColor tokens.
enum SpotChartGuideStyle {
    /// The off-axis target rule sits inside the plot edge; ticks may still fade in above it.
    static let targetInset: CGFloat = 22
    /// Centre of the TARGET label, measured from the rule toward the plot.
    static let targetLabelOffset: CGFloat = 13
    /// 2 pt dash + 1 pt round caps (~7-8 px core) on an 8 pt (24 px) stride.
    static let targetDash: [NSNumber] = [2, 6]
    static let targetLineWidth: CGFloat = 1
    static let targetFont = UIFont.systemFont(ofSize: 12, weight: .bold, width: .condensed)
    static let targetChevron = UIImage.SymbolConfiguration(pointSize: 9, weight: .heavy)
    /// Two device rows at 3x.
    static let gridLineWidth: CGFloat = 2.0 / 3.0
    /// Left trade-flurry column stays clear; grid rules ramp to full strength after it.
    static let gridFadeClearWidth: CGFloat = 105
    static let gridFadeFullWidth: CGFloat = 180
    /// Tick labels and their rules fade linearly within this distance of the plot edges.
    static let tickEdgeFade: CGFloat = 32
    /// Tick labels are right-aligned this far from the chart's trailing edge.
    static let tickTrailingInset: CGFloat = 22
    static let tickFont = UIFont.systemFont(ofSize: 12, weight: .semibold)
    /// The trace fades to clear across this leading width.
    static let traceFadeWidth: CGFloat = 33
    static let endpointDiameter: CGFloat = 8
}
#endif
