import Foundation

public enum GlyphNumberRole: String, Codable, Sendable {
    case amount, counter, odds, buttonAmount, payout, assetPrice
    public var duration: Double {
        switch self { case .amount: 0.20; case .payout, .assetPrice: GlyphSpringConfiguration.payout.settlingDuration;
        case .counter: 0.29; case .odds: GlyphWheelConfiguration.quote.duration; case .buttonAmount: 0.18 }
    }
    public var delay: Double { self == .buttonAmount ? 0.055 : 0 }
    public var leadingIdentity: Bool { self == .amount || self == .buttonAmount }
    public var rollHeight: Double {
        switch self { case .amount: 0.82; case .counter: 0.70; case .odds: 0.50; case .buttonAmount: 0.24; case .payout, .assetPrice: 1.0 }
    }
}

public struct GlyphWheelConfiguration: Sendable, Equatable {
    public let duration: Double
    public let stride: Double
    public let overrun: Double
    public let rollFraction: Double
    public let fadeDuration: Double
    public let refreshInterval: Double

    // Quote-only project tuning. This profile has NOT been recovered from the
    // original binary; the confirmed TradingToWin spring is configured separately.
    public static let quote = Self(duration: 0.20, stride: 1, overrun: 0.12,
                                  rollFraction: 0.72, fadeDuration: 0.035, refreshInterval: 1 / 60)
}

/// TradingToWinRow and CryptoEventHeader current-price factory 0x103e34240
/// both consume style 0x1015b4128: mass 1, k 350, c 30,
/// velocity 0, stagger 15ms, fade 150ms. Backing uses a duration-zero property
/// animator (physical spring duration, NOT an instantaneous/fixed-200ms animation).
public struct GlyphSpringConfiguration: Sendable, Equatable {
    public let mass: Double
    public let stiffness: Double
    public let damping: Double
    public let initialVelocity: Double
    public let stagger: Double
    public let fadeDuration: Double
    public static let payout = Self(mass: 1, stiffness: 350, damping: 30,
                                   initialVelocity: 0, stagger: 0.015, fadeDuration: 0.15)
    // Sampling termination is a project tolerance, not a recovered UIKit duration.
    public var settlingDuration: Double {
        let decay = damping / (2 * mass)
        let frequency = sqrt(stiffness / mass - decay * decay)
        return log(hypot(1, decay / frequency) / 0.0001) / decay
    }
}

public struct GlyphNumberMetrics: Codable, Sendable, Equatable {
    public let digitWidth: Double
    public let lineHeight: Double
    public let advances: [String: Double]
    public init(digitWidth: Double, lineHeight: Double, advances: [String: Double] = [:]) {
        self.digitWidth = digitWidth; self.lineHeight = lineHeight; self.advances = advances
    }
    // CUIAnimatedLabelCharacterView 0x1015b6210 uses ceil(font.lineHeight) + 2.
    // The payout wheel consumes this spacing independently of its clipped row height.
    public var rollingDigitStride: Double { ceil(lineHeight) + 2 }
    public func width(_ glyph: String) -> Double {
        if let width = advances[glyph] { return width }
        if glyph == "," || glyph == "." { return digitWidth * 0.38 }
        if glyph == "$" { return digitWidth * 0.80 }
        return digitWidth
    }
}

public enum GlyphLayerKind: String, Codable, Sendable { case stable, roll, insertion, deletion, separator }
public struct GlyphNumberLayer: Codable, Identifiable, Sendable {
    public let id: Int
    public let slot: String
    public let glyph: String
    public let x: Double
    public let y: Double
    public let opacity: Double
    public let advance: Double
    public let kind: GlyphLayerKind
}
public struct GlyphNumberFrame: Codable, Sendable {
    public var text: String
    public var value: Double?
    public let width: Double
    public let layers: [GlyphNumberLayer]

    /// Centered layout must reserve both edges of every visible transition layer,
    /// including separators and suffixes. Removed input-amount digits are deliberately
    /// excluded: they retain their original horizontal position and fall outside the row.
    public func intrinsicWidth(allowsAmountDeletionOverflow: Bool = false) -> Double {
        let extent = layers.filter { !allowsAmountDeletionOverflow || $0.kind != .deletion }
            .reduce(0.0) { max($0, abs($1.x) + $1.advance / 2) }
        return max(width, extent * 2)
    }

    public func resolvedWidth(explicit: Double?, allowsAmountDeletionOverflow: Bool = false) -> Double {
        explicit ?? intrinsicWidth(allowsAmountDeletionOverflow: allowsAmountDeletionOverflow)
    }
}

private struct GlyphPose: Sendable { var x: Double; var y: Double; var opacity: Double }
private struct ScalarMotion: Sendable {
    var from: Double; var to: Double; var start: Double; var duration: Double
    func value(at time: Double) -> Double { from + (to - from) * glyphEase(time: time, start: start, duration: duration) }
}
private func glyphEase(time: Double, start: Double, duration: Double) -> Double {
    guard duration > 0 else { return time < start ? 0 : 1 }
    let progress = min(1, max(0, (time - start) / duration))
    return 1 - pow(1 - progress, 3)
}
private struct GlyphTrack: Sendable {
    let id: Int; let slot: String; let glyph: String; let advance: Double
    var kind: GlyphLayerKind; var from: GlyphPose; var to: GlyphPose
    var start: Double; var duration: Double
    var layoutDuration: Double? = nil
    func pose(at time: Double) -> GlyphPose {
        let p = glyphEase(time: time, start: start, duration: duration)
        let horizontal = glyphEase(time: time, start: start, duration: layoutDuration ?? duration)
        return .init(x: from.x + (to.x - from.x) * horizontal, y: from.y + (to.y - from.y) * p,
                     opacity: from.opacity + (to.opacity - from.opacity) * p)
    }
    func frame(at time: Double) -> GlyphNumberLayer {
        let pose = pose(at: time)
        return .init(id: id, slot: slot, glyph: glyph, x: pose.x, y: pose.y,
                     opacity: min(1, max(0, pose.opacity)), advance: advance, kind: kind)
    }
}
private struct GlyphToken: Sendable { let slot: String; let glyph: String; let x: Double; let advance: Double }

/// Digit slots survive edits. Only the character layers inside changed slots enter or exit.
public struct GlyphNumberTimeline: Sendable {
    public let role: GlyphNumberRole
    public let metrics: GlyphNumberMetrics
    private let decimalSeparator: String
    private let groupingSeparator: String
    private var tracks: [GlyphTrack] = []
    private var text: String
    private var width: ScalarMotion
    private var nextID = 0

    public init(text: String, role: GlyphNumberRole, metrics: GlyphNumberMetrics, at time: Double = 0,
                decimalSeparator: String = ".", groupingSeparator: String = ",") {
        self.role = role; self.metrics = metrics; self.text = text
        self.decimalSeparator = decimalSeparator; self.groupingSeparator = groupingSeparator
        self.width = .init(from: 0, to: 0, start: time, duration: 0)
        let tokens = Self.tokens(text, leading: role.leadingIdentity, metrics: metrics,
                                 decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator)
        let total = tokens.reduce(0) { $0 + $1.advance }
        width = .init(from: total, to: total, start: time, duration: 0)
        for token in tokens {
            nextID += 1
            let pose = GlyphPose(x: token.x, y: 0, opacity: 1)
            tracks.append(.init(id: nextID, slot: token.slot, glyph: token.glyph, advance: token.advance,
                                kind: .stable, from: pose, to: pose, start: time, duration: 0))
        }
    }

    public func frame(at time: Double) -> GlyphNumberFrame {
        .init(text: text, value: nil, width: width.value(at: time),
              layers: tracks.map { $0.frame(at: time) }.filter { $0.opacity > 0.0001 })
    }

    public var endTime: Double {
        max(width.start + width.duration, tracks.map { $0.start + max($0.duration, $0.layoutDuration ?? 0) }.max() ?? 0)
    }

    public mutating func retarget(_ newText: String, at time: Double, duration: Double? = nil,
                                 delay: Double? = nil, layoutDuration: Double? = nil,
                                 upward: Bool = true, reduceMotion: Bool = false) {
        if reduceMotion {
            self = .init(text: newText, role: role, metrics: metrics, at: time,
                         decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator)
            return
        }
        guard newText != text else { return }
        let tokens = Self.tokens(newText, leading: role.leadingIdentity, metrics: metrics,
                                 decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator)
        let oldTokens = Dictionary(uniqueKeysWithValues: Self.tokens(text, leading: role.leadingIdentity, metrics: metrics,
            decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator).map { ($0.slot, $0.glyph) })
        let newSlots = Set(tokens.map(\.slot))
        let current = tracks.filter { $0.pose(at: time).opacity > 0.0001 || $0.to.opacity > 0.0001 }
        let groups = Dictionary(grouping: current, by: \.slot)
        let duration = max(0, duration ?? role.duration)
        let start = time + (delay ?? role.delay)
        let sign = upward ? -1.0 : 1.0
        let distance = metrics.lineHeight * role.rollHeight
        var next: [GlyphTrack] = []
        width = .init(from: width.value(at: time), to: tokens.reduce(0) { $0 + $1.advance }, start: start,
                      duration: layoutDuration ?? duration)

        for token in tokens {
            let group = groups[token.slot] ?? []
            let matches = group.filter { $0.glyph == token.glyph }
            let retained = matches.max { $0.pose(at: time).opacity < $1.pose(at: time).opacity }
            let unchanged = oldTokens[token.slot] == token.glyph
            for old in group {
                let pose = old.pose(at: time)
                var layer = old
                layer.from = pose; layer.start = start
                layer.layoutDuration = layoutDuration ?? duration
                if old.id == retained?.id {
                    layer.to = .init(x: token.x, y: 0, opacity: 1)
                    layer.kind = abs(pose.y) < 0.0001 ? .stable : .roll
                    layer.duration = unchanged && old.to.opacity == 1
                        ? min(duration, max(0, old.start + old.duration - time)) : duration
                    // A stable survivor still needs the full horizontal reflow duration.
                    if abs(pose.x - token.x) > 0.0001 { layer.duration = duration }
                } else if unchanged {
                    layer.to = .init(x: token.x, y: old.to.y, opacity: old.to.opacity)
                    layer.duration = min(duration, max(0, old.start + old.duration - time))
                } else {
                    layer.to = .init(x: token.x, y: sign * distance, opacity: 0)
                    layer.kind = token.glyph.first?.isNumber == true ? .roll : .separator
                    layer.duration = duration
                }
                next.append(layer)
            }
            if retained == nil {
                nextID += 1
                let isDigit = token.glyph.first?.isNumber == true
                next.append(.init(id: nextID, slot: token.slot, glyph: token.glyph, advance: token.advance,
                                  kind: isDigit ? (group.isEmpty ? .insertion : .roll) : .separator,
                                  from: .init(x: token.x, y: isDigit ? -sign * distance : 0, opacity: 0),
                                  to: .init(x: token.x, y: 0, opacity: 1), start: start, duration: duration))
            }
        }
        for old in current where !newSlots.contains(old.slot) {
            // A deleted glyph already in flight keeps falling through subsequent keystrokes.
            if old.kind == .deletion || old.to.opacity == 0 { next.append(old); continue }
            let pose = old.pose(at: time)
            let isDigit = old.glyph.first?.isNumber == true
            var layer = old
            layer.from = pose; layer.start = start; layer.duration = duration
            layer.layoutDuration = layoutDuration ?? duration
            layer.kind = isDigit && role.leadingIdentity ? .deletion : .separator
            let fall = role == .buttonAmount ? distance : metrics.lineHeight * 1.75
            layer.to = .init(x: pose.x, y: isDigit && role.leadingIdentity ? fall : pose.y, opacity: 0)
            next.append(layer)
        }
        tracks = next; text = newText
    }

    public func captured(at time: Double) -> Self {
        var result = self
        result.tracks = tracks.compactMap { old in
            let pose = old.pose(at: time)
            guard pose.opacity > 0.0001 || old.to.opacity > 0.0001 else { return nil }
            var layer = old
            layer.layoutDuration = max(0, old.start + (old.layoutDuration ?? old.duration) - time)
            layer.from = pose; layer.duration = max(0, old.start + old.duration - time); layer.start = time
            return layer
        }
        result.width = .init(from: width.value(at: time), to: width.to, start: time,
                             duration: max(0, width.start + width.duration - time))
        return result
    }

    private static func tokens(_ text: String, leading: Bool, metrics: GlyphNumberMetrics,
                               decimalSeparator: String, groupingSeparator: String) -> [GlyphToken] {
        let characters = Array(text).map(String.init)
        let decimalIndex = characters.firstIndex(of: decimalSeparator)
        let integerEnd = decimalIndex ?? characters.count
        let integerCount = characters[..<integerEnd].filter { $0.first?.isNumber == true }.count
        var integerIndex = 0, fractionIndex = 0, literalCounts: [String: Int] = [:]
        var descriptions: [(String, String, Double)] = []
        for (index, glyph) in characters.enumerated() {
            let slot: String
            if glyph.first?.isNumber == true {
                if let decimalIndex, index > decimalIndex {
                    slot = "fraction:\(fractionIndex)"; fractionIndex += 1
                } else {
                    slot = "integer:\(leading ? integerIndex : integerCount - integerIndex - 1)"; integerIndex += 1
                }
            } else if glyph == groupingSeparator {
                slot = "group:\(leading ? integerIndex : integerCount - integerIndex)"
            } else {
                let count = literalCounts[glyph, default: 0]; literalCounts[glyph] = count + 1
                slot = "literal:\(glyph):\(count)"
            }
            descriptions.append((slot, glyph, metrics.width(glyph)))
        }
        var cursor = -descriptions.reduce(0) { $0 + $1.2 } / 2
        return descriptions.map { slot, glyph, advance in
            defer { cursor += advance }
            return .init(slot: slot, glyph: glyph, x: cursor + advance / 2, advance: advance)
        }
    }
}

public enum GlyphNumberFormat: Sendable, Equatable {
    case currency, currencyPrecision(Int), assetPrice, integer, percentage, probability, plainProbability, decimal(Int), decimalPrecision(Int), multiplier

    var isProbability: Bool { self == .probability || self == .plainProbability }

    public func string(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if isProbability {
            return PredictionProbabilityQuote(value).percentText
        }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal; formatter.usesGroupingSeparator = true
        switch self {
        case .currency: formatter.minimumFractionDigits = 0; formatter.maximumFractionDigits = 2
        case .currencyPrecision(let count): formatter.minimumFractionDigits = 0; formatter.maximumFractionDigits = count
        case .assetPrice:
            let digits = abs(value) >= 10 ? 2 : abs(value) >= 1 ? 4 : 6
            let style = FloatingPointFormatStyle<Double>.number
                .precision(.fractionLength(digits)).locale(Locale(identifier: "en_US"))
            return "$" + value.formatted(style)
        case .integer: formatter.minimumFractionDigits = 0; formatter.maximumFractionDigits = 0
        case .percentage, .probability, .plainProbability: formatter.minimumFractionDigits = 0; formatter.maximumFractionDigits = 0
        case .decimal(let count): formatter.minimumFractionDigits = count; formatter.maximumFractionDigits = count
        case .decimalPrecision(let count): formatter.minimumFractionDigits = 0; formatter.maximumFractionDigits = count
        case .multiplier:
            let style = FloatingPointFormatStyle<Double>.number
                .precision(.fractionLength(2)).locale(Locale(identifier: "en_US_POSIX"))
            let text = abs(value) >= 1_000_000
                ? value.formatted(style.notation(.scientific)).replacingOccurrences(of: "E", with: "e")
                : value.formatted(style)
            return text + "×"
        }
        let formatted = formatter.string(from: NSNumber(value: value)) ?? "0"
        if case .percentage = self { return formatted + "%" }
        return self.isCurrency ? "$" + formatted : formatted
    }
    private var isCurrency: Bool {
        switch self { case .currency, .currencyPrecision, .assetPrice: true; default: false }
    }
}

private struct NumericGlyphCheckpoint: Sendable { let time: Double; let timeline: GlyphNumberTimeline }
/// Both the continuous value and every digit layer share this interruptible timeline.
public struct InterpolatedGlyphNumberTimeline: Sendable {
    public let role: GlyphNumberRole
    public let metrics: GlyphNumberMetrics
    public let format: GlyphNumberFormat
    private var from: Double
    private var to: Double
    private var start: Double
    private var duration: Double = 0
    private var checkpoints: [NumericGlyphCheckpoint]
    private var payout: PayoutGlyphNumberTimeline?
    public init(value: Double, role: GlyphNumberRole, metrics: GlyphNumberMetrics,
                format: GlyphNumberFormat, at time: Double = 0) {
        self.role = role; self.metrics = metrics; self.format = format
        from = value; to = value; start = time
        checkpoints = [.init(time: time, timeline: .init(text: format.string(value), role: role, metrics: metrics, at: time))]
        payout = (role == .payout || role == .odds || role == .assetPrice)
            ? .init(value: value, metrics: metrics, format: format, at: time, role: role) : nil
    }
    public var endTime: Double { payout?.endTime ?? start + duration }
    public func value(at time: Double) -> Double {
        if let payout { return payout.value(at: time) }
        if duration <= 0 || time >= endTime { return to }
        if time <= start { return from }
        return from + (to - from) * glyphEase(time: time, start: start, duration: duration)
    }
    public func frame(at time: Double) -> GlyphNumberFrame {
        if let payout { return payout.frame(at: time) }
        let checkpoint = checkpoints.last { $0.time <= time } ?? checkpoints[0]
        var frame = checkpoint.timeline.frame(at: time)
        frame.value = value(at: time); frame.text = format.string(frame.value!)
        return frame
    }
    public mutating func retarget(_ value: Double, at time: Double, reduceMotion: Bool = false) {
        if payout != nil {
            payout?.retarget(value, at: time, reduceMotion: reduceMotion)
            return
        }
        guard value.isFinite else { return }
        if reduceMotion {
            from = value; to = value; start = time; duration = 0
            checkpoints = [.init(time: time, timeline: .init(text: format.string(value), role: role, metrics: metrics, at: time))]
            return
        }
        guard value != to else { return }
        let presentation = checkpoints.last { $0.time <= time } ?? checkpoints[0]
        var glyphs = presentation.timeline.captured(at: time)
        from = self.value(at: time); to = value; start = time
        duration = role.duration
        let steps = max(1, Int(ceil(duration * 60)))
        var planned: [NumericGlyphCheckpoint] = []
        for step in 0..<steps {
            let at = time + duration * Double(step) / Double(steps)
            let nextAt = time + duration * Double(step + 1) / Double(steps)
            glyphs.retarget(format.string(self.value(at: nextAt)), at: at,
                            duration: nextAt - at, delay: 0, layoutDuration: time + duration - at,
                            upward: to >= from)
            planned.append(.init(time: at, timeline: glyphs))
        }
        planned.append(.init(time: endTime, timeline: glyphs.captured(at: endTime)))
        checkpoints = planned
    }
}

/// Stable nullable readout: missing data fades to a dash, not a fabricated $0.
/// A restored quote retargets the retained visible wheels rather than recreating the view.
public struct NullableGlyphNumberTimeline: Sendable {
    private let role: GlyphNumberRole
    private let metrics: GlyphNumberMetrics
    private let format: GlyphNumberFormat
    private var numeric: InterpolatedGlyphNumberTimeline?
    private var target: Double?
    private var opacity: ScalarMotion
    private var changedAt: Double

    public init(value: Double?, role: GlyphNumberRole = .payout, metrics: GlyphNumberMetrics,
                format: GlyphNumberFormat = .currency, at time: Double = 0) {
        self.role = role; self.metrics = metrics; self.format = format
        target = value.flatMap { $0.isFinite ? $0 : nil }; changedAt = time
        if let target { numeric = .init(value: target, role: role, metrics: metrics, format: format, at: time) }
        let alpha = target == nil ? 0.0 : 1.0
        opacity = .init(from: alpha, to: alpha, start: time, duration: 0)
    }
    public var endTime: Double { max(numeric?.endTime ?? changedAt, opacity.start + opacity.duration) }
    public mutating func retarget(_ value: Double?, at time: Double, reduceMotion: Bool = false) {
        let next = value.flatMap { $0.isFinite ? $0 : nil }
        if reduceMotion { self = .init(value: next, role: role, metrics: metrics, format: format, at: time); return }
        guard next != target else { return }
        if let next {
            if numeric == nil { numeric = .init(value: next, role: role, metrics: metrics, format: format, at: time) }
            else { numeric?.retarget(next, at: time) }
        }
        if (target == nil) != (next == nil) {
            opacity = .init(from: opacity.value(at: time), to: next == nil ? 0 : 1,
                            start: time, duration: GlyphSpringConfiguration.payout.fadeDuration)
            changedAt = time
        }
        target = next
    }
    public func frame(at time: Double) -> GlyphNumberFrame {
        let alpha = opacity.value(at: time)
        let source = numeric?.frame(at: time)
        var layers = (source?.layers ?? []).compactMap { layer -> GlyphNumberLayer? in
            guard layer.opacity * alpha > 0.0001 else { return nil }
            return .init(id: layer.id, slot: layer.slot, glyph: layer.glyph, x: layer.x, y: layer.y,
                         opacity: layer.opacity * alpha, advance: layer.advance, kind: layer.kind)
        }
        let dashWidth = metrics.width("—")
        if 1 - alpha > 0.0001 {
            layers.append(.init(id: -1, slot: "unavailable", glyph: "—", x: 0, y: 0,
                                opacity: 1 - alpha, advance: dashWidth, kind: .stable))
        }
        return .init(text: target.map(format.string) ?? "—", value: target,
                     width: (source?.width ?? dashWidth) * alpha + dashWidth * (1 - alpha), layers: layers)
    }
}

/// A shared sampler waits for every wheel retargeted in the current source epoch.
struct GlyphNumberSamplingDeadline: Equatable, Sendable {
    var epoch: Double = 0
    var endTime: Double = 0

    mutating func include(_ next: Self) {
        if next.epoch > epoch { self = next }
        else if next.epoch == epoch { endTime = max(endTime, next.endTime) }
    }
}
