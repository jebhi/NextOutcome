import SwiftUI

enum GlyphNumberViewLayout: Equatable {
    case number(width: CGFloat?, alignment: HorizontalAlignment)
    case currency(maximumWidth: CGFloat?, expands: Bool, showsCursor: Bool)
}

#if canImport(UIKit)
import UIKit

/// A quote pair owns one target epoch and samples all of its labels on one UIKit update.
@MainActor
final class GlyphNumberDisplayClock {
    private(set) var target = Date().timeIntervalSinceReferenceDate
    private var participants: [ObjectIdentifier: WeakGlyphNumberView] = [:]
    private weak var driverView: UIKitGlyphNumberView?
    private var updateLink: UIUpdateLink?

    func beginUpdate() { target = Date().timeIntervalSinceReferenceDate }

    func attach(_ view: UIKitGlyphNumberView) {
        participants[ObjectIdentifier(view)] = WeakGlyphNumberView(view)
        reconcile()
    }

    func detach(_ view: UIKitGlyphNumberView) {
        participants[ObjectIdentifier(view)] = nil
        reconcile()
    }

    func reconcile() {
        participants = participants.filter { $0.value.view != nil }
        let now = Date().timeIntervalSinceReferenceDate
        let nextDriver = driverView.flatMap {
            participants[ObjectIdentifier($0)] != nil && $0.needsFrames(at: now) ? $0 : nil
        }
            ?? participants.values.compactMap(\.view).first { $0.needsFrames(at: now) }
        guard let nextDriver else {
            updateLink?.isEnabled = false
            updateLink = nil
            driverView = nil
            return
        }
        if driverView !== nextDriver {
            updateLink?.isEnabled = false
            driverView = nextDriver
            updateLink = UIUpdateLink(view: nextDriver) { [weak self] _, _ in self?.step() }
            updateLink?.preferredFrameRateRange = .init(minimum: 30, maximum: 120, preferred: 60)
            updateLink?.requiresContinuousUpdates = true
        }
        updateLink?.isEnabled = true
    }

    private func step() {
        let sample = Date().timeIntervalSinceReferenceDate
        for participant in participants.values {
            participant.view?.render(at: sample)
        }
        reconcile()
    }
}

@MainActor
private final class WeakGlyphNumberView {
    weak var view: UIKitGlyphNumberView?
    init(_ view: UIKitGlyphNumberView) { self.view = view }
}

struct GlyphNumberViewConfiguration {
    let input: GlyphNumberInput
    let role: GlyphNumberRole
    let format: GlyphNumberFormat
    let metrics: GlyphNumberMetrics
    let font: UIFont
    let layout: GlyphNumberViewLayout
    var decimalSeparator = "."
    var groupingSeparator = ","
    var allowsOverflow = false
    var reduceMotion = false
    var active = true
    var color: UIColor = .white
    var glyphColor: ((GlyphNumberLayer) -> UIColor)?
    var valueColor: ((Double) -> UIColor)?
    var cursorColor: UIColor = .label
}

struct UIKitGlyphNumberRenderer: UIViewRepresentable {
    let configuration: GlyphNumberViewConfiguration
    var sharedClock: GlyphNumberDisplayClock?

    func makeUIView(context: Context) -> UIKitGlyphNumberView { UIKitGlyphNumberView() }

    func updateUIView(_ view: UIKitGlyphNumberView, context: Context) {
        view.update(configuration, sharedClock: sharedClock)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIKitGlyphNumberView, context: Context) -> CGSize? {
        uiView.preferredSize(proposedWidth: proposal.width)
    }

    static func dismantleUIView(_ view: UIKitGlyphNumberView, coordinator: Void) { view.stop() }
}

@MainActor
final class UIKitGlyphNumberView: UIView {
    private let clippedContent = UIView()
    private let overflowContent = UIView()
    private let cursor = CALayer()
    private var labels: [Int: UILabel] = [:]
    private let localClock = GlyphNumberDisplayClock()
    private var displayClock: GlyphNumberDisplayClock?
    private var configuration: GlyphNumberViewConfiguration?
    private var textTimeline: GlyphNumberTimeline?
    private var numericTimeline: InterpolatedGlyphNumberTimeline?
    private var nullableTimeline: NullableGlyphNumberTimeline?
    private var currentFrame: GlyphNumberFrame?
    private var renderedFont: UIFont?
    private var renderedScale: CGFloat = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = false
        clippedContent.isUserInteractionEnabled = false
        overflowContent.isUserInteractionEnabled = false
        overflowContent.clipsToBounds = false
        addSubview(clippedContent)
        addSubview(overflowContent)
        layer.addSublayer(cursor)
        NotificationCenter.default.addObserver(self, selector: #selector(reduceMotionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:).") }

    deinit { NotificationCenter.default.removeObserver(self) }

    private var endTime: Double {
        nullableTimeline?.endTime ?? numericTimeline?.endTime ?? textTimeline?.endTime ?? 0
    }

    func update(_ next: GlyphNumberViewConfiguration, sharedClock: GlyphNumberDisplayClock?) {
        let previous = configuration
        let previousSize = intrinsicContentSize
        let now = Date().timeIntervalSinceReferenceDate
        let targetTime = sharedClock?.target ?? now
        let reduced = next.reduceMotion || UIAccessibility.isReduceMotionEnabled || !next.active || window == nil
        let needsReset = previous == nil || previous?.role != next.role || previous?.format != next.format
            || previous?.metrics != next.metrics || previous?.decimalSeparator != next.decimalSeparator
            || previous?.groupingSeparator != next.groupingSeparator || previous?.input.kind != next.input.kind
        configuration = next
        if needsReset {
            reset(at: now)
        } else if previous?.input != next.input || reduced {
            retarget(at: reduced ? now : targetTime, reduceMotion: reduced)
        }
        renderedFont = nil
        let nextClock = sharedClock ?? localClock
        if displayClock !== nextClock {
            displayClock?.detach(self)
            displayClock = nextClock
        }
        render(at: now)
        if intrinsicContentSize != previousSize { invalidateIntrinsicContentSize() }
        nextClock.attach(self)
    }

    private func reset(at time: Double) {
        guard let configuration else { return }
        textTimeline = nil
        numericTimeline = nil
        nullableTimeline = nil
        switch configuration.input {
        case .text(let text):
            textTimeline = .init(text: text, role: configuration.role, metrics: configuration.metrics, at: time,
                                 decimalSeparator: configuration.decimalSeparator, groupingSeparator: configuration.groupingSeparator)
        case .value(let value):
            numericTimeline = .init(value: value, role: configuration.role, metrics: configuration.metrics,
                                    format: configuration.format, at: time)
        case .nullable(let value):
            nullableTimeline = .init(value: value, role: configuration.role, metrics: configuration.metrics,
                                     format: configuration.format, at: time)
        }
    }

    private func retarget(at time: Double, reduceMotion: Bool) {
        guard let configuration else { return }
        switch configuration.input {
        case .text(let text): textTimeline?.retarget(text, at: time, reduceMotion: reduceMotion)
        case .value(let value): numericTimeline?.retarget(value, at: time, reduceMotion: reduceMotion)
        case .nullable(let value): nullableTimeline?.retarget(value, at: time, reduceMotion: reduceMotion)
        }
    }

    func needsFrames(at time: Double) -> Bool {
        guard let configuration else { return false }
        return configuration.active && !configuration.reduceMotion && !UIAccessibility.isReduceMotionEnabled
            && window != nil && time < endTime
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            retarget(at: Date().timeIntervalSinceReferenceDate, reduceMotion: true)
            render(at: endTime)
        }
        else { render(at: Date().timeIntervalSinceReferenceDate) }
        displayClock?.reconcile()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutGlyphs()
        displayClock?.reconcile()
    }

    override var intrinsicContentSize: CGSize { preferredSize(proposedWidth: nil) }

    func preferredSize(proposedWidth: CGFloat?) -> CGSize {
        guard let configuration, let currentFrame else { return .zero }
        let proposedWidth = proposedWidth.flatMap { $0.isFinite ? max(0, $0) : nil }
        let measured = currentFrame.intrinsicWidth(allowsAmountDeletionOverflow: configuration.role == .amount)
        let width: CGFloat
        switch configuration.layout {
        case .number(let explicit, _):
            width = explicit.flatMap { $0.isFinite ? max(0, $0) : nil } ?? CGFloat(measured)
        case .currency(let maximum, let expands, let showsCursor):
            let available = expands ? proposedWidth : maximum
            let fitted = CurrencyInputLayout.resolve(textWidth: measured,
                availableWidth: available.map(Double.init) ?? .infinity, showsCursor: showsCursor)
            width = expands ? proposedWidth ?? CGFloat(fitted.width) : CGFloat(fitted.width)
        }
        return .init(width: max(0, width), height: CGFloat(configuration.metrics.lineHeight))
    }

    func render(at time: Double) {
        let previousSize = intrinsicContentSize
        currentFrame = nullableTimeline?.frame(at: time) ?? numericTimeline?.frame(at: time) ?? textTimeline?.frame(at: time)
        if intrinsicContentSize != previousSize { invalidateIntrinsicContentSize() }
        layoutGlyphs()
    }

    private func layoutGlyphs() {
        guard let configuration, let frame = currentFrame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        clippedContent.frame = bounds
        clippedContent.clipsToBounds = !configuration.allowsOverflow
        overflowContent.frame = bounds
        let measured = frame.intrinsicWidth(allowsAmountDeletionOverflow: configuration.role == .amount)
        let origin: CGFloat
        let scale: CGFloat
        switch configuration.layout {
        case .number(_, let alignment):
            let layoutLayers = frame.layers.filter { configuration.role != .amount || $0.kind != .deletion }
            let leadingEdge = layoutLayers.map { $0.x - $0.advance / 2 }.min() ?? -frame.width / 2
            let trailingEdge = layoutLayers.map { $0.x + $0.advance / 2 }.max() ?? frame.width / 2
            origin = alignment == .leading ? CGFloat(-leadingEdge)
                : alignment == .trailing ? bounds.width - CGFloat(trailingEdge) : bounds.midX
            scale = 1
            cursor.isHidden = true
        case .currency(_, _, let showsCursor):
            let fitted = CurrencyInputLayout.resolve(textWidth: measured, availableWidth: Double(bounds.width), showsCursor: showsCursor)
            scale = CGFloat(fitted.scale)
            let left = (bounds.width - CGFloat(fitted.width)) / 2
            origin = left + CGFloat(measured / 2) * scale
            cursor.isHidden = !showsCursor
            let cursorWidth = max(1, 2 * scale)
            let cursorHeight = configuration.font.pointSize * 0.8 * scale
            cursor.frame = .init(x: left + CGFloat(fitted.cursorX) - cursorWidth / 2,
                                 y: bounds.midY - cursorHeight / 2, width: cursorWidth, height: cursorHeight)
            cursor.cornerRadius = cursorWidth / 2
            cursor.backgroundColor = configuration.cursorColor.cgColor
        }
        if renderedFont == nil || renderedScale != scale {
            renderedScale = scale
            renderedFont = configuration.font.withSize(configuration.font.pointSize * max(0.001, scale))
        }
        let currentIDs = Set(frame.layers.map(\.id))
        for id in Array(labels.keys) where !currentIDs.contains(id) {
            labels.removeValue(forKey: id)?.removeFromSuperview()
        }
        let valueColor = frame.value.flatMap { configuration.valueColor?($0) }
        for glyph in frame.layers {
            let label: UILabel
            if let existing = labels[glyph.id] { label = existing }
            else {
                label = UILabel()
                label.textAlignment = .center
                label.lineBreakMode = .byClipping
                label.isAccessibilityElement = false
                labels[glyph.id] = label
            }
            let content = configuration.role == .amount && glyph.kind == .deletion ? overflowContent : clippedContent
            if label.superview !== content { content.addSubview(label) }
            label.text = glyph.glyph
            label.font = renderedFont
            label.textColor = configuration.glyphColor?(glyph) ?? valueColor ?? configuration.color
            label.alpha = CGFloat(glyph.opacity)
            let width = CGFloat(glyph.advance) * scale
            let height = CGFloat(configuration.metrics.lineHeight) * scale
            label.frame = .init(x: origin + CGFloat(glyph.x) * scale - width / 2,
                                y: bounds.midY + CGFloat(glyph.y) * scale - height / 2,
                                width: width, height: height)
        }
    }

    @objc private func reduceMotionChanged() {
        if UIAccessibility.isReduceMotionEnabled {
            retarget(at: Date().timeIntervalSinceReferenceDate, reduceMotion: true)
            render(at: endTime)
        }
        displayClock?.reconcile()
    }

    func stop() {
        displayClock?.detach(self)
        displayClock = nil
    }
}
#else
private struct GlyphNumberFallbackEpochKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    var glyphNumberFallbackEpoch: Double? {
        get { self[GlyphNumberFallbackEpochKey.self] }
        set { self[GlyphNumberFallbackEpochKey.self] = newValue }
    }
}

/// Platforms without UIKit retain the existing pure timelines and SwiftUI sampling.
struct SwiftUIGlyphNumberRenderer: View {
    let input: GlyphNumberInput
    let role: GlyphNumberRole
    let format: GlyphNumberFormat
    let metrics: GlyphNumberMetrics
    let font: Font
    let pointSize: CGFloat
    let layout: GlyphNumberViewLayout
    var decimalSeparator = "."
    var groupingSeparator = ","
    var allowsOverflow = false
    var reduceMotion = false
    var active = true
    var glyphColor: ((GlyphNumberLayer) -> Color)?
    var valueColor: ((Double) -> Color)?
    var cursorColor: Color = .primary
    @Environment(\.glyphNumberFallbackEpoch) private var sharedEpoch
    @State private var textTimeline: GlyphNumberTimeline? = nil
    @State private var numericTimeline: InterpolatedGlyphNumberTimeline? = nil
    @State private var nullableTimeline: NullableGlyphNumberTimeline? = nil
    @State private var isAnimating = false
    @State private var inputKind = -1

    private var endTime: Double {
        nullableTimeline?.endTime ?? numericTimeline?.endTime ?? textTimeline?.endTime ?? 0
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !isAnimating || reduceMotion || !active)) { context in
            let sample = isAnimating && active && !reduceMotion
                ? context.date.timeIntervalSinceReferenceDate : max(endTime, context.date.timeIntervalSinceReferenceDate)
            let frame = nullableTimeline?.frame(at: sample) ?? numericTimeline?.frame(at: sample)
                ?? textTimeline?.frame(at: sample) ?? initialFrame(at: sample)
            content(frame)
        }
        .onAppear { reset() }
        .onChange(of: input) { _, _ in retarget() }
        .onChange(of: metrics) { _, _ in reset() }
        .onChange(of: role) { _, _ in reset() }
        .onChange(of: format) { _, _ in reset() }
        .onChange(of: decimalSeparator) { _, _ in reset() }
        .onChange(of: groupingSeparator) { _, _ in reset() }
        .onChange(of: active) { _, _ in retarget() }
        .onChange(of: reduceMotion) { _, _ in retarget() }
        .onDisappear { isAnimating = false }
        .task(id: endTime) {
            let remaining = endTime - Date().timeIntervalSinceReferenceDate
            guard remaining > 0 else { return }
            do { try await Task.sleep(for: .seconds(remaining)) }
            catch { return }
            isAnimating = false
        }
    }

    @ViewBuilder
    private func content(_ frame: GlyphNumberFrame) -> some View {
        let measured = frame.intrinsicWidth(allowsAmountDeletionOverflow: role == .amount)
        switch layout {
        case .number(let explicit, _):
            let width = explicit.flatMap { $0.isFinite ? max(0, $0) : nil } ?? CGFloat(measured)
            row(frame, width: width)
        case .currency(let maximum, let expands, let showsCursor):
            if expands {
                GeometryReader { geometry in row(frame, width: geometry.size.width) }
                    .frame(height: CGFloat(metrics.lineHeight))
            } else {
                let fitted = CurrencyInputLayout.resolve(textWidth: measured,
                    availableWidth: maximum.map(Double.init) ?? .infinity, showsCursor: showsCursor)
                row(frame, width: CGFloat(fitted.width))
            }
        }
    }

    private func row(_ frame: GlyphNumberFrame, width: CGFloat) -> some View {
        let measured = frame.intrinsicWidth(allowsAmountDeletionOverflow: role == .amount)
        let scale: CGFloat
        let offset: CGFloat
        let cursorX: CGFloat?
        switch layout {
        case .number(_, let alignment):
            let layoutLayers = frame.layers.filter { role != .amount || $0.kind != .deletion }
            let leading = layoutLayers.map { $0.x - $0.advance / 2 }.min() ?? -frame.width / 2
            let trailing = layoutLayers.map { $0.x + $0.advance / 2 }.max() ?? frame.width / 2
            offset = alignment == .leading ? -CGFloat(leading) - width / 2
                : alignment == .trailing ? width / 2 - CGFloat(trailing) : 0
            scale = 1
            cursorX = nil
        case .currency(_, _, let showsCursor):
            let fitted = CurrencyInputLayout.resolve(textWidth: measured,
                availableWidth: Double(width), showsCursor: showsCursor)
            scale = CGFloat(fitted.scale)
            offset = CGFloat(measured - fitted.width / max(0.001, fitted.scale)) / 2
            cursorX = showsCursor ? CGFloat(fitted.cursorX - fitted.width / 2) : nil
        }
        return ZStack {
            Group {
                if allowsOverflow {
                    glyphs(frame, overflow: false, offset: offset)
                } else {
                    glyphs(frame, overflow: false, offset: offset)
                        .frame(width: width / max(0.001, scale), height: CGFloat(metrics.lineHeight) / max(0.001, scale))
                        .clipped()
                }
            }.scaleEffect(scale)
            glyphs(frame, overflow: true, offset: offset).scaleEffect(scale)
            if let cursorX {
                Capsule().fill(cursorColor)
                    .frame(width: max(1, 2 * scale), height: pointSize * 0.8 * scale)
                    .offset(x: cursorX)
            }
        }
        .frame(width: width, height: CGFloat(metrics.lineHeight))
    }

    private func glyphs(_ frame: GlyphNumberFrame, overflow: Bool, offset: CGFloat) -> some View {
        ZStack {
            ForEach(frame.layers.filter { (role == .amount && $0.kind == .deletion) == overflow }) { glyph in
                let color = glyphColor?(glyph) ?? frame.value.flatMap { valueColor?($0) }
                Text(verbatim: glyph.glyph).font(font).monospacedDigit()
                    .foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground))
                    .frame(width: CGFloat(glyph.advance), height: CGFloat(metrics.lineHeight))
                    .offset(x: CGFloat(glyph.x) + offset, y: CGFloat(glyph.y))
                    .opacity(glyph.opacity)
            }
        }
    }

    private func reset() {
        let now = Date().timeIntervalSinceReferenceDate
        textTimeline = nil
        numericTimeline = nil
        nullableTimeline = nil
        inputKind = input.kind
        switch input {
        case .text(let text):
            textTimeline = .init(text: text, role: role, metrics: metrics, at: now,
                                 decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator)
        case .value(let value):
            numericTimeline = .init(value: value, role: role, metrics: metrics, format: format, at: now)
        case .nullable(let value):
            nullableTimeline = .init(value: value, role: role, metrics: metrics, format: format, at: now)
        }
        isAnimating = false
    }

    private func retarget() {
        guard inputKind == input.kind else { reset(); return }
        let now = Date().timeIntervalSinceReferenceDate
        let reduced = reduceMotion || !active
        let time = reduced ? now : sharedEpoch ?? now
        switch input {
        case .text(let text): textTimeline?.retarget(text, at: time, reduceMotion: reduced)
        case .value(let value): numericTimeline?.retarget(value, at: time, reduceMotion: reduced)
        case .nullable(let value): nullableTimeline?.retarget(value, at: time, reduceMotion: reduced)
        }
        isAnimating = !reduced && endTime > now
    }

    private func initialFrame(at time: Double) -> GlyphNumberFrame {
        switch input {
        case .text(let text):
            GlyphNumberTimeline(text: text, role: role, metrics: metrics, at: time,
                decimalSeparator: decimalSeparator, groupingSeparator: groupingSeparator).frame(at: time)
        case .value(let value):
            InterpolatedGlyphNumberTimeline(value: value, role: role, metrics: metrics,
                format: format, at: time).frame(at: time)
        case .nullable(let value):
            NullableGlyphNumberTimeline(value: value, role: role, metrics: metrics,
                format: format, at: time).frame(at: time)
        }
    }
}
#endif
