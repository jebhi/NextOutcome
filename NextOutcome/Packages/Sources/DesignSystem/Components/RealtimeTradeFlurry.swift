import SwiftUI
import Foundation
#if canImport(UIKit)
import UIKit
import CoreText
#endif

/// Leading chart overlay. Its events are genuine filled notionals, and the raw
/// trade list remains available separately; decoration never intercepts inspection.
public struct RealtimeTradeFlurry: View {
    let events: [RealtimeTradeFlurryEvent]
    let contextID: String
    let referenceTime: TimeInterval
    let isActive: Bool
    let style: RealtimeTradeFlurryStyle
    private var stacked: Bool { style == .stacked }
    let showsRecentSnapshot: Bool
    @State private var timeline = RealtimeTradeFlurryTimeline()
    @State private var visible = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var enabled: Bool { isActive && visible && scenePhase == .active }

    public init(events: [RealtimeTradeFlurryEvent], contextID: String, referenceTime: TimeInterval,
                isActive: Bool = true, style: RealtimeTradeFlurryStyle = .pill, showsRecentSnapshot: Bool = false) {
        self.events = events; self.contextID = contextID; self.referenceTime = referenceTime; self.isActive = isActive
        self.style = style; self.showsRecentSnapshot = showsRecentSnapshot
        _timeline = State(initialValue: .init(style: style, showsRecentSnapshot: showsRecentSnapshot))
    }
    public var body: some View {
        Group {
            #if canImport(UIKit)
            if style == .text {
                NativeTradeFlurry(events: events, contextID: contextID, referenceTime: referenceTime,
                                  active: enabled, reduceMotion: reduceMotion,
                                  showsRecentSnapshot: showsRecentSnapshot)
            } else {
                legacyFlurry
            }
            #else
            legacyFlurry
            #endif
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .accessibilityIdentifier("chart.tradeFlurry")
        .onAppear { visible = true; ingest() }
        .onDisappear { visible = false; ingest() }
        .onScrollVisibilityChange(threshold: 0.01) { new in visible = new; ingest() }
        .onChange(of: events) { _, _ in ingest() }
        .onChange(of: contextID) { _, _ in ingest() }
        .onChange(of: enabled) { _, _ in ingest() }
        .task(id: timeline.revision) {
            guard style != .text, enabled, timeline.hasEntries else { return }
            let remaining = timeline.remaining(at: ProcessInfo.processInfo.systemUptime)
            do { try await Task.sleep(for: .seconds(remaining + 0.02)) } catch { return }
            timeline.prune(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    private var legacyFlurry: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !enabled || reduceMotion || !timeline.hasEntries)) { _ in
            let layers = timeline.layers(at: ProcessInfo.processInfo.systemUptime, reduceMotion: reduceMotion)
            ZStack(alignment: .topLeading) {
                ForEach(layers) { layer in
                    if stacked {
                        Text(verbatim: "+$" + layer.event.amountUSD.formatted(.number.precision(.fractionLength(0...2))))
                            .font(.caption.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(layer.event.sideIsKnown ? (layer.event.isBuy ? DSColor.positive : DSColor.negative) : DSColor.textPrimary)
                            .opacity(layer.opacity)
                            .offset(y: layer.y)
                    } else {
                        HStack(spacing: 4) {
                            Circle().fill(layer.event.isBuy ? DSColor.positive : DSColor.negative).frame(width: 4, height: 4)
                            TradeFlurryPillLabel(text: "+" + pillAmount(layer.event))
                                .fixedSize()
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(DSColor.background.opacity(0.9), in: Capsule())
                        .opacity(layer.opacity).scaleEffect(layer.scale, anchor: .leading)
                        .offset(y: layer.y)
                    }
                }
            }.frame(height: stacked ? 130 : CGFloat(timeline.maximumVisible) * 24, alignment: .topLeading)
                .mask {
                    if stacked {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .black, location: 0.12),
                                               .init(color: .black, location: 0.88),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    } else { Rectangle() }
                }
                .padding(.leading, stacked ? 6 : 20)
                .padding(.top, stacked ? 28 : 0)
                .padding(.bottom, stacked ? 0 : 12)
                .frame(maxWidth: .infinity, maxHeight: stacked ? nil : .infinity,
                       alignment: stacked ? .topLeading : .bottomLeading)
        }
    }

    private func pillAmount(_ event: RealtimeTradeFlurryEvent) -> String {
        event.formattedAmount ?? event.amountUSD.formatted(.currency(code: "USD").precision(.fractionLength(0...2)))
    }

    private func ingest() {
        guard style != .text else { return }
        timeline.ingest(events, contextID: contextID, at: ProcessInfo.processInfo.systemUptime,
                        referenceTime: referenceTime, isActive: enabled)
    }
}

#if canImport(UIKit)
private struct NativeTradeFlurry: UIViewRepresentable {
    let events: [RealtimeTradeFlurryEvent]
    let contextID: String
    let referenceTime: Double
    let active: Bool
    let reduceMotion: Bool
    let showsRecentSnapshot: Bool

    func makeUIView(context: Context) -> TradeFlurryTextView {
        TradeFlurryTextView(showsRecentSnapshot: showsRecentSnapshot)
    }

    func updateUIView(_ view: TradeFlurryTextView, context: Context) {
        view.update(events: events, contextID: contextID, referenceTime: referenceTime,
                    active: active, reduceMotion: reduceMotion)
    }

    static func dismantleUIView(_ view: TradeFlurryTextView, coordinator: ()) {
        view.stop()
    }
}

/// The text flurry has its own display clock and never mutates the chart's samples.
private final class TradeFlurryTextView: UIView {
    private var timeline: RealtimeTradeFlurryTimeline
    private var updateLink: UIUpdateLink?
    private var wakeTask: Task<Void, Never>?
    private var labels: [String: TradeFlurryOutlinedLabel] = [:]
    private var events: [RealtimeTradeFlurryEvent] = []
    private var contextID = ""
    private var referenceTime = 0.0
    private var active = false
    private var reduceMotion = false
    private var lastModelTime = 0.0
    private var running: Bool { active && window != nil && !bounds.isEmpty }

    init(showsRecentSnapshot: Bool) {
        timeline = .init(style: .text, showsRecentSnapshot: showsRecentSnapshot,
                         textRowSpacing: TradeFlurryOutlinedLabel.rowSpacing)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(events: [RealtimeTradeFlurryEvent], contextID: String, referenceTime: Double,
                active: Bool, reduceMotion: Bool) {
        if self.contextID != contextID {
            for label in labels.values { label.removeFromSuperview() }
            labels.removeAll()
        }
        self.events = events
        self.contextID = contextID
        self.referenceTime = referenceTime
        self.active = active
        self.reduceMotion = reduceMotion
        ingest()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ingest()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        ingest()
    }

    func stop() {
        active = false
        ingest()
        updateLink?.isEnabled = false
        wakeTask?.cancel()
        wakeTask = nil
    }

    private func ingest() {
        guard !contextID.isEmpty else { return }
        let time = monotonicTime(CACurrentMediaTime())
        timeline.ingest(events, contextID: contextID, at: time,
                        referenceTime: referenceTime, isActive: running)
        render(at: time)
    }

    private func render(at time: Double) {
        let time = monotonicTime(time)
        timeline.prune(at: time)
        let layers = timeline.layers(at: time, reduceMotion: reduceMotion)
        let currentIDs = Set(layers.map(\.id))
        for id in Array(labels.keys) where !currentIDs.contains(id) {
            if running, !reduceMotion, labels[id]?.isDeparting == true { continue }
            labels.removeValue(forKey: id)?.removeFromSuperview()
        }
        for entry in layers {
            let label: TradeFlurryOutlinedLabel
            if let existing = labels[entry.id] {
                label = existing
            } else {
                label = TradeFlurryOutlinedLabel(event: entry.event)
                label.onExitCompleted = { [weak self, weak label] in
                    guard let self, let label, self.labels[entry.id] === label else { return }
                    self.labels.removeValue(forKey: entry.id)
                    label.removeFromSuperview()
                }
                labels[entry.id] = label
                addSubview(label)
            }
            let size = label.intrinsicContentSize
            UIView.performWithoutAnimation {
                label.bounds = CGRect(origin: .zero, size: size)
                label.center = CGPoint(x: 20 + size.width / 2, y: bounds.height - 24 - size.height / 2)
            }
            label.present(entry, reduceMotion: reduceMotion)
        }
        updateDriver(at: time)
    }

    private func monotonicTime(_ proposed: Double) -> Double {
        lastModelTime = max(lastModelTime, proposed)
        return lastModelTime
    }

    private func updateDriver(at time: Double) {
        wakeTask?.cancel()
        wakeTask = nil
        guard running, timeline.hasEntries else {
            updateLink?.isEnabled = false
            return
        }
        if reduceMotion {
            updateLink?.isEnabled = false
            let remaining = max(0.001, timeline.remaining(at: time))
            wakeTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                self?.render(at: CACurrentMediaTime())
            }
        } else {
            if updateLink == nil {
                updateLink = UIUpdateLink(view: self) { [weak self] _, info in
                    self?.render(at: info.modelTime)
                }
                updateLink?.requiresContinuousUpdates = true
                updateLink?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            }
            updateLink?.isEnabled = true
        }
    }
}

private final class TradeFlurryOutlinedLabel: UILabel {
    private static let referenceFont: UIFont = {
        let features = ["cv02", "ss04", "ss07"].map {
            [kCTFontOpenTypeFeatureTag as String: $0, kCTFontOpenTypeFeatureValue as String: 1] as [String: Any]
        }
        let descriptor = UIFont.systemFont(ofSize: 13).fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: 0.26666666666666666],
            .featureSettings: features
        ])
        return UIFont(descriptor: descriptor, size: 13)
    }()
    static var rowSpacing: Double {
        let label = UILabel()
        label.font = referenceFont
        label.text = "+$0"
        return label.intrinsicContentSize.height + 4 + 2
    }
    private let inset: CGFloat = 2
    private var transition: RealtimeTradeFlurryTimeline.TextTransition?
    private var reduced = false
    private(set) var isDeparting = false
    var onExitCompleted: (() -> Void)?

    init(event: RealtimeTradeFlurryEvent) {
        super.init(frame: .zero)
        font = Self.referenceFont
        numberOfLines = 1
        text = "+" + (event.formattedAmount ?? event.amountUSD.formatted(.currency(code: "USD").precision(.fractionLength(0))))
        textColor = event.isBuy ? UIColor(DSColor.tradeFlurryPositive) : UIColor(DSColor.tradeFlurryNegative)
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 2 * inset, height: size.height + 2 * inset)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let measured = super.sizeThatFits(size)
        return CGSize(width: measured.width + 2 * inset, height: measured.height + 2 * inset)
    }

    override func drawText(in rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let color = textColor
        let textRect = rect.insetBy(dx: inset, dy: inset)
        context.saveGState()
        context.setLineWidth(inset * 2)
        context.setLineJoin(.round)
        context.setTextDrawingMode(.stroke)
        textColor = UIColor(DSColor.tradeFlurryOutline)
        super.drawText(in: textRect)
        context.setTextDrawingMode(.fill)
        textColor = color
        super.drawText(in: textRect)
        context.restoreGState()
    }

    func present(_ entry: RealtimeTradeFlurryTimeline.Layer, reduceMotion: Bool) {
        guard let next = entry.textTransition else { return }
        guard transition != next || reduced != reduceMotion else { return }
        let firstAppearance = transition == nil
        transition = next
        reduced = reduceMotion
        let rotation = entry.rotationDegrees * .pi / 180
        if reduceMotion {
            layer.removeAllAnimations()
            UIView.performWithoutAnimation {
                transform = CGAffineTransform(translationX: 0, y: next.targetY)
                alpha = next.targetOpacity
            }
            return
        }

        if firstAppearance {
            UIView.performWithoutAnimation {
                transform = CGAffineTransform(translationX: 0, y: 24)
                    .rotated(by: rotation).scaledBy(x: 0.5, y: 0.5)
                alpha = 0
            }
        } else if let presentation = layer.presentation() {
            let currentTransform = presentation.affineTransform()
            let currentOpacity = presentation.opacity
            layer.removeAllAnimations()
            UIView.performWithoutAnimation {
                transform = currentTransform
                alpha = CGFloat(currentOpacity)
            }
        }

        var target = CGAffineTransform(translationX: 0, y: next.targetY)
            .rotated(by: rotation).scaledBy(x: next.targetScale, y: next.targetScale)
        if next.kind == .removal {
            isDeparting = true
            target = transform.translatedBy(x: 0, y: -10).scaledBy(x: 0.7, y: 0.7)
        }
        let changes = {
            self.transform = target
            self.alpha = next.targetOpacity
        }
        if next.kind == .removal {
            UIView.animate(withDuration: 0.25, delay: 0, options: .init(rawValue: 0x10000), animations: changes) { [weak self] _ in
                self?.onExitCompleted?()
            }
        } else {
            let rearranging = next.kind == .reorder
            UIView.animate(withDuration: 0.3, delay: 0,
                           usingSpringWithDamping: rearranging ? 0.85 : 0.78,
                           initialSpringVelocity: rearranging ? 0 : 0.8,
                           options: .init(rawValue: rearranging ? 4 : 6), animations: changes)
        }
    }
}

private struct TradeFlurryPillLabel: UIViewRepresentable {
    let text: String
    @ScaledMetric(relativeTo: .caption) private var pointSize: CGFloat = 12

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.isAccessibilityElement = false
        label.numberOfLines = 1
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        guard label.attributedText?.string != text || label.font.pointSize != pointSize else { return }
        label.font = .monospacedDigitSystemFont(ofSize: pointSize, weight: .semibold)
        label.textColor = UIColor(DSColor.textPrimary)
        label.attributedText = NSAttributedString(string: text, attributes: [.font: label.font as Any])
    }
}
#else
private struct TradeFlurryPillLabel: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold)).monospacedDigit()
            .foregroundStyle(DSColor.textPrimary)
    }
}
#endif
