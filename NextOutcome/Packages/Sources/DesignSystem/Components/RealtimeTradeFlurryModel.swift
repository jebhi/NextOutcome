import Foundation

/// An actual executed notional supplied by a domain adapter, never a quote tick or share count.
public struct RealtimeTradeFlurryEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let timestamp: TimeInterval
    public let amountUSD: Double
    public let formattedAmount: String?
    public let isBuy: Bool
    public let sideIsKnown: Bool
    public init(id: String, timestamp: TimeInterval, amountUSD: Double, isBuy: Bool,
                sideIsKnown: Bool = true, formattedAmount: String? = nil) {
        self.id = id; self.timestamp = timestamp; self.amountUSD = amountUSD; self.isBuy = isBuy; self.sideIsKnown = sideIsKnown
        self.formattedAmount = formattedAmount
    }
    public var isValid: Bool { !id.isEmpty && timestamp.isFinite && timestamp > 0 && amountUSD.isFinite && amountUSD > 0 }

    private static let dollarFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .currency
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    /// The native text overlay adds its own leading plus sign.
    public static func buyAmountText(_ notional: Decimal) -> String? {
        guard !notional.isNaN, notional > 0 else { return nil }
        var value = notional
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .bankers)
        return dollarFormatter.string(from: NSDecimalNumber(decimal: rounded))
    }
}

public enum RealtimeTradeFlurryStyle: Equatable, Sendable {
    case pill, stacked, text
}

public struct RealtimeTradeFlurryTimeline: Equatable, Sendable {
    public struct TextTransition: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case insertion, reorder, removal }
        public let kind: Kind
        /// Uptime in the same time domain as prune(at:).
        public let startedAt: Double
        public let targetY: Double
        public let targetOpacity: Double
        public let targetScale: Double
    }
    public struct Layer: Identifiable, Equatable, Sendable {
        public let event: RealtimeTradeFlurryEvent
        public let y: Double
        public let opacity: Double
        public let scale: Double
        public fileprivate(set) var rotationDegrees: Double = 0
        public fileprivate(set) var textTransition: TextTransition? = nil
        public var id: String { event.id }
    }
    private struct StackMotion: Equatable, Sendable {
        let from: Double
        let to: Double
        let start: Double
        func value(at time: Double) -> Double {
            from + (to - from) * RealtimeTradeFlurryTimeline.ease((time - start) / 0.22)
        }
    }
    private struct Entry: Equatable, Sendable {
        let event: RealtimeTradeFlurryEvent
        let began: Double
        var motion: StackMotion? = nil
        var departure: Double? = nil
    }
    public let lifetime: Double
    public let maximumVisible: Int
    public let style: RealtimeTradeFlurryStyle
    /// Allows a live chart to animate fresh fills already present when its feed first loads.
    public let showsRecentSnapshot: Bool
    public private(set) var revision: UInt64 = 0
    private var contextID: String?
    private var seeded = false
    private var seen: [String: Double] = [:]
    private var entries: [Entry] = []
    private var text: TextFlurryQueue
    private var clock = 0.0
    private var activeTimeOrigin = 0.0
    private var lastTimestamp: Double?
    private var active = false
    public var hasEntries: Bool { !entries.isEmpty || text.hasEntries }

    /// For text, lifetime is the hold time before the exit transition begins.
    public init(style: RealtimeTradeFlurryStyle = .pill, lifetime: Double? = nil, maximumVisible: Int? = nil,
                showsRecentSnapshot: Bool = false, textRowSpacing: Double = 22) {
        self.style = style
        text = TextFlurryQueue(rowSpacing: textRowSpacing.isFinite && textRowSpacing > 0 ? textRowSpacing : 22)
        self.showsRecentSnapshot = showsRecentSnapshot
        let defaults: (lifetime: Double, maximumVisible: Int)
        switch style {
        case .pill: defaults = (2.4, 4)
        case .stacked: defaults = (4.5, 5)
        case .text: defaults = (3, 6)
        }
        self.lifetime = max(0.1, lifetime ?? defaults.lifetime)
        self.maximumVisible = max(1, maximumVisible ?? defaults.maximumVisible)
    }

    public mutating func ingest(_ events: [RealtimeTradeFlurryEvent], contextID: String,
                                at time: Double, referenceTime: Double, isActive: Bool) {
        if self.contextID != contextID {
            self.contextID = contextID; seeded = false; seen = [:]; entries = []; text.reset()
            clock = 0; lastTimestamp = nil; active = false; revision &+= 1
        }
        advance(at: time)
        if active != isActive {
            active = isActive; lastTimestamp = isActive && time.isFinite ? time : nil
            if isActive && time.isFinite { activeTimeOrigin = time - clock }
            if !isActive { entries = []; text.reset(); revision &+= 1 }
        }
        let valid = events.filter(\.isValid).sorted {
            $0.timestamp == $1.timestamp ? $0.id < $1.id : $0.timestamp < $1.timestamp
        }
        if showsRecentSnapshot && !seeded && !isActive { return }
        if !seeded && style != .stacked && !showsRecentSnapshot {
            guard !valid.isEmpty else { return }
            for event in valid { seen[event.id] = event.timestamp }
            seeded = true
            return
        }
        // An empty update must not consume the first snapshot before visibility settles.
        if !valid.isEmpty { seeded = true }
        for event in valid {
            guard seen[event.id] == nil else { continue }
            // A five-second public feed may contain older trades; only fresh events become motion.
            guard isActive, referenceTime.isFinite, event.timestamp <= referenceTime + 2,
                  referenceTime - event.timestamp <= 15 else {
                seen[event.id] = event.timestamp
                continue
            }
            switch style {
            case .text:
                text.enqueue(event, at: clock)
            case .stacked:
                for index in entries.indices {
                    guard let motion = entries[index].motion else { continue }
                    let target = motion.to - 26
                    entries[index].motion = .init(from: motion.value(at: clock), to: target, start: clock)
                    if target < 0, entries[index].departure == nil { entries[index].departure = clock }
                }
                let bottom = Double(maximumVisible - 1) * 26
                entries.append(Entry(event: event, began: clock, motion: .init(from: bottom + 26, to: bottom, start: clock)))
            case .pill:
                entries.append(Entry(event: event, began: clock))
            }
            seen[event.id] = event.timestamp
            revision &+= 1
        }
        if style == .text { advanceText() }
        entries.removeAll { clock - $0.began >= lifetime || (style == .stacked && $0.departure.map { clock - $0 >= 0.37 } == true) }
        if style == .pill { entries = Array(entries.suffix(maximumVisible)) }
        if seen.count > 512 {
            let retained = seen.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(512)
            seen = Dictionary(uniqueKeysWithValues: retained.map { ($0.key, $0.value) })
        }
    }

    public func layers(at time: Double, reduceMotion: Bool = false) -> [Layer] {
        let now = presentationTime(at: time)
        if style == .text { return text.layers(at: now, reduceMotion: reduceMotion, uptimeOrigin: activeTimeOrigin) }
        return entries.enumerated().compactMap { index, entry in
            let age = max(0, now - entry.began)
            guard age < lifetime else { return nil }
            if reduceMotion {
                let y = style == .stacked ? (entry.motion?.to ?? 0) : Double(index) * 24
                guard y >= 0 else { return nil }
                return Layer(event: entry.event, y: y, opacity: 1, scale: 1)
            }
            let enter = Self.ease(age / 0.18)
            let fade = min(1, max(0, (lifetime - age) / 0.45))
            if style == .stacked {
                let y = entry.motion?.value(at: now) ?? 0
                let bottom = Double(maximumVisible - 1) * 26
                let edge = min(1, max(0, (y + 26) / 26), max(0, (bottom + 26 - y) / 26))
                let departing = entry.departure.map { max(0, 1 - (now - $0) / 0.37) } ?? 1
                let opacity = enter * fade * edge * departing
                guard opacity > 0.000001 else { return nil }
                return Layer(event: entry.event, y: y, opacity: opacity, scale: 1)
            }
            return Layer(event: entry.event, y: Double(index) * 24 - age * 3 + (1 - enter) * 12,
                         opacity: enter * fade, scale: 0.94 + 0.06 * enter)
        }
    }
    public func remaining(at time: Double) -> Double {
        let now = presentationTime(at: time)
        if style == .text { return text.remaining(at: now) }
        return entries.map { max(0, lifetime - (now - $0.began)) }.min() ?? 0
    }
    public mutating func prune(at time: Double) {
        advance(at: time)
        if style == .text { advanceText(); return }
        let previousCount = entries.count
        entries.removeAll { clock - $0.began >= lifetime || (style == .stacked && $0.departure.map { clock - $0 >= 0.37 } == true) }
        if entries.count != previousCount { revision &+= 1 }
    }
    private mutating func advanceText() {
        if text.advance(to: clock, lifetime: lifetime, maximumVisible: maximumVisible) { revision &+= 1 }
    }
    private mutating func advance(at time: Double) {
        guard time.isFinite else { return }
        if active, let lastTimestamp { clock += max(0, time - lastTimestamp) }
        lastTimestamp = active ? time : nil
    }
    private func presentationTime(at time: Double) -> Double {
        clock + (active && time.isFinite ? max(0, time - (lastTimestamp ?? time)) : 0)
    }
    private static func ease(_ progress: Double) -> Double {
        let p = min(1, max(0, progress)); return 1 - pow(1 - p, 3)
    }
}

private struct TextFlurryQueue: Equatable, Sendable {
    private static let admissionInterval = 0.15
    let rowSpacing: Double
    private static let moveDuration = 0.30
    private static let exitDuration = 0.25
    private static let pendingLimit = 7
    private struct Admission: Equatable, Sendable {
        let event: RealtimeTradeFlurryEvent
        let received: Double
    }

    private struct Pose: Equatable, Sendable {
        var y: Double
        var opacity: Double
        var scale: Double

        func interpolated(to end: Self, by progress: Double) -> Self {
            .init(y: y + (end.y - y) * progress,
                  opacity: opacity + (end.opacity - opacity) * progress,
                  scale: scale + (end.scale - scale) * progress)
        }
    }

    private struct Row: Equatable, Sendable {
        let event: RealtimeTradeFlurryEvent
        let rotationDegrees: Double
        var exitAt: Double
        var exiting = false
        var movedAt: Double
        var rearrangingAfterRemoval = false
        var from = Pose(y: 24, opacity: 0, scale: 0.5)
        var to = Pose(y: 0, opacity: 1, scale: 1)

        func movingPose(at time: Double) -> Pose {
            let age = max(0, time - movedAt)
            guard age < moveDuration else { return to }
            let damping = rearrangingAfterRemoval ? 0.85 : 0.78
            let velocity = rearrangingAfterRemoval ? 0.0 : 0.8
            // Approximate sampling for clock tests and late frames. UIKit drives the on-screen spring.
            let decay = -log(0.001) / moveDuration
            let frequency = decay * sqrt(1 - damping * damping) / damping
            let response = exp(-decay * age) * (cos(frequency * age) + (decay - velocity) / frequency * sin(frequency * age))
            return from.interpolated(to: to, by: 1 - response)
        }

        mutating func place(rank: Int, count: Int, rowSpacing: Double, at time: Double, afterRemoval: Bool) {
            let target = Pose(y: -Double(rank) * rowSpacing,
                              opacity: 1 - 0.75 * Double(rank) / Double(max(1, count - 1)), scale: 1)
            guard target != to else { return }
            from = movingPose(at: time)
            movedAt = time
            to = target
            rearrangingAfterRemoval = afterRemoval
        }

        func layer(at time: Double, reduceMotion: Bool, uptimeOrigin: Double) -> RealtimeTradeFlurryTimeline.Layer? {
            let pose: Pose
            var target = to
            var startedAt = movedAt
            var kind: RealtimeTradeFlurryTimeline.TextTransition.Kind = rearrangingAfterRemoval ? .reorder : .insertion
            if reduceMotion {
                guard time < exitAt else { return nil }
                pose = to
            } else if time < exitAt {
                pose = movingPose(at: time)
            } else {
                guard time < exitAt + exitDuration else { return nil }
                let origin = movingPose(at: exitAt)
                target = Pose(y: origin.y - 10 * origin.scale, opacity: 0, scale: origin.scale * 0.7)
                startedAt = exitAt
                kind = .removal
                let p = (time - exitAt) / exitDuration
                pose = origin.interpolated(to: target, by: TextFlurryQueue.easeIn(p))
            }
            return .init(event: event, y: pose.y, opacity: min(1, max(0, pose.opacity)), scale: pose.scale,
                         rotationDegrees: rotationDegrees,
                         textTransition: .init(kind: kind, startedAt: uptimeOrigin + startedAt, targetY: target.y,
                                               targetOpacity: target.opacity, targetScale: target.scale))
        }
    }

    private var rows: [Row] = []
    private var pending: [Admission] = []
    private var nextAdmission = 0.0
    var hasEntries: Bool { !rows.isEmpty || !pending.isEmpty }

    init(rowSpacing: Double) { self.rowSpacing = rowSpacing }
    mutating func reset() { self = Self(rowSpacing: rowSpacing) }

    mutating func enqueue(_ event: RealtimeTradeFlurryEvent, at now: Double) {
        // REST polls overlap. Keep trimmed IDs in the timeline's seen set across snapshots.
        if pending.count == Self.pendingLimit { pending.removeFirst() }
        pending.append(Admission(event: event, received: now))
    }

    private mutating func admit(_ admission: Admission, at time: Double, lifetime: Double, maximumVisible: Int) {
        if rows.lazy.filter({ !$0.exiting }).count >= maximumVisible,
           let oldest = rows.firstIndex(where: { !$0.exiting }) {
            rows[oldest].exitAt = time
            rows[oldest].exiting = true
        }
        let rotation = Double(UInt(bitPattern: admission.event.id.hashValue)) / Double(UInt.max) * 8 - 4
        rows.append(Row(event: admission.event, rotationDegrees: rotation, exitAt: time + lifetime, movedAt: time))
        nextAdmission = time + Self.admissionInterval
        arrange(at: time, afterRemoval: false)
    }

    private mutating func arrange(at time: Double, afterRemoval: Bool) {
        let active = rows.indices.filter { !rows[$0].exiting }
        for (rank, index) in active.reversed().enumerated() {
            rows[index].place(rank: rank, count: active.count, rowSpacing: rowSpacing, at: time, afterRemoval: afterRemoval)
        }
    }

    private var deadline: Double {
        var next = Double.infinity
        if let first = pending.first {
            next = max(first.received, nextAdmission)
        }
        for row in rows { next = min(next, row.exiting ? row.exitAt + Self.exitDuration : row.exitAt) }
        return next
    }

    mutating func advance(to now: Double, lifetime: Double, maximumVisible: Int) -> Bool {
        var changed = false
        var time = deadline
        // Process every scheduled boundary at its original time even after a late wake.
        while time <= now {
            rows.removeAll { $0.exitAt + Self.exitDuration <= time }
            var activeRowsChanged = false
            for index in rows.indices where !rows[index].exiting && rows[index].exitAt <= time {
                rows[index].exiting = true
                activeRowsChanged = true
            }
            if activeRowsChanged { arrange(at: time, afterRemoval: true) }
            if let first = pending.first, max(first.received, nextAdmission) <= time {
                pending.removeFirst()
                admit(first, at: time, lifetime: lifetime, maximumVisible: maximumVisible)
            }
            changed = true
            time = deadline
        }
        return changed
    }

    func layers(at time: Double, reduceMotion: Bool, uptimeOrigin: Double) -> [RealtimeTradeFlurryTimeline.Layer] {
        rows.compactMap { $0.layer(at: time, reduceMotion: reduceMotion, uptimeOrigin: uptimeOrigin) }
    }

    func remaining(at time: Double) -> Double {
        let deadline = self.deadline
        return deadline.isFinite ? max(0, deadline - time) : 0
    }

    private static func easeIn(_ progress: Double) -> Double {
        if progress <= 0 { return 0 }
        var lower = 0.0
        var upper = 1.0
        for _ in 0..<16 {
            let t = (lower + upper) * 0.5
            let x = 3 * (1 - t) * (1 - t) * t * 0.42 + t * t * (3 - 2 * t)
            if x < progress { lower = t } else { upper = t }
        }
        return upper * upper * (3 - 2 * upper)
    }
}
