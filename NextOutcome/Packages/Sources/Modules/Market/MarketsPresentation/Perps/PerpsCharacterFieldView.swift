import SwiftUI
import DesignSystem

#if canImport(UIKit)
import UIKit
import CoreText

/// An opaque canvas-style renderer. It owns no data feed or animation state;
/// removing/recreating the SwiftUI background keeps the PerpsView-owned model.
struct PerpsCharacterFieldView: UIViewRepresentable {
    let model: PerpsCharacterFieldModel
    let eligibility: PerpsCharacterFieldModel.Eligibility
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> PerpsCharacterCanvas {
        PerpsCharacterCanvas(model: model)
    }

    func updateUIView(_ view: PerpsCharacterCanvas, context: Context) {
        view.configure(eligibility: eligibility, dark: colorScheme == .dark)
    }

    static func dismantleUIView(_ view: PerpsCharacterCanvas, coordinator: ()) { view.stop() }
}

@MainActor
final class PerpsCharacterCanvas: UIView {
    private let model: PerpsCharacterFieldModel
    private var eligibility = PerpsCharacterFieldModel.Eligibility(pageVisible: false)
    private var dark = false
    private var shades: [CGColor] = []
    private var surface = UIColor.white
    private let font = UIFont.monospacedSystemFont(ofSize: CGFloat(PerpsCharacterFieldModel.Metrics.fontSize), weight: .regular)
    private struct GlyphRun {
        let fontIndex: Int
        let glyphs: [CGGlyph]
        let positions: [CGPoint]
    }
    private struct CachedGlyph {
        // Preserve CTLine/font fallback shaping; the resulting glyph placements are reused.
        let line: CTLine
        let runs: [GlyphRun]
    }
    private final class GlyphBuffer {
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
        func clear() { glyphs.removeAll(keepingCapacity: true); positions.removeAll(keepingCapacity: true) }
    }
    private final class FontBuffers {
        let font: CTFont
        let batches: [GlyphBuffer] = (0..<128).map { _ in GlyphBuffer() }
        init(_ font: CTFont) { self.font = font }
    }
    private var glyphs: [Character: CachedGlyph] = [:]
    private var fontIndices: [String: Int] = [:]
    private var fontBuffers: [FontBuffers] = []
    private let fade = CAGradientLayer()
    private var displayLink: CADisplayLink?
    private var applicationActive = UIApplication.shared.applicationState == .active
    private var scrollObservations: [NSKeyValueObservation] = []
    private var observedScrollViews: [WeakScroll] = []

    private final class WeakScroll {
        weak var view: UIScrollView?
        init(_ view: UIScrollView) { self.view = view }
    }

    @MainActor
    private final class DisplayTarget: NSObject {
        weak var view: PerpsCharacterCanvas?
        @objc func frame(_ link: CADisplayLink) { view?.frame(link) }
    }
    private let displayTarget = DisplayTarget()

    init(model: PerpsCharacterFieldModel) {
        self.model = model
        super.init(frame: .zero)
        isOpaque = true
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        contentMode = .redraw
        displayTarget.view = self
        fade.colors = PerpsCharacterFieldModel.Metrics.maskOpacity.map { UIColor.black.withAlphaComponent(CGFloat($0)).cgColor }
        fade.locations = (0...10).map { NSNumber(value: Double($0) / 10) }
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        layer.mask = fade
        NotificationCenter.default.addObserver(self, selector: #selector(pauseForApplicationInactivity), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pauseForApplicationInactivity), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resumeAfterApplicationActivity), name: UIApplication.didBecomeActiveNotification, object: nil)
        configure(eligibility: eligibility, dark: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        displayLink?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func configure(eligibility: PerpsCharacterFieldModel.Eligibility, dark: Bool) {
        self.eligibility = eligibility
        if self.dark != dark || shades.isEmpty {
            self.dark = dark
            // Saved official PPS solid tokens, not the blue competition-promo tint:
            // light gray100->gray500; dark gray100->gray400 (2sr2kb50nkv1v.css).
            let start: [CGFloat] = dark ? [28, 31, 39] : [236, 238, 241]
            let end: [CGFloat] = dark ? [110, 112, 118] : [150, 157, 166]
            shades = (0..<64).map { index -> CGColor in
                let fraction = CGFloat(index) / 63
                let red = (start[0] + (end[0] - start[0]) * fraction).rounded() / 255
                let green = (start[1] + (end[1] - start[1]) * fraction).rounded() / 255
                let blue = (start[2] + (end[2] - start[2]) * fraction).rounded() / 255
                return UIColor(red: red, green: green, blue: blue, alpha: 1).cgColor
            }
            surface = UIColor(DSColor.background).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
            backgroundColor = surface
            setNeedsDisplay()
        }
        updatePlayback()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observeScrollViews()
        updatePlayback()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        CATransaction.commit()
        let advance = Double(("0" as NSString).size(withAttributes: [.font: font]).width) + PerpsCharacterFieldModel.Metrics.letterSpacing
        model.resize(width: Double(bounds.width), height: Double(bounds.height), advance: advance)
        observeScrollViews()
        updatePlayback()
        setNeedsDisplay() // First frame is visible even when all motion is disabled.
    }

    private func observeScrollViews() {
        guard window != nil else {
            scrollObservations = []
            observedScrollViews = []
            return
        }
        var parents: [UIScrollView] = []
        var ancestor = superview
        while let view = ancestor {
            if let scroll = view as? UIScrollView { parents.append(scroll) }
            ancestor = view.superview
        }
        let previous = observedScrollViews.compactMap(\.view)
        guard parents.count != previous.count || zip(parents, previous).contains(where: { $0 !== $1 }) else { return }
        scrollObservations = []
        // Do not retain ancestors: the scroll hierarchy already retains this view.
        observedScrollViews = parents.map(WeakScroll.init)
        scrollObservations = parents.map { scroll in
            scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                // UIKit scroll KVO is delivered on the main thread.
                MainActor.assumeIsolated { self?.updatePlayback() }
            }
        }
    }

    private var isFieldVisible: Bool {
        guard let window, !isHidden, alpha > 0, bounds.width > 0, bounds.height > 0 else { return false }
        var visible = convert(bounds, to: window).intersection(window.bounds)
        var ancestor = superview
        while let view = ancestor {
            guard !view.isHidden, view.alpha > 0 else { return false }
            if view.clipsToBounds { visible = visible.intersection(view.convert(view.bounds, to: window)) }
            ancestor = view.superview
        }
        return !visible.isNull && visible.width > 0 && visible.height > 0
    }

    @objc private func pauseForApplicationInactivity() {
        applicationActive = false
        model.setPlaybackActive(false)
        displayLink?.isPaused = true
    }

    @objc private func resumeAfterApplicationActivity() {
        applicationActive = true
        updatePlayback()
    }

    @objc private func updatePlayback() {
        var state = eligibility
        state.fieldVisible = state.fieldVisible && isFieldVisible
        state.sceneActive = state.sceneActive && applicationActive && window?.windowScene?.activationState == .foregroundActive
            && UIApplication.shared.applicationState == .active
        let active = state.shouldAnimate
        model.setPlaybackActive(active)
        if active, displayLink == nil {
            let link = CADisplayLink(target: displayTarget, selector: #selector(DisplayTarget.frame(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        displayLink?.isPaused = !active
    }

    private func frame(_ link: CADisplayLink) {
        updatePlayback()
        guard model.tick(at: link.timestamp) else { return }
        setNeedsDisplay()
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        scrollObservations = []
        observedScrollViews = []
        model.setPlaybackActive(false)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), shades.count == 64 else { return }
        // Like getContext("2d", {alpha:false}), every frame overwrites the surface.
        // The layer mask fades the complete opaque field; foreground is a sibling.
        context.setFillColor(surface.cgColor)
        context.fill(bounds)
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        let scale = Double(window?.screen.scale ?? traitCollection.displayScale)
        let baseline = (PerpsCharacterFieldModel.Metrics.rowHeight - Double(font.ascender - font.descender)) / 2 + Double(font.ascender)
        for buffers in fontBuffers { for buffer in buffers.batches { buffer.clear() } }
        for (index, batch) in model.drawBatches.enumerated() where !batch.glyphs.isEmpty {
            for placement in batch.glyphs {
                let cached = cachedGlyph(placement.cell.glyph)
                let y = placement.origin.y + baseline
                let origin = CGPoint(x: CGFloat(placement.origin.x), y: bounds.height - CGFloat((y * scale).rounded() / scale))
                for run in cached.runs {
                    let buffer = fontBuffers[run.fontIndex].batches[index]
                    for glyphIndex in run.glyphs.indices {
                        buffer.glyphs.append(run.glyphs[glyphIndex])
                        buffer.positions.append(CGPoint(x: origin.x + run.positions[glyphIndex].x,
                                                        y: origin.y + run.positions[glyphIndex].y))
                    }
                }
            }
        }
        // Same shade/alpha glyphs are positioned in one CoreText call per font.
        // Cells retain row-major simulation order; regrouping consumes no RNG and
        // changes neither the discrete palette nor pad opacity/slot staggering.
        for (index, batch) in model.drawBatches.enumerated() where !batch.glyphs.isEmpty {
            context.setAlpha(CGFloat(batch.alpha))
            context.setFillColor(shades[batch.shade])
            for buffers in fontBuffers {
                let buffer = buffers.batches[index]
                guard !buffer.glyphs.isEmpty else { continue }
                buffer.glyphs.withUnsafeBufferPointer { glyphs in
                    buffer.positions.withUnsafeBufferPointer { positions in
                        guard let glyphBase = glyphs.baseAddress, let positionBase = positions.baseAddress else { return }
                        CTFontDrawGlyphs(buffers.font, glyphBase, positionBase, glyphs.count, context)
                    }
                }
            }
        }
        context.restoreGState()
    }

    private func cachedGlyph(_ character: Character) -> CachedGlyph {
        if let cached = glyphs[character] { return cached }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(character), attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]))
        var layout: [GlyphRun] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = attributes[kCTFontAttributeName] as! CTFont
            let name = CTFontCopyPostScriptName(runFont) as String
            let index: Int
            if let existing = fontIndices[name] { index = existing }
            else { index = fontBuffers.count; fontIndices[name] = index; fontBuffers.append(FontBuffers(runFont)) }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            glyphs.withUnsafeMutableBufferPointer { CTRunGetGlyphs(run, CFRange(location: 0, length: count), $0.baseAddress!) }
            positions.withUnsafeMutableBufferPointer { CTRunGetPositions(run, CFRange(location: 0, length: count), $0.baseAddress!) }
            layout.append(.init(fontIndex: index, glyphs: glyphs, positions: positions))
        }
        let cached = CachedGlyph(line: line, runs: layout)
        glyphs[character] = cached
        return cached
    }
}
#else
/// Non-UIKit hosts retain the same static first-frame layout. iOS uses the
/// opaque CoreGraphics renderer above, including Reduce Motion's preserved frame.
struct PerpsCharacterFieldView: View {
    let model: PerpsCharacterFieldModel
    let eligibility: PerpsCharacterFieldModel.Eligibility
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<Int(ceil((geometry.size.height + 5) / 13)), id: \.self) { row in
                    let word = PerpsCharacterFieldModel.Metrics.word
                    let count = Int(ceil((geometry.size.width + 3) / 7.8))
                    Text(verbatim: String((0..<count).map { word[($0 + row * 3) % word.count] }))
                        .font(.system(size: 10, design: .monospaced)).tracking(1.8)
                        .frame(height: 13, alignment: .topLeading)
                }
            }
            .foregroundStyle(colorScheme == .dark
                ? Color(red: 28.0 / 255, green: 31.0 / 255, blue: 39.0 / 255)
                : Color(red: 244.0 / 255, green: 245.0 / 255, blue: 247.0 / 255))
            .offset(x: -3, y: -5)
        }
        .background(DSColor.background)
        .mask(LinearGradient(stops: PerpsCharacterFieldModel.Metrics.maskOpacity.enumerated().map {
            .init(color: .black.opacity($0.element), location: CGFloat($0.offset) / 10)
        }, startPoint: .top, endPoint: .bottom))
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}
#endif
