import SwiftUI

/// The requested multi-outcome palette: 0% red, 100% green, with a direct red-green blend.
public enum ProbabilityColor {
    public static func color(_ probability: Double) -> Color {
        let p = probability.isFinite ? min(1, max(0, probability)) : 0.5
        let low = (0.96, 0.32, 0.37), high = (0.16, 0.79, 0.55)
        return Color(red: low.0 + (high.0 - low.0) * p,
                     green: low.1 + (high.1 - low.1) * p,
                     blue: low.2 + (high.2 - low.2) * p)
    }
}
