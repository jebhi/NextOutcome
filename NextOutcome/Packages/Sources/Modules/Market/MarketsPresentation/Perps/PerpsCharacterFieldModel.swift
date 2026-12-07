import Foundation

/// Local presentation state, not a price simulator. Ported from the saved official
/// Discover backdrop (144505 eK/ez, with slot/seed helpers from 99715).
/// UIKit only supplies measured font advance, visibility, and the display clock.
final class PerpsCharacterFieldModel {
    enum Metrics {
        static let height = 200.0
        /// Approved project-only coverage expansion; the source's font/pitch are unchanged.
        static let expandedHeight = 220.0
        static let fontSize = 10.0
        static let letterSpacing = 1.8
        static let rowHeight = 13.0
        static let originX = -3.0
        static let originY = -5.0
        static let rowShift = 3
        static let framesPerSecond = 30.0
        static let maximumDelta = 2.0 / framesPerSecond
        static let word = Array("POLY PERPS ")
        static let slotLength = word.count
        static let maximumLabelLength = 2 * slotLength - 1
        static let maskOpacity = [1.0, 0.98, 0.94, 0.87, 0.79, 0.68, 0.57, 0.45, 0.31, 0.16, 0.0]
        static let filler = Array("@#%&*+=?0123456789ABCDEFGHJKMNQRTUVWXZ")
        static let scramble = Array("POLYERS0123456789$#%&*+=/<>?!")
    }

    struct Eligibility: Equatable {
        var sceneActive = true
        var selectedRoot = true
        var discover = true
        var queryIsEmpty = true
        var pageVisible = true
        var fieldVisible = true
        var uncovered = true
        var reduceMotion = false
        var voiceOver = false

        var shouldAnimate: Bool {
            sceneActive && selectedRoot && discover && queryIsEmpty && pageVisible
                && fieldVisible && uncovered && !reduceMotion && !voiceOver
        }
    }

    /// changeRate is the domain's fractional rate, not percentage points.
    /// 932612 computes changePercent = (mark - p24h) / p24h * 100;
    /// eK's abs(changePercent) >= .05 therefore means a rate of .0005 (0.05%).
    struct QuoteCandidate: Equatable {
        let instrumentID: Int
        let ticker: String
        let changePercent: Double

        init?(instrumentID: Int, ticker: String, markPrice: Double?, changeRate: Double?, isLive: Bool = true) {
            let name = ticker.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isLive, !name.isEmpty, let markPrice, markPrice.isFinite, markPrice > 0,
                  let changeRate, changeRate.isFinite, changeRate > -1 else { return nil }
            let percentagePoints = changeRate * 100
            guard percentagePoints.isFinite, abs(percentagePoints) >= 0.05 else { return nil }
            self.instrumentID = instrumentID
            self.ticker = name
            self.changePercent = percentagePoints
        }

        func label(maximumLength: Int = Metrics.maximumLabelLength) -> String? {
            for decimals in [1, 0] {
                let magnitude = String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), decimals, abs(changePercent))
                let text = "\(ticker) \(changePercent >= 0 ? "+" : "-")\(magnitude)%"
                if text.count <= maximumLength { return text }
            }
            return nil
        }
    }

    struct Point: Equatable { var x: Double; var y: Double }
    struct Grid: Equatable {
        var width = 0.0
        var height = Metrics.height
        var advance = 0.0
        var rows = 0
        var columns = 0
        var slotsPerRow: Int { Int(ceil(Double(columns) / Double(Metrics.slotLength))) + 2 }
    }
    struct Seed: Equatable {
        let baseX: Double, baseY: Double, rangeX: Double, rangeY: Double
        let speedX: Double, speedY: Double, phaseX: Double, phaseY: Double
        let pulseSpeed: Double, pulsePhase: Double
    }
    struct SeedFrame { let point: Point; let light: Double }
    struct SlotKey: Hashable, Comparable {
        let row: Int
        /// Unshifted word ordinal; stable even when slotsPerRow changes on resize.
        let ordinal: Int
        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.row == rhs.row ? lhs.ordinal < rhs.ordinal : lhs.row < rhs.row
        }
    }
    enum Word: Equatable { case original, alternate, label }
    struct Slot: Equatable {
        var word = Word.original
        var target = Word.original
        var start = 0.0
        var end = 0.0
        var label: [Character] = []
        var holdUntil = 0.0
        var labelShownAt = 0.0
        var reservationID: Int?
        var reserved: Bool { word == .label || target == .label }
    }
    enum GlyphKind: Equatable { case word, scramble, label, pad, hidden }
    struct Cell: Equatable {
        let row: Int, column: Int
        let glyph: Character
        let kind: GlyphKind
        /// 0...63 are opaque theme shades; 64 is the source's skip sentinel.
        let shade: Int
    }
    struct PositionedGlyph: Equatable {
        let cell: Cell
        /// Baseline-independent origin. UIKit adds measured font ascent and pixel snapping.
        let origin: Point
    }
    struct GlyphBatch: Equatable {
        let shade: Int
        let isPad: Bool
        var glyphs: [PositionedGlyph] = []
        var alpha: Double { isPad ? 0.35 : 1 }
    }
    struct Checkpoint: Equatable {
        let elapsed: Double
        let randomState: UInt32
        let pendingBursts: Double
        let frameSerial: UInt64
        let nextReservationID: Int
        let slots: [SlotKey: Slot]
    }
    private struct CharacterKey: Hashable { let slot: SlotKey; let offset: Int }

    /// Same Mulberry32 arithmetic as the official area-seed generator. The web
    /// slot/scramble code uses Math.random; a separate fixed seed makes this port testable.
    private struct Random {
        var state: UInt32
        mutating func unit() -> Double {
            state &+= 0x6d2b79f5
            var value = (state ^ (state >> 15)) &* (1 | state)
            value = (value &+ ((value ^ (value >> 7)) &* (61 | value))) ^ value
            return Double(value ^ (value >> 14)) / 4_294_967_296
        }
        mutating func index(_ count: Int) -> Int { Int(unit() * Double(count)) }
    }

    private(set) var grid = Grid()
    private(set) var seeds: [Seed] = []
    private(set) var elapsed = 0.0
    private(set) var cells: [Cell] = []
    private(set) var drawBatches: [GlyphBatch] = (0..<128).map {
        GlyphBatch(shade: $0 / 2, isPad: $0 % 2 == 1)
    }
    private var seedFrames: [SeedFrame] = []
    private(set) var isPlaying = false
    private(set) var candidates: [QuoteCandidate] = []
    private var random: Random
    private var slots: [SlotKey: Slot] = [:]
    private var orderedKeys: [SlotKey] = []
    private var visibleKeys: [SlotKey] = []
    private var near: Set<SlotKey> = []
    private var nearBuffer: Set<SlotKey> = []
    private var pointer: Point?
    private var lastTimestamp: Double?
    private var pendingBursts = 0.0
    private var frameSerial: UInt64 = 0
    private var nextReservationID = 1
    private var scrambledCharacters: [CharacterKey: Character] = [:]
    private var nextScrambledCharacters: [CharacterKey: Character] = [:]

    init(seed: UInt32 = 0x50455250) { random = Random(state: seed) }

    var checkpoint: Checkpoint {
        .init(elapsed: elapsed, randomState: random.state, pendingBursts: pendingBursts,
              frameSerial: frameSerial, nextReservationID: nextReservationID, slots: slots)
    }
    var reservations: [SlotKey: Slot] { slots.filter { $0.value.reserved } }
    var occupiedVisibleSlots: Int { visibleKeys.filter { slots[$0]?.reserved == true }.count }
    var targetOccupiedSlots: Int {
        let ramp = Self.clamp((elapsed - 1.5) / 5)
        return Int((Double(grid.rows * Int(ceil(Double(grid.columns) / Double(Metrics.slotLength)))) * 0.25 * ramp).rounded())
    }

    func setCandidates(_ candidates: [QuoteCandidate]) {
        // Stable order keeps seeded selection independent of dictionary/socket order.
        self.candidates = candidates.sorted { $0.instrumentID < $1.instrumentID }
    }

    func setPlaybackActive(_ active: Bool) {
        guard active != isPlaying else { return }
        isPlaying = active
        // Wall-clock time while stopped must never age a transition or a label.
        lastTimestamp = nil
    }

    func setPointer(_ point: Point?) {
        pointer = point.flatMap {
            $0.x >= 0 && $0.x <= grid.width && $0.y >= 0 && $0.y <= grid.height ? $0 : nil
        }
    }

    func resize(width: Double, height: Double = Metrics.height, advance: Double) {
        guard width.isFinite, width > 0, height.isFinite, height > 0, advance.isFinite, advance > 0 else { return }
        let next = Grid(width: width, height: height, advance: advance,
                        rows: Int(ceil((height - Metrics.originY) / Metrics.rowHeight)),
                        columns: Int(ceil((width - Metrics.originX) / advance)))
        guard next != grid else { return }
        grid = next
        seeds = Self.makeSeeds(width: width, height: height)
        visibleKeys = []
        for row in 0..<grid.rows {
            let base = row * Metrics.rowShift / Metrics.slotLength
            for ordinal in base..<(base + grid.slotsPerRow) {
                let key = SlotKey(row: row, ordinal: ordinal)
                if slots[key] == nil { slots[key] = Slot() }
                visibleKeys.append(key)
            }
        }
        // Retain off-grid slots too: narrowing/rotating and returning must not replay.
        orderedKeys = slots.keys.sorted()
        rebuildCells(advanceRandom: false)
    }

    /// Returns true only for a new simulation frame. Repainting/theme/resize calls
    /// never consume RNG. The first resumed timestamp only establishes a clock origin.
    @discardableResult
    func tick(at timestamp: Double) -> Bool {
        guard isPlaying, timestamp.isFinite, grid.columns > 0 else { return false }
        guard let previous = lastTimestamp else { lastTimestamp = timestamp; return false }
        guard timestamp >= previous else { lastTimestamp = timestamp; return false }
        let delta = timestamp - previous
        guard delta + 0.000_001 >= 1 / Metrics.framesPerSecond else { return false }
        lastTimestamp = timestamp
        let step = min(delta, Metrics.maximumDelta)
        elapsed += step
        frameSerial &+= 1
        insertQuoteLabels()
        updatePointerTransitions()
        updateSwaps(delta: step)
        rebuildCells(advanceRandom: true)
        return true
    }

    /// Production contiguous reservation path, also directly exercised by tests.
    @discardableResult
    func reserveLabel(_ text: String, row: Int, column: Int, holdDuration: Double) -> Bool {
        let characters = Array(text)
        guard !characters.isEmpty, characters.count <= Metrics.maximumLabelLength,
              row >= 0, row < grid.rows, column >= 0, column < grid.columns,
              holdDuration.isFinite, holdDuration >= 0 else { return false }
        let count = Int(ceil(Double(characters.count + 1) / Double(Metrics.slotLength)))
        let first = key(row: row, column: column)
        let startColumn = columnStart(first)
        guard startColumn >= 0, startColumn + count * Metrics.slotLength <= grid.columns else { return false }
        let keys = (0..<count).map { SlotKey(row: row, ordinal: first.ordinal + $0) }
        guard keys.allSatisfy({ slots[$0].map { !$0.reserved && $0.end == 0 } == true }) else { return false }
        let padding = (count * Metrics.slotLength - characters.count) / 2
        let padded = Array(repeating: Character("\u{00a0}"), count: padding) + characters
            + Array(repeating: Character("\u{00a0}"), count: count * Metrics.slotLength - padding - characters.count)
        let reservationID = nextReservationID
        nextReservationID += 1
        var shownAt = elapsed
        for (offset, key) in keys.enumerated() {
            beginSwap(key, target: .label, start: elapsed + Double(offset) * 0.06)
            slots[key]?.label = Array(padded[(offset * Metrics.slotLength)..<((offset + 1) * Metrics.slotLength)])
            slots[key]?.reservationID = reservationID
            shownAt = max(shownAt, slots[key]?.end ?? elapsed)
        }
        for key in keys {
            slots[key]?.labelShownAt = shownAt
            slots[key]?.holdUntil = shownAt + holdDuration
        }
        return true
    }

    static func labelHighlight(age: Double) -> Double {
        let decay = max(0, age - 1.5) / 4
        return decay >= 1 ? 0 : 0.65 * (1 - smoothstep(decay))
    }

    static func makeSeeds(width: Double, height: Double) -> [Seed] {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return [] }
        let count = min(26, max(4, Int((width * height / 6500).rounded())))
        var random = Random(state: UInt32(7919 * count))
        let stride = width / Double(count)
        let tau = 2 * Double.pi
        return (0..<count).map { index in
            Seed(baseX: (Double(index) + 0.5 + (random.unit() - 0.5) * 0.6) * stride,
                 baseY: random.unit() * height,
                 rangeX: stride * (0.35 + 0.3 * random.unit()), rangeY: height * (0.25 + 0.25 * random.unit()),
                 speedX: 0.12 + 0.18 * random.unit(), speedY: 0.1 + 0.16 * random.unit(),
                 phaseX: random.unit() * tau, phaseY: random.unit() * tau,
                 pulseSpeed: 0.3 + 0.45 * random.unit(), pulsePhase: random.unit() * tau)
        }
    }

    static func nearestLight(_ seeds: [SeedFrame], at point: Point) -> Double {
        var nearest = Double.infinity, second = Double.infinity, light = 0.0
        for seed in seeds {
            let dx = seed.point.x - point.x, dy = seed.point.y - point.y
            let distance = dx * dx + dy * dy
            if distance < nearest { second = nearest; nearest = distance; light = seed.light }
            else if distance < second { second = distance }
        }
        guard nearest.isFinite else { return 0 }
        return light * smoothstep((sqrt(second) - sqrt(nearest)) / 10)
    }

    private func key(row: Int, column: Int) -> SlotKey {
        .init(row: row, ordinal: (column + row * Metrics.rowShift) / Metrics.slotLength)
    }
    private func columnStart(_ key: SlotKey) -> Int { key.ordinal * Metrics.slotLength - key.row * Metrics.rowShift }
    private func sourceIndex(_ key: SlotKey) -> Int {
        key.row * grid.slotsPerRow + key.ordinal - key.row * Metrics.rowShift / Metrics.slotLength
    }
    private static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    private static func smoothstep(_ value: Double) -> Double {
        let t = clamp(value)
        return t * t * (3 - 2 * t)
    }

    @discardableResult
    private func beginSwap(_ key: SlotKey, target: Word, start: Double) -> Bool {
        guard var slot = slots[key], slot.end == 0 else { return false }
        slot.target = target
        slot.start = start
        slot.end = start + 0.2 + random.unit() * (0.42 - 0.2)
        slots[key] = slot
        return true
    }

    private func insertQuoteLabels() {
        var remaining = targetOccupiedSlots - occupiedVisibleSlots
        guard remaining > 0, !candidates.isEmpty else { return }
        let ramp = Self.clamp((elapsed - 1.5) / 5)
        let clusterHeight = min(3, grid.rows)
        let firstRow = random.index(grid.rows - clusterHeight + 1)
        let column = random.index(grid.columns)
        for offset in 0..<min(remaining, clusterHeight) {
            var label: String?
            for _ in 0..<6 {
                if let text = candidates[random.index(candidates.count)].label() { label = text; break }
            }
            guard let label else { return }
            let row = firstRow + offset
            let minimumHold = ramp < 1 ? 4.0 : 8.0
            let hold = minimumHold + random.unit() * (16 - minimumHold)
            let needed = Int(ceil(Double(label.count + 1) / Double(Metrics.slotLength)))
            // The web's discrete attempts can overshoot its target. Keep the native
            // reservation cap exact without splitting a ticker across unrelated slots.
            guard needed <= remaining else { continue }
            if reserveLabel(label, row: row, column: column, holdDuration: hold) { remaining -= needed }
        }
    }

    private func updatePointerTransitions() {
        nearBuffer.removeAll(keepingCapacity: true)
        if let pointer {
            let halfWidth = grid.advance * Double(Metrics.slotLength) / 2
            for key in visibleKeys {
                let x = Metrics.originX + (Double(columnStart(key)) + Double(Metrics.slotLength) / 2) * grid.advance
                let y = Metrics.originY + Double(key.row) * Metrics.rowHeight + Metrics.rowHeight / 2
                let dx = max(0, abs(pointer.x - x) - halfWidth)
                let dy = max(0, abs(pointer.y - y) - Metrics.rowHeight / 2)
                if dx * dx + dy * dy <= 50 * 50 {
                    nearBuffer.insert(key)
                    if !near.contains(key), let word = slots[key]?.word { beginSwap(key, target: word, start: elapsed) }
                }
            }
        }
        swap(&near, &nearBuffer)
    }

    private func updateSwaps(delta: Double) {
        pendingBursts += min(0.1, max(0, delta)) * Double(grid.rows * grid.columns) / 2400
        while pendingBursts >= 1 {
            pendingBursts -= 1
            let height = 1 + random.index(min(3, grid.rows)), width = 1 + random.index(3)
            let row = random.index(grid.rows - height + 1), column = random.index(grid.columns)
            let target: Word = slots[key(row: row, column: column)]?.word == .alternate ? .original : .alternate
            for currentRow in row..<(row + height) {
                let first = key(row: currentRow, column: column)
                let base = currentRow * Metrics.rowShift / Metrics.slotLength
                for offset in 0..<width {
                    let key = SlotKey(row: currentRow, ordinal: first.ordinal + offset)
                    guard key.ordinal < base + grid.slotsPerRow, slots[key]?.reserved == false else { continue }
                    let start = elapsed + Double(offset) * 0.06 + 0.12 * random.unit()
                    beginSwap(key, target: target, start: start)
                }
            }
        }
        for key in orderedKeys {
            guard var slot = slots[key] else { continue }
            if slot.end > 0, elapsed >= slot.end + 0.02 * Double(Metrics.slotLength) {
                slot.word = slot.target
                slot.end = 0
                if slot.word != .label {
                    slot.label = []
                    slot.reservationID = nil
                    slot.holdUntil = 0
                    slot.labelShownAt = 0
                }
                slots[key] = slot
            }
            if slot.word == .label, slot.end == 0, elapsed >= slot.holdUntil {
                beginSwap(key, target: .original, start: elapsed)
            }
        }
    }

    private func rebuildCells(advanceRandom: Bool) {
        seedFrames.removeAll(keepingCapacity: true)
        for seed in seeds {
            let pulse = 0.5 + 0.5 * sin(elapsed * seed.pulseSpeed + seed.pulsePhase)
            seedFrames.append(.init(point: .init(x: seed.baseX + seed.rangeX * sin(elapsed * seed.speedX + seed.phaseX),
                                                 y: seed.baseY + seed.rangeY * sin(elapsed * seed.speedY + seed.phaseY)),
                                    light: pulse * pulse * pulse))
        }
        let ramp = 0.18 * Self.smoothstep(elapsed / 1.6)
        cells.removeAll(keepingCapacity: true)
        cells.reserveCapacity(grid.rows * grid.columns)
        for index in drawBatches.indices { drawBatches[index].glyphs.removeAll(keepingCapacity: true) }
        nextScrambledCharacters.removeAll(keepingCapacity: true)
        for row in 0..<grid.rows {
            for column in 0..<grid.columns {
                let key = key(row: row, column: column)
                guard let slot = slots[key] else { continue }
                let offset = (column + Metrics.rowShift * row) % Metrics.slotLength
                let sample: (Character, GlyphKind)
                if slot.end > 0, elapsed >= slot.start + 0.01 * Double(offset), elapsed < slot.end + 0.02 * Double(offset) {
                    let characterKey = CharacterKey(slot: key, offset: offset)
                    let glyph: Character
                    if advanceRandom { glyph = Metrics.scramble[random.index(Metrics.scramble.count)] }
                    else { glyph = scrambledCharacters[characterKey] ?? Metrics.scramble[(sourceIndex(key) * 7 + offset * 3) % Metrics.scramble.count] }
                    nextScrambledCharacters[characterKey] = glyph
                    sample = (glyph, .scramble)
                } else {
                    let word = slot.end > 0 && elapsed >= slot.end + 0.02 * Double(offset) ? slot.target : slot.word
                    if word == .label, offset < slot.label.count {
                        let glyph = slot.label[offset]
                        sample = glyph == "\u{00a0}" ? (Metrics.filler[(sourceIndex(key) * 7 + offset * 3) % Metrics.filler.count], .pad) : (glyph, .label)
                    } else {
                        let glyph = Metrics.word[offset]
                        sample = (glyph, glyph == " " ? .hidden : .word)
                    }
                }
                let point = Point(x: Metrics.originX + (Double(column) + 0.5) * grid.advance,
                                  y: Metrics.originY + (Double(row) + 0.5) * Metrics.rowHeight)
                let highlight = sample.1 == .label ? Self.labelHighlight(age: elapsed - slot.labelShownAt) : 0
                let light = max(Self.nearestLight(seedFrames, at: point) * ramp, sample.1 == .scramble ? 0.5 : 0, highlight)
                let shade = sample.1 == .hidden || sample.0 == " " ? 64 : sample.1 == .pad ? 0 : min(63, Int((63 * light).rounded()))
                let cell = Cell(row: row, column: column, glyph: sample.0, kind: sample.1, shade: shade)
                cells.append(cell)
                if shade < 64 {
                    let bucket = shade * 2 + (sample.1 == .pad ? 1 : 0)
                    drawBatches[bucket].glyphs.append(.init(cell: cell,
                        origin: .init(x: Metrics.originX + Double(column) * grid.advance,
                                      y: Metrics.originY + Double(row) * Metrics.rowHeight)))
                }
            }
        }
        swap(&scrambledCharacters, &nextScrambledCharacters)
    }
}
