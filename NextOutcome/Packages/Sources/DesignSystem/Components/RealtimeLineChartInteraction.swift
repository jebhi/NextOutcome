import Foundation

extension RealtimeChartWindow {
    func preservesInspection(with next: RealtimeChartWindow) -> Bool {
        // Fixed bounds follow new history and quotes. The caller's context ID
        // identifies an explicit market or selected range change.
        if case .fixed = self, case .fixed = next { return true }
        return self == next
    }
}

/// A temporary gesture owner must restore original flags, not blindly enable them.
/// Capture every flag BEFORE disabling any (scrollEnabled can itself change the pan).
/// The UIKit renderer uses this same lease on release, cancel, reset and dismantle.
public final class RealtimeChartGestureLease {
    public struct Flag {
        public var read: () -> Bool
        public var write: (Bool) -> Void
        public init(read: @escaping () -> Bool, write: @escaping (Bool) -> Void) {
            self.read = read; self.write = write
        }
    }
    private var captured: [(flag: Flag, original: Bool)] = []
    public var isAcquired: Bool { !captured.isEmpty }
    public init() {}
    public func acquire(_ flags: [Flag]) {
        guard captured.isEmpty else { return }
        captured = flags.map { ($0, $0.read()) }
        for item in captured {
            // Changing a native pan can synchronously cancel its owner and restore this lease.
            guard isAcquired else { break }
            item.flag.write(false)
        }
    }
    public func restore() {
        let previous = captured; captured.removeAll()
        for item in previous { item.flag.write(item.original) }
    }
}

/// Deterministic recognition policy used by the native recognizer's timer/move events.
public struct RealtimeChartScrubIntent: Sendable {
    public enum Phase: Equatable, Sendable { case pending, inspecting, scrolling }
    public static let holdDuration: TimeInterval = 0.12
    public private(set) var phase: Phase = .pending
    private var start: TimeInterval
    private var stayedWithinHoldTolerance = true
    public init(at monotonicTime: TimeInterval) { start = monotonicTime }
    @discardableResult public mutating func update(horizontal: Double, vertical: Double,
                                                   at monotonicTime: TimeInterval,
                                                   parentIsScrolling: Bool = false) -> Phase {
        guard phase == .pending else { return phase }
        let dx = abs(horizontal), dy = abs(vertical)
        // A slow drag can still be below the pan threshold when the timer fires.
        // Only finger jitter may qualify as a stationary press.
        stayedWithinHoldTolerance = stayedWithinHoldTolerance && max(dx, dy) <= 2
        if parentIsScrolling || (dy > 6 && dy > 1.1 * dx) { phase = .scrolling }
        else if dx > 15 && dx > 1.1 * dy { phase = .inspecting }
        else if stayedWithinHoldTolerance && monotonicTime - start >= Self.holdDuration { phase = .inspecting }
        return phase
    }

    public func inspectionFraction(at location: CGPoint, in plot: CGRect) -> Double? {
        guard phase == .inspecting, location.x.isFinite, plot.minX.isFinite,
              plot.width.isFinite, plot.width > 0 else { return nil }
        // Once inspection owns the touch, leaving any edge keeps the cursor at
        // the nearest horizontal boundary until release or cancellation.
        return Double(min(1, max(0, (location.x - plot.minX) / plot.width)))
    }
}
