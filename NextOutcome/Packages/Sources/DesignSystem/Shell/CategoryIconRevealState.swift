import Foundation

/// Committed category identity, not catalogue revisions, owns the temporary icon.
public struct CategoryIconRevealState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case hidden, revealed, hiding }
    // Main's hold/hide lifetime is unknown. These are deliberately project tuning.
    // The separately recovered capsule .1 delay/.32 spring/.7 damping/.2 velocity
    // does not establish Main icon lifetime and is not reused as if it did.
    public static let holdDuration: TimeInterval = 0.6
    public static let hideDuration: TimeInterval = 0.18
    public static let revealDuration: TimeInterval = 0.18
    // Native CUITabSectionBar label active/inactive transition (0x1016ef91c).
    public static let labelDuration: TimeInterval = 0.3
    public static let iconSize: Double = 20 // 0x1016eee9c

    public private(set) var committedID: String
    public private(set) var iconID: String?
    public private(set) var phase: Phase = .hidden
    public private(set) var generation: UInt64 = 0

    public init(committedID: String) { self.committedID = committedID }

    @discardableResult
    public mutating func commit(_ id: String) -> Bool {
        guard !id.isEmpty, id != committedID else { return false }
        generation &+= 1
        committedID = id
        iconID = id
        phase = .revealed
        return true
    }

    @discardableResult
    public mutating func beginHide(generation token: UInt64) -> Bool {
        guard token == generation, phase == .revealed else { return false }
        phase = .hiding
        return true
    }

    @discardableResult
    public mutating func finishHide(generation token: UInt64) -> Bool {
        guard token == generation, phase == .hiding else { return false }
        phase = .hidden
        iconID = nil
        return true
    }

    public mutating func cancel() {
        generation &+= 1
        iconID = nil
        phase = .hidden
    }

    /// Native icon scale follows reveal progress; zero-progress icons occupy no label width.
    public static func iconScale(activeProgress: Double) -> Double {
        0.5 + 0.5 * min(1, max(0, activeProgress))
    }
}
