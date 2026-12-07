import Foundation

/// The header occupies a fixed overlay. Scrolling changes presentation only.
enum EventDetailHeaderLayout {
    static let compactHeight = 52.0
    static let transitionDistance = 40.0

    static func progress(headerBottom: Double) -> Double {
        guard headerBottom.isFinite else { return 0 }
        let fraction = min(1, max(0, -headerBottom / transitionDistance))
        return fraction * fraction * (3 - 2 * fraction)
    }

    static func revealedHeight(headerBottom: Double, height: Double = compactHeight) -> Double {
        height * progress(headerBottom: headerBottom)
    }

    static func contentTranslation(headerBottom: Double) -> Double {
        -8 * (1 - progress(headerBottom: headerBottom))
    }
}
