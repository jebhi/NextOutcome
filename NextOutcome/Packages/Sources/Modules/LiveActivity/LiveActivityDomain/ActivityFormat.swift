import Foundation

/// Display text for activity numbers. The extension does not link DesignSystem, so the
/// probability and asset-price rules below mirror `PredictionProbabilityQuote.percentText`
/// and `GlyphNumberFormat.assetPrice`; change them together.
public enum ActivityFormat {
    public enum Trend: String, Sendable { case up, down, flat }

    /// Whole percent with the app's endpoint guards: exact 0/1 stay "0%"/"100%",
    /// (0, 1%) reads "1%" and (99%, 1) reads "99%". Missing or invalid input is "—".
    public static func percent(_ probability: Double?) -> String {
        guard let number = percentNumber(probability) else { return "—" }
        return number + "%"
    }

    /// The same value without the percent sign, for the minimal presentation.
    public static func percentNumber(_ probability: Double?) -> String? {
        guard let probability, probability.isFinite, (0...1).contains(probability) else { return nil }
        if probability == 0 { return "0" }
        if probability == 1 { return "100" }
        let percent = probability * 100
        if percent < 1 { return "1" }
        if percent > 99 { return "99" }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: percent)) ?? "—"
    }

    /// Change in whole percentage points since `baseline`; nil when either side is missing.
    public static func pointChange(current: Double?, baseline: Double?) -> (text: String, trend: Trend)? {
        guard let current, let baseline, current.isFinite, baseline.isFinite else { return nil }
        let points = Int(((current - baseline) * 100).rounded())
        if points == 0 { return ("0", .flat) }
        return (String(abs(points)), points > 0 ? .up : .down)
    }

    /// "$97,412.50"; small prices keep more digits, matching the app's asset-price format.
    public static func assetPrice(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        let magnitude = abs(value)
        let digits = magnitude >= 10 ? 2 : magnitude >= 1 ? 4 : magnitude >= 0.001 ? 6 : 8
        return "$" + value.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
    }

    /// Signed USD price delta scaled to the asset's precision (e.g. "−$9.88", "+$0.00035").
    public static func signedAssetDelta(_ value: Double?, reference: Double? = nil) -> String {
        guard let value, value.isFinite else { return "—" }
        let scale = max(abs(reference ?? 0), abs(value))
        let digits = scale >= 10 ? 2 : scale >= 1 ? 4 : scale >= 0.001 ? 5 : 7
        let threshold = pow(10.0, -Double(digits)) * 0.5
        if abs(value) < threshold {
            return "$" + (0.0).formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
        }
        let magnitude = abs(value).formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
        return (value > 0 ? "+$" : "−$") + magnitude
    }

    /// Signed USD difference such as "+$75.60" or "−$3.10".
    public static func signedUSD(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        let magnitude = abs(value).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US")))
        if magnitude == "0.00" { return "$0.00" }
        return (value > 0 ? "+$" : "−$") + magnitude
    }
}
