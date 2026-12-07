import Foundation

/// Per-update recurrence recovered for the capsule travel, independent of frame time.
struct CapsuleSegmentMotion: Sendable {
    private(set) var progress = 1.0

    mutating func restart() { progress = 0 }

    /// Returns true only when the strict commit threshold has been crossed.
    mutating func advance() -> Bool {
        let gap = 1 - progress
        progress += gap * (gap < 0.12 ? 0.5 : 0.2)
        if progress > 0.99 {
            progress = 1
            return true
        }
        return false
    }
}
