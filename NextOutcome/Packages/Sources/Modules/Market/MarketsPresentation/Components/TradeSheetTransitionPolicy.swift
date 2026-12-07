import Foundation

enum TradeSheetTransitionPolicy {
    static let presentationDuration = 0.4
    static let dismissalDuration = 0.15
    static let finishDuration = 0.25
    static let cancelDuration = 0.35
    static let cancelDamping = 0.88

    static func canBegin(velocityX: Double, velocityY: Double, scrollOffsets: [Double]) -> Bool {
        velocityX.isFinite && velocityY.isFinite && velocityY > 0 && abs(velocityX) < velocityY
            && scrollOffsets.allSatisfy { $0.isFinite && $0 <= 1 }
    }

    static func progress(translation: Double, height: Double) -> Double {
        guard translation.isFinite, height.isFinite, height > 0 else { return 0 }
        return min(1, max(0, translation) / height)
    }

    static func shouldFinish(translation: Double, height: Double, velocity: Double, cancelled: Bool) -> Bool {
        guard !cancelled, translation.isFinite, velocity.isFinite else { return false }
        return (height > 0 && max(0, translation) / height > 0.3) || velocity > 800
    }

    static func springVelocity(translation: Double, height: Double, velocity: Double, finishing: Bool) -> Double {
        let distance = finishing ? height - max(0, translation) : max(0, translation)
        guard distance > 0, distance.isFinite, velocity.isFinite else { return 0 }
        return min(15, finishing ? velocity / distance : abs(velocity / distance))
    }

    // Original pool 0x10593db08 stores 0.06999999999999995, not the rounded 0.07 literal.
    static let backdropScaleDelta = Double(bitPattern: 0x3fb1eb851eb851e8)
    static let backdropMinimumScale = 0.93

    struct CornerRadii: Equatable {
        let topLeft: Double
        let topRight: Double
        let bottomLeft: Double
        let bottomRight: Double

        static let zero = Self(topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0)

        var isZero: Bool { topLeft == 0 && topRight == 0 && bottomLeft == 0 && bottomRight == 0 }

        func scaled(by fraction: Double) -> Self {
            .init(topLeft: topLeft * fraction, topRight: topRight * fraction,
                  bottomLeft: bottomLeft * fraction, bottomRight: bottomRight * fraction)
        }
    }

    struct BackdropGeometry: Equatable {
        let scale: Double
        let translationY: Double
        let corners: CornerRadii
    }

    /// The caller bounds gesture progress. The recovered rendering helper does not clamp it again.
    static func backdropGeometry(dismissalProgress: Double, presentingHeight: Double,
                                 corners: CornerRadii) -> BackdropGeometry {
        let offset = presentingHeight * backdropScaleDelta * 0.25
        return .init(scale: backdropMinimumScale + backdropScaleDelta * dismissalProgress,
                     translationY: offset - dismissalProgress * offset,
                     corners: corners.scaled(by: 1 - dismissalProgress))
    }
}

struct TradeSheetPresentationState<ID: Hashable> {
    enum Phase: Equatable { case idle, presenting, shown, dismissing }
    private(set) var phase = Phase.idle
    private(set) var requestedID: ID?
    private(set) var presentedID: ID?
    private var generation: UInt = 0
    private var presentedGeneration: UInt = 0

    var needsDismissal: Bool { presentedID != requestedID || presentedGeneration != generation }

    mutating func request(_ id: ID?) {
        guard requestedID != id else { return }
        requestedID = id
        generation &+= 1
    }

    mutating func beginPresentation() -> ID? {
        guard phase == .idle, let requestedID else { return nil }
        presentedID = requestedID
        presentedGeneration = generation
        phase = .presenting
        return requestedID
    }

    mutating func didPresent(_ completed: Bool) {
        guard phase == .presenting else { return }
        phase = completed ? .shown : .idle
        if !completed { presentedID = nil }
    }

    mutating func willDismiss() {
        guard phase == .shown else { return }
        phase = .dismissing
    }

    /// Returns whether the completed session still owns the caller's selection.
    mutating func didDismiss(_ completed: Bool) -> Bool {
        guard phase == .dismissing else { return false }
        guard completed else {
            phase = .shown
            return false
        }
        let clearsSelection = generation == presentedGeneration
        if clearsSelection { request(nil) }
        presentedID = nil
        phase = .idle
        return clearsSelection
    }
}
