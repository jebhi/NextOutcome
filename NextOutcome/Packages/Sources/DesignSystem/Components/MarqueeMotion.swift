import Foundation

/// Back-and-forth overflow motion. The distance/speed/pause relationship is
/// supported by the marquee builder at 0x10163c6cc in the local motion report.
/// Its original screen consumers and fade keyframe mapping remain unverified.
public struct MarqueeMotion: Equatable, Sendable {
    public let distance: Double
    public let duration: Double
    public let keyTimes: [Double]
    public var offsets: [Double] { [0, 0, -distance, -distance, 0] }

    public init?(contentWidth: Double, viewportWidth: Double) {
        guard contentWidth.isFinite, viewportWidth.isFinite,
              viewportWidth > 0, contentWidth > viewportWidth else { return nil }
        distance = contentWidth - viewportWidth
        let travel = distance / 30
        let pause = 1.5
        duration = 2 * (travel + pause)
        keyTimes = [0, pause / duration, (pause + travel) / duration,
                    (2 * pause + travel) / duration, 1]
    }
}
