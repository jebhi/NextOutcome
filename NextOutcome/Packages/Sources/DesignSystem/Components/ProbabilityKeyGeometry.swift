import Foundation

/// Shape only, taken from the existing sports probability key. Color stays with the caller.
public enum ProbabilityKeyGeometry {
    public enum Layout: Sendable, Equatable {
        case compact
        case trade

        public var minimumHeight: Double { self == .trade ? 48 : ProbabilityKeyGeometry.minimumHeight }
        public var cornerRadius: Double { self == .trade ? 16 : ProbabilityKeyGeometry.cornerRadius }
        public var lip: Double { self == .trade ? 4 : ProbabilityKeyGeometry.lip }
    }
    public static let cornerRadius: Double = 11
    public static let minimumWidth: Double = 74
    public static let minimumHeight: Double = 36
    public static let multiplierWidth: Double = 64
    public static let horizontalInset: Double = 6
    public static let lip: Double = 3
    public static let borderWidth: Double = 1
    public static let quoteSpacing: Double = 8
    public static let pressTravel: Double = 1.5

    public static func scale(for pointSize: Double) -> Double {
        pointSize.isFinite && pointSize > 0 ? pointSize / 16 : 1
    }
}
