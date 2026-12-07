import Foundation

/// Release commits one refresh. The glyph exits only after its awaited action finishes.
public struct RootRefreshState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case idle, pulling, armed, refreshing, finishing }
    public static let threshold: Double = 72
    public private(set) var phase: Phase = .idle
    public private(set) var pullDistance: Double = 0
    let armedDistance: Double
    private let pullingDistance: Double

    public init() { self.init(armedDistance: Self.threshold, pullingDistance: 0) }
    init(armedDistance: Double, pullingDistance: Double) {
        self.armedDistance = armedDistance
        self.pullingDistance = pullingDistance
    }
    public mutating func pull(_ distance: Double) {
        guard phase != .refreshing, phase != .finishing, distance.isFinite else { return }
        pullDistance = max(0, distance)
        phase = pullDistance >= armedDistance ? .armed : (pullDistance > pullingDistance ? .pulling : .idle)
    }
    @discardableResult
    public mutating func release() -> Bool {
        guard phase != .refreshing, phase != .finishing else { return false }
        guard phase == .armed else { reset(); return false }
        phase = .refreshing
        return true
    }
    @discardableResult
    public mutating func start() -> Bool {
        guard phase != .refreshing, phase != .finishing else { return false }
        phase = .refreshing
        return true
    }
    public mutating func complete() {
        guard phase == .refreshing else { return }
        phase = .finishing
    }
    /// Hiding the viewport cancels an uncommitted pull but preserves a running request.
    public mutating func suspend() {
        guard phase != .refreshing, phase != .finishing else { return }
        reset()
    }
    /// Only an active request needs a completion notification when it resets.
    @discardableResult
    public mutating func reset() -> Bool {
        let completedRequest = phase == .refreshing || phase == .finishing
        phase = .idle
        pullDistance = 0
        return completedRequest
    }
}

/// Selects a transparent reference frame from real scroll displacement or the refresh clock.
public struct RootRefreshMotion: Equatable, Sendable {
    static let pixelsPerPoint = 180.0 / 64.0
    static let firstFrame = 48
    static let lastFrame = 296
    static let releaseFrame = 227
    static let firstInkFrame = 234
    static let lastTrailFrame = 244
    static let formedFrame = 276
    static let exitFrame = 284
    static let formationDuration = Double(formedFrame - releaseFrame) / 60
    static let minimumDisplayDuration = Double(exitFrame - releaseFrame) / 60
    static let exitDuration = Double(lastFrame - exitFrame) / 60
    // First-card displacement at 60 Hz from the first exit frame through rest.
    private static let exitGapPixels: [Double] = [180, 170, 152, 130, 108, 88, 70, 54, 42, 32, 22, 16, 12, 8, 4, 2, 2, 0]
    static func heldGap(finishingElapsed: Double?, reduceMotion: Bool) -> Double {
        guard let elapsed = finishingElapsed else { return exitGapPixels[0] / pixelsPerPoint }
        guard !reduceMotion, elapsed.isFinite else { return 0 }
        let last = exitGapPixels.count - 1
        let position = min(Double(last), max(0, elapsed * 60))
        let index = Int(position)
        let next = exitGapPixels[min(index + 1, last)]
        return (exitGapPixels[index] + (next - exitGapPixels[index]) * (position - Double(index))) / pixelsPerPoint
    }
    static let releaseFrames = releaseFrame...formedFrame
    // Discrete keyframes each occupy an interval. The last interval holds the finished mark.
    static let releaseKeyTimes = releaseFrames.map { Double($0 - releaseFrame) / Double(exitFrame - releaseFrame) } + [1]

    static func tile(for frame: Int, reduceMotion: Bool) -> Int {
        if reduceMotion, (releaseFrame...lastTrailFrame).contains(frame) {
            let firstReducedTile = ((lastFrame - firstFrame) / 16 + 1) * 16
            return firstReducedTile + max(0, frame - firstInkFrame + 1)
        }
        return frame - firstFrame
    }

    // Displacement of the first feed card in the recording, every other frame.
    // Beyond 402 px the card leaves the crop. Continue its last slope until the arrow stops growing.
    private static let revealPixels: [Double] = [
        48, 62, 76, 90, 108, 128, 146, 162, 178, 190, 194, 202, 212, 224,
        236, 248, 256, 264, 268, 272, 274, 278, 282, 286, 290, 294, 300,
        304, 308, 314, 320, 326, 334, 342, 350, 360, 368, 374, 382, 388,
        394, 402, 409, 416, 423, 430, 437, 444, 451
    ]
    static let overpullDistance = 451 / pixelsPerPoint
    let frame: Int
    let pulsesLogo: Bool

    init(pullDistance: Double, elapsed: Double?, finishingElapsed: Double?,
         reduceMotion: Bool, overpullElapsed: Double = 0,
         armedDistance: Double = RootRefreshState.threshold,
         shakeDistance: Double = RootRefreshMotion.overpullDistance) {
        let distance = pullDistance.isFinite ? max(0, pullDistance) : 0
        let pixels = distance * Self.pixelsPerPoint
        pulsesLogo = !reduceMotion && finishingElapsed == nil
            && (elapsed ?? 0) >= Self.minimumDisplayDuration

        if let finishingElapsed {
            frame = reduceMotion ? Self.lastFrame : Self.exitFrame + Self.frames(finishingElapsed, limit: Self.lastFrame - Self.exitFrame)
        } else if let elapsed {
            frame = Self.releaseFrame + Self.frames(elapsed, limit: Self.formedFrame - Self.releaseFrame)
        } else if pixels <= Self.revealPixels[0] {
            frame = Self.firstFrame
        } else if reduceMotion {
            frame = distance >= armedDistance ? 80 : 66
        } else if distance >= shakeDistance {
            let loop = 83
            let phase = overpullElapsed.isFinite ? max(0, overpullElapsed).truncatingRemainder(dividingBy: Double(loop) / 60) : 0
            frame = 144 + min(loop - 1, Int(phase * 60 + 0.000001))
        } else {
            let upper = Self.revealPixels.firstIndex(where: { $0 >= pixels })!
            let lower = Self.revealPixels[upper - 1]
            let portion = (pixels - lower) / (Self.revealPixels[upper] - lower)
            frame = Self.firstFrame + 2 * (upper - 1) + Int((2 * portion).rounded())
        }
    }

    private static func frames(_ elapsed: Double, limit: Int) -> Int {
        guard elapsed.isFinite else { return limit }
        return Int(min(Double(limit), max(0, elapsed * 60 + 0.000001)))
    }
}
