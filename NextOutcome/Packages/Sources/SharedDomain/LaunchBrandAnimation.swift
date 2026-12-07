import Foundation

/// Layout is decoded from polyapp SplashViewController (0x1037cf914).
/// Timing is matched to the supplied video, not claimed as recovered native easing.
public struct LaunchBrandAnimation: Equatable, Sendable {
    public struct Frame: Equatable, Sendable {
        public let iconOffset: Double
        public let wordmarkOffset: Double
        public let wordmarkAlpha: Double
        public let iconScale: Double
        public let iconAlpha: Double
        public let blueAlpha: Double
        public let coverAlpha: Double
        public let introComplete: Bool
        public let exitComplete: Bool
    }
    public static let iconSize: Double = 38
    public static let wordmarkWidth: Double = 146
    public static let wordmarkHeight: Double = 26
    public static let wordmarkVerticalOffset: Double = 2.5
    public static let spacing: Double = 8
    public static let collapseDelay: Double = 0.06
    public static let collapseDuration: Double = 0.36
    public static let wordmarkFadeDuration: Double = 0.15
    public static let colorExitDuration: Double = 0.14
    public static let coverExitDuration: Double = 0.12

    private var clock = LaunchActiveClock()
    private var exitStart: Double?
    public init() {}

    public mutating func sample(at timestamp: Double, isActive: Bool) {
        clock.sample(at: timestamp, isActive: isActive)
    }
    public mutating func beginExit() {
        if exitStart == nil { exitStart = clock.seconds }
    }
    public var isExiting: Bool { exitStart != nil }

    public func frame(reduceMotion: Bool = false) -> Frame {
        let elapsed = max(0, clock.seconds - Self.collapseDelay)
        let position = reduceMotion ? 1 : Self.ease(elapsed / Self.collapseDuration)
        let words = reduceMotion ? 0 : 1 - Self.ease(elapsed / Self.wordmarkFadeDuration)
        let complete = reduceMotion || elapsed >= Self.collapseDuration
        guard let exitStart else {
            return Frame(iconOffset: -77 * (1 - position), wordmarkOffset: -50 - 63 * position,
                         wordmarkAlpha: words, iconScale: 1, iconAlpha: 1, blueAlpha: 1, coverAlpha: 1,
                         introComplete: complete, exitComplete: false)
        }
        let exit = max(0, clock.seconds - exitStart)
        let color = reduceMotion ? 1 : Self.ease(exit / Self.colorExitDuration)
        let cover = reduceMotion ? 1 : Self.ease((exit - Self.colorExitDuration) / Self.coverExitDuration)
        return Frame(iconOffset: -77 * (1 - position), wordmarkOffset: -50 - 63 * position,
                     wordmarkAlpha: words * (1 - color), iconScale: 1 + 0.35 * color,
                     iconAlpha: 1 - color, blueAlpha: 1 - color, coverAlpha: 1 - cover,
                     introComplete: complete, exitComplete: reduceMotion || exit >= Self.colorExitDuration + Self.coverExitDuration)
    }

    private static func ease(_ progress: Double) -> Double {
        let p = min(1, max(0, progress))
        return 1 - pow(1 - p, 3)
    }
}
