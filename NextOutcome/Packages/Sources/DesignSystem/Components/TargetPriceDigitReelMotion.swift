import Foundation

/// Recovered DigitReel geometry and motion from the construction/motion evidence.
struct TargetPriceDigitReelMotion: Equatable, Sendable {
    static let tileCount = 40
    static let pointsPerSecond = 700.0
    static let settleDuration = 0.4
    static let settleKeyTimes = [0.0, 0.82, 1.0]
    static let stagger = 0.05

    let digitHeight: Double
    let tileSpacing: Double

    init(digitHeight: Double) {
        precondition(digitHeight.isFinite && digitHeight > 0)
        self.digitHeight = digitHeight
        tileSpacing = (0.3 * digitHeight).rounded(.toNearestOrAwayFromZero)
    }

    var pitch: Double { digitHeight + tileSpacing }
    var spinDistance: Double { 10 * pitch }
    var spinDuration: Double { spinDistance / Self.pointsPerSecond }
    var overshoot: Double { 0.5 * min(tileSpacing, 0.28 * digitHeight) }

    static func digit(_ value: Int) -> Int {
        let remainder = value % 10
        return remainder < 0 ? remainder + 10 : remainder
    }

    func restingPosition(for value: Int) -> Double {
        let digit = Self.digit(value)
        return Double(digit == 0 ? -30 : -20 - digit) * pitch
    }

    func settlePositions(for value: Int, from position: Double) -> [Double] {
        let base = restingPosition(for: value)
        let minimum = position + 0.5 * pitch
        let turns = max(0, ceil((minimum - base) / spinDistance))
        let destination = base + turns * spinDistance
        return [position, destination + overshoot, destination]
    }

    /// Project interruption policy. Equivalent ten-row shifts keep a restarted
    /// spin inside the finite strip while preserving its visible digit and phase.
    func rebasedPosition(_ position: Double) -> Double {
        let remainder = (position + 30 * pitch).truncatingRemainder(dividingBy: spinDistance)
        return -30 * pitch + (remainder < 0 ? remainder + spinDistance : remainder)
    }

    static func preparationDelay(bundleCount: Int) -> Double {
        Double(max(bundleCount, 2) - 1) * stagger
    }
}

/// Slot matching is project policy. Integer places survive carries and fractions
/// retain their decimal place. The original outer matching is only partly known.
struct TargetPriceSlot: Equatable, Sendable {
    let id: String
    let glyph: String
    var digit: Int? { Int(glyph) }

    static func parse(_ text: String) -> [Self] {
        let glyphs = text.map(String.init)
        let point = glyphs.firstIndex(of: ".") ?? glyphs.count
        let integerCount = glyphs[..<point].filter { Int($0) != nil }.count
        var integer = 0
        var fraction = 0
        var literals: [String: Int] = [:]
        return glyphs.enumerated().map { index, glyph in
            let id: String
            if Int(glyph) != nil {
                if index < point {
                    id = "integer:\(integerCount - integer - 1)"
                    integer += 1
                } else {
                    id = "fraction:\(fraction)"
                    fraction += 1
                }
            } else if glyph == "," {
                id = "group:\(integerCount - integer)"
            } else {
                let occurrence = literals[glyph, default: 0]
                literals[glyph] = occurrence + 1
                id = "literal:\(glyph):\(occurrence)"
            }
            return Self(id: id, glyph: glyph)
        }
    }
}

/// The outer equality gate, prepare/settle split and delayed generation check
/// follow the evidence. Cancellation and completion rejection are project policy.
struct TargetPriceSlotSequence {
    enum Phase: Equatable { case idle, preparing, settling }
    enum Action: Equatable { case unchanged, immediate, prepare, settle }

    private(set) var text: String?
    private(set) var phase = Phase.idle
    private(set) var generation: UInt64 = 0

    mutating func update(_ text: String, animated: Bool) -> Action {
        guard self.text != text else { return .unchanged }
        self.text = text
        generation &+= 1
        guard animated else {
            phase = .idle
            return .immediate
        }
        if phase == .idle {
            phase = .preparing
            return .prepare
        }
        phase = .settling
        return .settle
    }

    mutating func beginSettlement(generation: UInt64) -> Bool {
        guard self.generation == generation, phase != .idle else { return false }
        phase = .settling
        return true
    }

    mutating func complete(generation: UInt64) {
        guard self.generation == generation else { return }
        phase = .idle
    }

    mutating func cancel() {
        generation &+= 1
        phase = .idle
    }
}
