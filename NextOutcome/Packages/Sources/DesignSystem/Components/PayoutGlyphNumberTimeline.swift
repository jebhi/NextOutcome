import Foundation

/// Logical values use a bounded impulse. Presentation coordinates additionally carry
/// the signed tangent, including when a new target opposes the current roll/rebound.
/// Only presentation can coast past an endpoint; the cash result never does.
private struct QuoteScalarMotion: Sendable {
    let from: Double
    let to: Double
    let start: Double
    let duration: Double
    private let carry: Double
    private let signedVelocity: Double

    init(from: Double, to: Double, at time: Double, duration requested: Double = 0.20,
         velocity: Double = 0, presentation: Bool = false) {
        self.from = from; self.to = to; start = time
        let delta = to - from
        signedVelocity = presentation && velocity.isFinite ? velocity : 0
        guard requested > 0, delta != 0 || signedVelocity != 0 else { duration = 0; carry = 0; return }
        if presentation {
            duration = requested; carry = 0
            return
        }
        let compatible = velocity.isFinite && ((velocity > 0 && delta > 0) || (velocity < 0 && delta < 0))
        let speed = compatible ? abs(velocity) : 0
        let seconds = speed > 0 ? min(requested, max(0.001, 2 * abs(delta) / speed)) : requested
        duration = seconds
        carry = min(1, speed * seconds / (2 * abs(delta)))
    }
    var endTime: Double { start + duration }
    func value(at time: Double) -> Double {
        guard duration > 0 else { return to }
        if time <= start { return from }
        if time >= endTime { return to }
        let t = (time - start) / duration
        let peak = 0.30
        let rest = t <= peak
            ? t - peak / .pi * sin(.pi * t / peak)
            : t + (1 - peak) / .pi * sin(.pi * (t - peak) / (1 - peak))
        let p = min(1, max(0, (1 - carry) * rest + carry * (2 * t - t * t)))
        // This Hermite tangent has the incoming signed derivative at t=0 and zero
        // value/derivative at t=1. Do not clamp it or reset it on a reverse target.
        let position = from + (to - from) * p + signedVelocity * duration * t * pow(1 - t, 2)
        return signedVelocity != 0 ? position : min(max(from, to), max(min(from, to), position))
    }
    func velocity(at time: Double) -> Double {
        guard duration > 0, time >= start, time < endTime else { return 0 }
        let t = (time - start) / duration
        let peak = 0.30
        let rest = t <= peak ? 1 - cos(.pi * t / peak)
            : 1 + cos(.pi * (t - peak) / (1 - peak))
        return (to - from) / duration * ((1 - carry) * rest + carry * 2 * (1 - t))
            + signedVelocity * (1 - t) * (1 - 3 * t)
    }
    func isMoving(at time: Double) -> Bool { duration > 0 && time < endTime }
}

/// The digit wheel coasts slightly past its stop, then returns to the selected digit.
private struct QuoteWheelMotion: Sendable {
    private let roll: QuoteScalarMotion
    private let rebound: QuoteScalarMotion?
    private let spring: PayoutSpringMotion?

    init(from: Double, to: Double, at time: Double, duration: Double = 0, velocity: Double = 0,
         overshoots: Bool = false, configuration: GlyphWheelConfiguration = .quote, usesSpring: Bool = false) {
        spring = usesSpring ? .init(from: from, to: to, at: time, velocity: velocity) : nil
        let travel = to - from
        guard overshoots, travel != 0, duration > 0 else {
            roll = .init(from: from, to: to, at: time, duration: duration, velocity: velocity, presentation: true)
            rebound = nil
            return
        }
        let overrun = min(configuration.overrun, abs(travel) * 0.2) * (travel > 0 ? 1 : -1)
        roll = .init(from: from, to: to + overrun, at: time,
                     duration: duration * configuration.rollFraction, velocity: velocity, presentation: true)
        rebound = .init(from: to + overrun, to: to, at: roll.endTime,
                        duration: time + duration - roll.endTime, presentation: true)
    }

    var endTime: Double { spring?.endTime ?? rebound?.endTime ?? roll.endTime }

    func value(at time: Double) -> Double {
        if let spring { return spring.value(at: time) }
        if let rebound, time >= rebound.start { return rebound.value(at: time) }
        return roll.value(at: time)
    }

    func velocity(at time: Double) -> Double {
        if let spring { return spring.velocity(at: time) }
        if let rebound, time >= rebound.start { return rebound.velocity(at: time) }
        return roll.velocity(at: time)
    }

    func isMoving(at time: Double) -> Bool { spring?.isMoving(at: time) ?? (roll.duration > 0 && time < endTime) }
}

private enum PayoutSlot: Hashable, Sendable {
    case integer(Int), fraction(Int), group(Int), literal(String, Int)
    var key: String {
        switch self {
        case .integer(let n): "integer:\(n)"
        case .fraction(let n): "fraction:\(n)"
        case .group(let n): "group:\(n)"
        case .literal(let glyph, let n): "literal:\(glyph):\(n)"
        }
    }
    var code: Int {
        switch self {
        case .integer(let n): 1_000 + n
        case .fraction(let n): 2_000 + n
        case .group(let n): 3_000 + n
        case .literal(let glyph, let n): 4_000 + Int(glyph.unicodeScalars.first?.value ?? 0) * 8 + n
        }
    }
    var isDigit: Bool {
        switch self { case .integer, .fraction: true; default: false }
    }
}
private struct PayoutToken: Sendable {
    let slot: PayoutSlot
    let glyph: String
    let x: Double
    let advance: Double
}
private struct PayoutWheel: Sendable {
    let slot: PayoutSlot
    let glyph: String
    let advance: Double
    let x: QuoteScalarMotion
    let phase: QuoteWheelMotion
    let opacity: QuoteScalarMotion
    let suppressesZero: Bool
}

/// Each lane has one continuous wheel phase, rather than a new text transition
/// for every interpolated frame. Only the two neighboring cells can be visible.
private struct QuoteGlyphNumberTimeline: Sendable {
    private let metrics: GlyphNumberMetrics
    private let format: GlyphNumberFormat
    private let configuration: GlyphWheelConfiguration
    private var number: QuoteScalarMotion
    private var width: QuoteScalarMotion
    private var wheels: [PayoutSlot: PayoutWheel] = [:]
    private var targetText: String

    init(value: Double, metrics: GlyphNumberMetrics, format: GlyphNumberFormat, at time: Double) {
        self.metrics = metrics; self.format = format
        configuration = .quote
        number = .init(from: value, to: value, at: time, duration: 0)
        targetText = format.string(value)
        let tokens = Self.tokens(targetText, metrics: metrics)
        let total = tokens.reduce(0) { $0 + $1.advance }
        width = .init(from: total, to: total, at: time)
        for token in tokens {
            let phase = Double(token.glyph) ?? 0
            wheels[token.slot] = .init(slot: token.slot, glyph: token.glyph, advance: token.advance,
                x: .init(from: token.x, to: token.x, at: time),
                phase: .init(from: phase, to: phase, at: time),
                opacity: .init(from: 1, to: 1, at: time), suppressesZero: false)
        }
    }
    var endTime: Double {
        max(number.endTime, width.endTime,
            wheels.values.map { max($0.phase.endTime, $0.x.endTime, $0.opacity.endTime) }.max() ?? number.endTime)
    }
    func value(at time: Double) -> Double { number.to }

    mutating func retarget(_ value: Double, at time: Double, reduceMotion: Bool) {
        guard value.isFinite else { return }
        if reduceMotion {
            self = .init(value: value, metrics: metrics, format: format, at: time)
            return
        }
        guard value != number.to else { return }
        let endText = format.string(value)
        if endText == targetText {
            // Keep the raw quote current without restarting unchanged visible text.
            number = .init(from: value, to: value, at: number.start, duration: 0)
            return
        }
        let current = self.value(at: time)
        let fromTokens = Dictionary(uniqueKeysWithValues: Self.tokens(format.string(current), metrics: metrics).map { ($0.slot, $0) })
        let toTokens = Dictionary(uniqueKeysWithValues: Self.tokens(endText, metrics: metrics).map { ($0.slot, $0) })
        let impulse = QuoteScalarMotion(from: current, to: value, at: time, duration: 0)
        let seconds = configuration.duration
        let targetWidth = toTokens.values.reduce(0) { $0 + $1.advance }
        // Insertions grow from the numeric run, not after a stable ×/% suffix.
        // Use presentation coordinates during a rapid reflow, rather than its old target layout.
        let sourceRight = fromTokens.values.filter { $0.slot.isDigit }.map { token in
            (wheels[token.slot]?.x.value(at: time) ?? token.x) + token.advance / 2
        }.max() ?? 0
        let sourceUnitX = wheels[.integer(0)]?.x.value(at: time) ?? fromTokens[.integer(0)]?.x ?? 0
        let sourceFractions = fromTokens.keys.filter { if case .fraction = $0 { return true }; return false }.count
        let hasPoint = fromTokens[.literal(".", 0)] != nil
        let old = wheels
        let slots = Set(old.keys).union(toTokens.keys)
        var next: [PayoutSlot: PayoutWheel] = [:]
        for slot in slots {
            let previous = old[slot], start = fromTokens[slot], end = toTokens[slot]
            let alpha = previous?.opacity.value(at: time) ?? 0
            guard end != nil || alpha > 0.0001 else { continue }
            let glyph = end?.glyph ?? previous?.glyph ?? start?.glyph ?? "0"
            var x = previous?.x.value(at: time) ?? end?.x ?? start?.x ?? 0
            if previous == nil, start == nil {
                // New decimal columns start after the existing amount, at full glyph
                // spacing, then join the final layout. They never overlap the units digit.
                if case .fraction(let n) = slot {
                    x = sourceRight + (hasPoint ? 0 : metrics.width("."))
                        + (Double(n - sourceFractions) + 0.5) * metrics.digitWidth
                } else if slot == .literal(".", 0) {
                    x = sourceRight + metrics.width(".") / 2
                } else if case .integer(let n) = slot {
                    x = sourceUnitX - Double(n) * metrics.digitWidth - Double(n / 3) * metrics.width(",")
                } else if case .group(let n) = slot {
                    x = sourceUnitX - (Double(n) - 0.5) * metrics.digitWidth
                        - (Double((n - 1) / 3) + 0.5) * metrics.width(",")
                }
            }
            let endX = end?.x ?? x
            let fromPhase = previous?.phase.value(at: time) ?? Double(start?.glyph ?? "0") ?? 0
            let digit = Double(end?.glyph ?? "0") ?? 0
            let remainder = Self.modulo(fromPhase, 10)
            var travel = value >= current ? Self.modulo(digit - remainder, 10) : -Self.modulo(remainder - digit, 10)
            var completesTurns = false
            if case .integer(let place) = slot, format.isProbability || format == .percentage {
                let scale = format.isProbability ? 100.0 : 1.0
                let divisor = pow(10, Double(place))
                let steps = abs(floor((value * scale).rounded() / divisor)
                    - floor((current * scale).rounded() / divisor))
                let turns = max(0, floor((steps - abs(travel) + 0.000001) / 10))
                travel += turns * 10 * (value >= current ? 1 : -1)
                completesTurns = turns > 0
            }
            let toPhase = fromPhase + travel
            let phase: QuoteWheelMotion
            if let previous, let end, previous.glyph == end.glyph, !completesTurns {
                // A rapid update to another digit must not restart this wheel during its rebound.
                phase = previous.phase
            } else {
                phase = .init(from: fromPhase, to: toPhase, at: time, duration: seconds,
                              velocity: previous?.phase.velocity(at: time) ?? 0,
                              overshoots: slot.isDigit && end != nil, configuration: configuration,
                              usesSpring: format.isProbability)
            }
            let removing = end == nil
            var fadeStart = time
            if previous == nil {
                // First make horizontal room before a new decimal run becomes opaque;
                // the stable suffix is still moving away from the units column.
                if case .fraction = slot { fadeStart = time + max(0, seconds - configuration.fadeDuration) }
                if slot == .literal(".", 0) { fadeStart = time + max(0, seconds - configuration.fadeDuration) }
            } else if let previous, previous.opacity.start > time, end != nil {
                // A frequent quote must not restart the original insertion delay.
                fadeStart = previous.opacity.start
            }
            let fadeTime = min(configuration.fadeDuration, seconds)
            let hidesLeadingZero: Bool
            if case .integer(let n) = slot {
                hidesLeadingZero = n > 0 && (previous?.suppressesZero == true || (start == nil && glyph != "0") || removing)
            } else { hidesLeadingZero = false }
            next[slot] = .init(slot: slot, glyph: glyph, advance: end?.advance ?? previous?.advance ?? metrics.width(glyph),
                x: .init(from: x, to: endX, at: time, duration: seconds,
                         velocity: previous?.x.velocity(at: time) ?? 0, presentation: true),
                phase: phase,
                opacity: .init(from: format.isProbability ? (removing ? 0 : 1) : alpha,
                               to: removing ? 0 : 1, at: fadeStart, duration: format.isProbability ? 0 : fadeTime),
                suppressesZero: hidesLeadingZero)
        }
        width = .init(from: width.value(at: time), to: targetWidth, at: time, duration: seconds, velocity: width.velocity(at: time))
        number = impulse; wheels = next; targetText = endText
    }

    func frame(at time: Double) -> GlyphNumberFrame {
        if time >= endTime {
            let tokens = Self.tokens(targetText, metrics: metrics)
            let layers = tokens.map { token in
                GlyphNumberLayer(id: token.slot.code * 16 + (Int(token.glyph) ?? 14), slot: token.slot.key,
                    glyph: token.glyph, x: token.x, y: 0, opacity: 1, advance: token.advance, kind: .stable)
            }
            return .init(text: targetText, value: number.to, width: tokens.reduce(0) { $0 + $1.advance }, layers: layers)
        }
        var layers: [GlyphNumberLayer] = []
        let height = metrics.lineHeight * configuration.stride
        for wheel in wheels.values {
            let opacity = wheel.opacity.value(at: time)
            guard opacity > 0.0001 else { continue }
            let x = wheel.x.value(at: time)
            if !wheel.slot.isDigit {
                layers.append(.init(id: wheel.slot.code * 16 + 14, slot: wheel.slot.key, glyph: wheel.glyph,
                    x: x, y: 0, opacity: opacity, advance: wheel.advance, kind: .stable))
                continue
            }
            let phase = Self.modulo(wheel.phase.value(at: time), 10)
            let base = Int(floor(phase))
            let fraction = phase - Double(base)
            let cells = [(base, -fraction * height), ((base + 1) % 10, (1 - fraction) * height)]
            for (digit, y) in cells where abs(y) < height - 0.0000001 {
                guard digit != 0 || !wheel.suppressesZero else { continue }
                layers.append(.init(id: wheel.slot.code * 16 + digit, slot: wheel.slot.key, glyph: String(digit),
                    x: x, y: y, opacity: opacity, advance: wheel.advance,
                    kind: wheel.phase.isMoving(at: time) ? .roll : .stable))
            }
        }
        return .init(text: targetText, value: self.value(at: time),
                     width: width.value(at: time), layers: layers.sorted { $0.id < $1.id })
    }

    private static func modulo(_ value: Double, _ base: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: base)
        return remainder < 0 ? remainder + base : remainder
    }
    static func tokens(_ text: String, metrics: GlyphNumberMetrics) -> [PayoutToken] {
        let glyphs = text.map(String.init)
        let suffix = glyphs.firstIndex(where: { $0 == "e" || $0 == "×" || $0 == "%" }) ?? glyphs.count
        let point = glyphs[..<suffix].firstIndex(of: ".")
        let integerEnd = point ?? suffix
        let count = glyphs[..<integerEnd].filter { Int($0) != nil }.count
        var integer = 0, fraction = 0, literals: [String: Int] = [:]
        var slots: [(PayoutSlot, String, Double)] = []
        for (index, glyph) in glyphs.enumerated() {
            let slot: PayoutSlot
            if Int(glyph) != nil && index < suffix {
                if let point, index > point { slot = .fraction(fraction); fraction += 1 }
                else { slot = .integer(count - integer - 1); integer += 1 }
            } else if glyph == "," { slot = .group(count - integer) }
            else {
                let n = literals[glyph, default: 0]; literals[glyph] = n + 1
                slot = .literal(glyph, n)
            }
            slots.append((slot, glyph, metrics.width(glyph)))
        }
        var x = -slots.reduce(0) { $0 + $1.2 } / 2
        return slots.map { slot, glyph, advance in
            defer { x += advance }
            return .init(slot: slot, glyph: glyph, x: x + advance / 2, advance: advance)
        }
    }
}

/// Analytic solution of m*x'' + c*x' + k*(x-target) = 0. Initial velocity is
/// signed presentation velocity, never an unsigned impulse or a second rebound phase.
struct PayoutSpringMotion: Sendable {
    let from: Double
    let to: Double
    let created: Double
    let start: Double
    let initialVelocity: Double
    private let decay: Double
    private let frequency: Double
    private let a: Double
    private let b: Double
    let endTime: Double

    init(from: Double, to: Double, at time: Double, velocity: Double = 0, delay: Double = 0) {
        let config = GlyphSpringConfiguration.payout
        self.from = from; self.to = to; created = time
        initialVelocity = velocity.isFinite ? velocity : config.initialVelocity
        start = time + max(0, delay)
        decay = config.damping / (2 * config.mass)
        frequency = sqrt(config.stiffness / config.mass - decay * decay)
        // An already-moving wheel coasts through its stagger instead of dropping its
        // tangent or jumping when the next digit's spring starts.
        a = from + initialVelocity * (start - time) - to
        b = (initialVelocity + decay * a) / frequency
        let tolerance = max(1, abs(a)) * 0.0001
        let envelope = hypot(a, b)
        endTime = start + (envelope > tolerance ? log(envelope / tolerance) / decay : 0)
    }
    func value(at time: Double) -> Double {
        if time < start { return from + initialVelocity * max(0, time - created) }
        if time >= endTime { return to }
        let t = time - start
        return to + exp(-decay * t) * (a * cos(frequency * t) + b * sin(frequency * t))
    }
    func velocity(at time: Double) -> Double {
        if time < start { return initialVelocity }
        if time >= endTime { return 0 }
        let t = time - start
        let c = cos(frequency * t), s = sin(frequency * t)
        return exp(-decay * t) * ((-decay * a + frequency * b) * c + (-decay * b - frequency * a) * s)
    }
    func isMoving(at time: Double) -> Bool { time < endTime && (from != to || initialVelocity != 0) }
}

private struct SpringPayoutWheel: Sendable {
    let slot: PayoutSlot
    let glyph: String
    let advance: Double
    let x: PayoutSpringMotion
    let phase: PayoutSpringMotion
    let opacity: QuoteScalarMotion
    let suppressesZero: Bool
}

private struct SpringPayoutGlyphTimeline: Sendable {
    let metrics: GlyphNumberMetrics
    let format: GlyphNumberFormat
    private var target: Double
    private var text: String
    private var width: PayoutSpringMotion
    private var wheels: [PayoutSlot: SpringPayoutWheel] = [:]

    init(value: Double, metrics: GlyphNumberMetrics, format: GlyphNumberFormat, at time: Double) {
        self.metrics = metrics; self.format = format; target = value; text = format.string(value)
        let tokens = QuoteGlyphNumberTimeline.tokens(text, metrics: metrics)
        let total = tokens.reduce(0) { $0 + $1.advance }
        width = .init(from: total, to: total, at: time)
        for token in tokens {
            let phase = Double(token.glyph) ?? 0
            wheels[token.slot] = .init(slot: token.slot, glyph: token.glyph, advance: token.advance,
                x: .init(from: token.x, to: token.x, at: time),
                phase: .init(from: phase, to: phase, at: time),
                opacity: .init(from: 1, to: 1, at: time, duration: 0), suppressesZero: false)
        }
    }
    var endTime: Double {
        max(width.endTime, wheels.values.map { max($0.x.endTime, $0.phase.endTime, $0.opacity.endTime) }.max() ?? width.endTime)
    }
    func value(at time: Double) -> Double { target }
    mutating func retarget(_ value: Double, at time: Double, reduceMotion: Bool) {
        guard value.isFinite else { return }
        if reduceMotion { self = .init(value: value, metrics: metrics, format: format, at: time); return }
        guard value != target else { return }
        let nextText = format.string(value)
        if nextText == text {
            target = value
            return
        }
        let tokens = QuoteGlyphNumberTimeline.tokens(nextText, metrics: metrics)
        let toTokens = Dictionary(uniqueKeysWithValues: tokens.map { ($0.slot, $0) })
        let sourceTokens = QuoteGlyphNumberTimeline.tokens(text, metrics: metrics)
        let sourceRight = sourceTokens.filter { $0.slot.isDigit }.map {
            (wheels[$0.slot]?.x.value(at: time) ?? $0.x) + $0.advance / 2
        }.max() ?? 0
        let unitX = wheels[.integer(0)]?.x.value(at: time) ?? 0
        let sourceFractions = sourceTokens.filter { if case .fraction = $0.slot { return true }; return false }.count
        let hasPoint = sourceTokens.contains { $0.slot == .literal(".", 0) }
        let digitOrder = Dictionary(uniqueKeysWithValues: tokens.filter { $0.slot.isDigit }.enumerated().map { ($0.element.slot, $0.offset) })
        var next: [PayoutSlot: SpringPayoutWheel] = [:]
        for slot in Set(wheels.keys).union(toTokens.keys) {
            let previous = wheels[slot], end = toTokens[slot]
            let alpha = previous?.opacity.value(at: time) ?? 0
            guard end != nil || alpha > 0.0001 else { continue }
            let glyph = end?.glyph ?? previous?.glyph ?? "0"
            var x = previous?.x.value(at: time) ?? end?.x ?? 0
            if previous == nil {
                switch slot {
                case .fraction(let n):
                    x = sourceRight + (hasPoint ? 0 : metrics.width("."))
                        + (Double(n - sourceFractions) + 0.5) * metrics.digitWidth
                case .integer(let n): x = unitX - Double(n) * metrics.digitWidth - Double(n / 3) * metrics.width(",")
                case .group(let n):
                    x = unitX - (Double(n) - 0.5) * metrics.digitWidth
                        - (Double((n - 1) / 3) + 0.5) * metrics.width(",")
                case .literal(".", 0): x = sourceRight + metrics.width(".") / 2
                default: break
                }
            }
            let fromPhase = previous?.phase.value(at: time) ?? 0
            let digit = Double(end?.glyph ?? "0") ?? 0
            let remainder = Self.modulo(fromPhase)
            let travel = value >= target ? Self.modulo(digit - remainder) : -Self.modulo(remainder - digit)
            let phase: PayoutSpringMotion
            if let previous, let end, previous.glyph == end.glyph { phase = previous.phase }
            else {
                phase = .init(from: fromPhase, to: fromPhase + travel, at: time,
                    velocity: previous?.phase.velocity(at: time) ?? 0,
                    delay: slot.isDigit ? Double(digitOrder[slot] ?? 0) * GlyphSpringConfiguration.payout.stagger : 0)
            }
            let suppressesZero: Bool
            if case .integer(let n) = slot {
                // Only the entering leading digit rolls out of a blank. Interior zeroes are significant.
                suppressesZero = n > 0 && digitOrder[slot] == 0 && previous == nil && glyph != "0"
            }
            else { suppressesZero = false }
            next[slot] = .init(slot: slot, glyph: glyph, advance: end?.advance ?? previous?.advance ?? metrics.width(glyph),
                x: .init(from: x, to: end?.x ?? x, at: time, velocity: previous?.x.velocity(at: time) ?? 0),
                phase: phase, opacity: .init(from: alpha, to: end == nil ? 0 : 1, at: time,
                    duration: GlyphSpringConfiguration.payout.fadeDuration), suppressesZero: suppressesZero)
        }
        width = .init(from: width.value(at: time), to: tokens.reduce(0) { $0 + $1.advance }, at: time, velocity: width.velocity(at: time))
        target = value; text = nextText; wheels = next
    }
    func frame(at time: Double) -> GlyphNumberFrame {
        if time >= endTime {
            let tokens = QuoteGlyphNumberTimeline.tokens(text, metrics: metrics)
            return .init(text: text, value: target, width: tokens.reduce(0) { $0 + $1.advance }, layers: tokens.map {
                .init(id: $0.slot.code * 16 + (Int($0.glyph) ?? 14), slot: $0.slot.key, glyph: $0.glyph,
                      x: $0.x, y: 0, opacity: 1, advance: $0.advance, kind: .stable)
            })
        }
        var layers: [GlyphNumberLayer] = []
        let stride = metrics.rollingDigitStride
        for wheel in wheels.values {
            let opacity = wheel.opacity.value(at: time)
            guard opacity > 0.0001 else { continue }
            let x = wheel.x.value(at: time)
            if !wheel.slot.isDigit {
                layers.append(.init(id: wheel.slot.code * 16 + 14, slot: wheel.slot.key, glyph: wheel.glyph,
                                    x: x, y: 0, opacity: opacity, advance: wheel.advance, kind: .stable))
                continue
            }
            let phase = Self.modulo(wheel.phase.value(at: time))
            let base = Int(floor(phase)), fraction = phase - Double(base)
            for (digit, y) in [(base, -fraction * stride), ((base + 1) % 10, (1 - fraction) * stride)]
                where abs(y) < stride - 0.0000001 {
                guard digit != 0 || !wheel.suppressesZero else { continue }
                layers.append(.init(id: wheel.slot.code * 16 + digit, slot: wheel.slot.key, glyph: String(digit),
                    x: x, y: y, opacity: opacity, advance: wheel.advance, kind: wheel.phase.isMoving(at: time) ? .roll : .stable))
            }
        }
        return .init(text: text, value: target, width: max(0, width.value(at: time)), layers: layers.sorted { $0.id < $1.id })
    }
    private static func modulo(_ value: Double) -> Double {
        let r = value.truncatingRemainder(dividingBy: 10)
        return r < 0 ? r + 10 : r
    }
}

/// Payout uses confirmed native physics; odds retain their separate project profile.
struct PayoutGlyphNumberTimeline: Sendable {
    private var payout: SpringPayoutGlyphTimeline?
    private var quote: QuoteGlyphNumberTimeline?
    init(value: Double, metrics: GlyphNumberMetrics, format: GlyphNumberFormat, at time: Double, role: GlyphNumberRole = .payout) {
        if role == .odds { quote = .init(value: value, metrics: metrics, format: format, at: time) }
        else { payout = .init(value: value, metrics: metrics, format: format, at: time) }
    }
    var endTime: Double { payout?.endTime ?? quote!.endTime }
    func value(at time: Double) -> Double { payout?.value(at: time) ?? quote!.value(at: time) }
    func frame(at time: Double) -> GlyphNumberFrame { payout?.frame(at: time) ?? quote!.frame(at: time) }
    mutating func retarget(_ value: Double, at time: Double, reduceMotion: Bool) {
        if payout != nil { payout?.retarget(value, at: time, reduceMotion: reduceMotion) }
        else { quote?.retarget(value, at: time, reduceMotion: reduceMotion) }
    }
}
