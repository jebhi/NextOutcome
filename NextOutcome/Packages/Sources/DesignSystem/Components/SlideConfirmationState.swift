import Foundation

/// State used by the actual slide control, including its interruptible return motion.
public struct SlideConfirmationState: Equatable {
    public private(set) var offset: CGFloat = 0
    public private(set) var dragOrigin: CGFloat?
    public private(set) var returnOrigin: CGFloat = 0
    public private(set) var returnStarted: Date?
    public private(set) var committed = false
    private var nearEnd = false
    public enum Feedback: Equatable { case heavy, doubleTap }
    public init() {}

    public mutating func drag(translation: CGFloat, travel: CGFloat, enabled: Bool, busy: Bool, at date: Date,
                              feedback: (Feedback) -> Void = { _ in }) {
        guard enabled, !busy, !committed else { return }
        if dragOrigin == nil {
            nearEnd = false
            dragOrigin = presentationOffset(at: date)
            returnStarted = nil
        }
        offset = min(max(0, travel), max(0, (dragOrigin ?? 0) + translation))
        guard travel > 0 else { return }
        let nearEdge = max(0, travel - 12)
        if !nearEnd, offset >= nearEdge {
            nearEnd = true
            feedback(.heavy)
        } else if nearEnd, nearEdge - offset >= 6 {
            nearEnd = false
            feedback(.doubleTap)
        }
    }

    public mutating func end(travel: CGFloat, enabled: Bool, busy: Bool, reduceMotion: Bool, at date: Date,
                             feedback: (Feedback) -> Void = { _ in }) -> Bool {
        guard dragOrigin != nil else { return false }
        dragOrigin = nil
        if travel > 0, offset >= max(0, travel - 2), enabled, !busy, !committed {
            if !nearEnd { feedback(.heavy) }
            committed = true; returnStarted = nil
            return true
        }
        cancel(reduceMotion: reduceMotion, at: date)
        return false
    }

    public mutating func confirmAccessibly(enabled: Bool, busy: Bool) -> Bool {
        guard enabled, !busy, !committed else { return false }
        committed = true; dragOrigin = nil; returnStarted = nil
        return true
    }

    public mutating func cancel(reduceMotion: Bool, at date: Date) {
        nearEnd = false
        dragOrigin = nil
        if reduceMotion { offset = 0; returnStarted = nil }
        else {
            returnOrigin = presentationOffset(at: date)
            offset = 0; returnStarted = date
        }
    }

    public mutating func reset(reduceMotion: Bool, at date: Date) {
        committed = false
        cancel(reduceMotion: reduceMotion, at: date)
    }

    public func presentationOffset(at date: Date) -> CGFloat {
        guard let started = returnStarted else { return offset }
        let time = max(0, date.timeIntervalSince(started))
        return returnOrigin * CGFloat((1 + 20 * time) * exp(-20 * time))
    }

    public mutating func finishReturn(started: Date) {
        guard returnStarted == started else { return }
        returnStarted = nil; offset = 0
    }
}
