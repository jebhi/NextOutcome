import SwiftUI

/// Target-price reels have their own geometry, cadence and cancellation lifetime.
public struct TargetPriceSlotRoller: View {
    private let value: Decimal?
    private let pointSize: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var feedActive
    @State private var isVisible = true

    public init(value: Decimal?, pointSize: CGFloat) {
        self.value = value
        self.pointSize = pointSize
    }

    private var text: String {
        value.map { GlyphNumberFormat.assetPrice.string(NSDecimalNumber(decimal: $0).doubleValue) } ?? "—"
    }

    public var body: some View {
        renderedNumber
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onScrollVisibilityChange(threshold: 0.01) { isVisible = $0 }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
    }

    @ViewBuilder
    private var renderedNumber: some View {
        #if canImport(UIKit)
        // Project font policy retains the existing heavy monospaced system font.
        // The original recipe's final font identity is still unrecovered.
        UIKitTargetPriceSlotRoller(text: text,
            font: GlyphMotionNumber.platformFont(pointSize: pointSize, weight: .heavy, role: .odds),
            active: scenePhase == .active && feedActive && isVisible, reduceMotion: reduceMotion)
            .overlay { Rectangle().fill(.foreground).blendMode(.sourceAtop) }
            .compositingGroup()
        #else
        Text(text).font(.system(size: pointSize, weight: .heavy)).monospacedDigit()
        #endif
    }
}

#if canImport(UIKit)
import CoreText
import UIKit

private struct UIKitTargetPriceSlotRoller: UIViewRepresentable {
    let text: String
    let font: UIFont
    let active: Bool
    let reduceMotion: Bool

    func makeUIView(context: Context) -> TargetPriceSlotRollerView { TargetPriceSlotRollerView() }

    func updateUIView(_ view: TargetPriceSlotRollerView, context: Context) {
        view.update(text: text, font: font, active: active, reduceMotion: reduceMotion)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TargetPriceSlotRollerView, context: Context) -> CGSize? {
        uiView.preferredSize(proposedWidth: proposal.width)
    }

    static func dismantleUIView(_ view: TargetPriceSlotRollerView, coordinator: Void) { view.stop() }
}

private struct TargetPriceFontMetrics {
    let font: UIFont
    let height: CGFloat
    let tileWidth: CGFloat
    let advances: [String: CGFloat]

    init(font: UIFont) {
        self.font = font
        // DIGIT-REEL-METRICS measures one character at a time with TextKit 1.
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                       height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 1
        manager.usesFontLeading = true
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        storage.setAttributedString(NSAttributedString(string: "0", attributes: [.font: font]))
        manager.ensureLayout(for: container)
        height = ceil(manager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil).height)
        var widths: [String: CGFloat] = [:]
        for glyph in "0123456789$.,-—".map(String.init) {
            storage.setAttributedString(NSAttributedString(string: glyph, attributes: [.font: font]))
            manager.ensureLayout(for: container)
            widths[glyph] = ceil(manager.usedRect(for: container).width)
        }
        advances = widths
        tileWidth = "0123456789".compactMap { widths[String($0)] }.max() ?? 0
    }

    func width(of glyph: String) -> CGFloat { advances[glyph] ?? 0 }
}

@MainActor
private final class TargetPriceSlotRollerView: UIView {
    private let content = UIView()
    private var metrics: TargetPriceFontMetrics?
    private var sequence = TargetPriceSlotSequence()
    private var slots: [TargetPriceSlot] = []
    private var cells: [String: UIView] = [:]
    private var settleTask: Task<Void, Never>?
    private var remainingCompletions = 0
    private var active = false
    private var reduceMotion = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        content.isUserInteractionEnabled = false
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(text: String, font: UIFont, active: Bool, reduceMotion: Bool) {
        let fontChanged = metrics?.font != font
        if fontChanged {
            stop()
            cells.values.forEach { $0.removeFromSuperview() }
            cells.removeAll()
            metrics = TargetPriceFontMetrics(font: font)
        }
        self.active = active
        self.reduceMotion = reduceMotion
        let animated = !fontChanged && window != nil && active && !reduceMotion
        if !animated { stop() }
        let action = sequence.update(text, animated: animated)
        guard action != .unchanged || fontChanged else { return }
        settleTask?.cancel()
        settleTask = nil
        cells.values.forEach { $0.layer.removeAnimation(forKey: "targetCellPop") }
        slots = TargetPriceSlot.parse(text)
        installCells()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        switch action {
        case .unchanged, .immediate:
            applyTargetImmediately()
        case .prepare:
            for (index, slot) in slots.enumerated() {
                (cells[slot.id] as? TargetPriceDigitReelView)?.spin(
                    delay: Double(index) * TargetPriceDigitReelMotion.stagger)
            }
            let generation = sequence.generation
            let delay = TargetPriceDigitReelMotion.preparationDelay(bundleCount: slots.count)
            settleTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.settle(generation: generation)
            }
        case .settle:
            settle(generation: sequence.generation)
        }
    }

    private func installCells() {
        guard let metrics else { return }
        let retained = Set(slots.map(\.id))
        for id in Array(cells.keys) where !retained.contains(id) {
            (cells[id] as? TargetPriceDigitReelView)?.stop()
            cells.removeValue(forKey: id)?.removeFromSuperview()
        }
        for slot in slots where cells[slot.id] == nil {
            let cell: UIView
            if slot.digit != nil {
                // Preparation content is unrecovered. New places start at zero.
                cell = TargetPriceDigitReelView(metrics: metrics)
            } else {
                let label = UILabel()
                label.text = slot.glyph
                label.font = metrics.font
                label.textColor = .white
                label.textAlignment = .center
                cell = label
            }
            cells[slot.id] = cell
            content.addSubview(cell)
        }
    }

    private func settle(generation: UInt64) {
        guard active, !reduceMotion, window != nil,
              sequence.beginSettlement(generation: generation) else { return }
        settleTask = nil
        remainingCompletions = slots.filter { $0.digit != nil }.count
        if remainingCompletions == 0 { sequence.complete(generation: generation) }
        let startTime = CACurrentMediaTime()
        for (index, slot) in slots.enumerated() {
            guard let cell = cells[slot.id] else { continue }
            // The recovered outer-cell loop includes digits and punctuation.
            // Keep its pop separate from the inner strip's position animation.
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [1.0, 1.14, 1.0]
            pop.keyTimes = [0, 0.4, 1]
            pop.duration = 0.28
            pop.beginTime = cell.layer.convertTime(startTime, from: nil)
                + Double(index) * TargetPriceDigitReelMotion.stagger + 0.32000000000000006
            pop.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
                                   CAMediaTimingFunction(name: .easeIn)]
            cell.layer.add(pop, forKey: "targetCellPop")
            guard let digit = slot.digit, let reel = cell as? TargetPriceDigitReelView else { continue }
            // Project policy for the unrecovered per-cell settle delay.
            reel.settle(to: digit, delay: Double(index) * TargetPriceDigitReelMotion.stagger) { [weak self] in
                guard let self, self.sequence.generation == generation else { return }
                self.remainingCompletions -= 1
                if self.remainingCompletions == 0 { self.sequence.complete(generation: generation) }
            }
        }
    }

    private func applyTargetImmediately() {
        for slot in slots {
            cells[slot.id]?.layer.removeAnimation(forKey: "targetCellPop")
            guard let digit = slot.digit else { continue }
            (cells[slot.id] as? TargetPriceDigitReelView)?.setDigit(digit)
        }
    }

    func stop() {
        settleTask?.cancel()
        settleTask = nil
        sequence.cancel()
        remainingCompletions = 0
        applyTargetImmediately()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
    }

    override var intrinsicContentSize: CGSize {
        guard let metrics else { return .zero }
        return CGSize(width: slots.reduce(0) { $0 + metrics.width(of: $1.glyph) }, height: metrics.height)
    }

    func preferredSize(proposedWidth: CGFloat?) -> CGSize {
        let natural = intrinsicContentSize
        guard let proposedWidth, proposedWidth.isFinite else { return natural }
        return CGSize(width: min(natural.width, max(0, proposedWidth)), height: natural.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let metrics else { return }
        let natural = intrinsicContentSize
        let scale = natural.width > 0 ? min(1, bounds.width / natural.width) : 1
        content.bounds = CGRect(origin: .zero, size: natural)
        content.transform = CGAffineTransform(scaleX: scale, y: scale)
        content.center = CGPoint(x: natural.width * scale / 2, y: bounds.midY)
        var x: CGFloat = 0
        for slot in slots {
            let width = metrics.width(of: slot.glyph)
            cells[slot.id]?.frame = CGRect(x: x, y: 0, width: width, height: metrics.height)
            x += width
        }
    }
}

private final class TargetPriceAnimationCompletion: NSObject, CAAnimationDelegate {
    let completion: @MainActor (Bool) -> Void
    init(completion: @escaping @MainActor (Bool) -> Void) { self.completion = completion }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        let completion = completion
        Task { @MainActor in completion(flag) }
    }
}

@MainActor
private final class TargetPriceDigitReelView: UIView {
    private let strip = CALayer()
    private let gradient = CAGradientLayer()
    private let motion: TargetPriceDigitReelMotion
    private let tileWidth: CGFloat
    private var textLayers: [CATextLayer] = []
    private var generation: UInt64 = 0
    private var completionDelegate: TargetPriceAnimationCompletion?
    private var currentDigit = 0

    init(metrics: TargetPriceFontMetrics) {
        motion = TargetPriceDigitReelMotion(digitHeight: Double(metrics.height))
        tileWidth = metrics.tileWidth
        super.init(frame: CGRect(x: 0, y: 0, width: metrics.width(of: "0"), height: metrics.height))
        clipsToBounds = false
        strip.bounds = CGRect(x: 0, y: 0, width: tileWidth,
                              height: CGFloat(TargetPriceDigitReelMotion.tileCount) * CGFloat(motion.pitch))
        strip.anchorPoint = CGPoint(x: 0.5, y: 0)
        strip.position = CGPoint(x: bounds.midX, y: CGFloat(motion.restingPosition(for: 0)))
        let descriptor = CTFontCopyFontDescriptor(metrics.font as CTFont)
        let font = CTFontCreateWithFontDescriptor(descriptor, metrics.font.pointSize, nil)
        for index in 0..<TargetPriceDigitReelMotion.tileCount {
            let text = CATextLayer()
            text.string = String(index % 10)
            text.font = font
            text.fontSize = metrics.font.pointSize
            text.alignmentMode = .center
            text.foregroundColor = UIColor.white.resolvedColor(with: traitCollection).cgColor
            text.contentsScale = traitCollection.displayScale
            text.frame = CGRect(x: 0, y: CGFloat(index) * CGFloat(motion.pitch),
                                width: tileWidth, height: metrics.height)
            strip.addSublayer(text)
            textLayers.append(text)
        }
        layer.addSublayer(strip)
        gradient.colors = [UIColor.clear.cgColor, UIColor.white.cgColor,
                           UIColor.white.cgColor, UIColor.clear.cgColor]
        gradient.locations = [0, 0.16, 0.84, 1]
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        layer.mask = gradient
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setDigit(_ digit: Int) {
        generation &+= 1
        completionDelegate = nil
        currentDigit = TargetPriceDigitReelMotion.digit(digit)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.removeAllAnimations()
        strip.position.y = CGFloat(motion.restingPosition(for: currentDigit))
        CATransaction.commit()
    }

    func stop() { setDigit(currentDigit) }

    private func freezePresentation() -> Double {
        let position = Double(strip.presentation()?.position.y ?? strip.position.y)
        generation &+= 1
        completionDelegate = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.removeAllAnimations()
        strip.position.y = CGFloat(position)
        CATransaction.commit()
        return position
    }

    func spin(delay: Double) {
        let position = motion.rebasedPosition(freezePresentation())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.position.y = CGFloat(position)
        CATransaction.commit()
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = position
        animation.toValue = position + motion.spinDistance
        animation.duration = motion.spinDuration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.beginTime = strip.convertTime(CACurrentMediaTime(), from: nil) + delay
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        strip.add(animation, forKey: "spin")
    }

    func settle(to digit: Int, delay: Double, completion: @escaping @MainActor () -> Void) {
        // Rebase interrupted motion before constructing another positive settle.
        // This finite-strip safeguard and generation gate are project policy.
        let position = motion.rebasedPosition(freezePresentation())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.position.y = CGFloat(position)
        CATransaction.commit()
        let capturedGeneration = generation
        let animation = CAKeyframeAnimation(keyPath: "position.y")
        animation.values = motion.settlePositions(for: digit, from: position)
        animation.keyTimes = TargetPriceDigitReelMotion.settleKeyTimes.map { NSNumber(value: $0) }
        animation.timingFunctions = [CAMediaTimingFunction(controlPoints: 0.15, 0.85, 0.20, 1),
                                     CAMediaTimingFunction(name: .easeInEaseOut)]
        animation.duration = TargetPriceDigitReelMotion.settleDuration
        animation.beginTime = strip.convertTime(CACurrentMediaTime(), from: nil) + delay
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        let delegate = TargetPriceAnimationCompletion { [weak self] finished in
            guard let self, finished, self.generation == capturedGeneration else { return }
            self.setDigit(digit)
            completion()
        }
        completionDelegate = delegate
        animation.delegate = delegate
        strip.add(animation, forKey: "settle")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.position.x = bounds.midX
        let width = max(bounds.width, tileWidth) + 4
        gradient.frame = CGRect(x: (bounds.width - width) / 2, y: 0, width: width, height: bounds.height)
        for text in textLayers { text.contentsScale = traitCollection.displayScale }
        CATransaction.commit()
    }
}
#endif
