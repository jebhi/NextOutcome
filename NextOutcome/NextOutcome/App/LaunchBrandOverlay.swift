import SwiftUI
import UIKit
import QuartzCore
import SharedDomain

/// The video's non-sports brand intro. Glyph/wordmark assets and the collapsing
/// frames come from polyapp; no sports model, guessed throw or video playback.
struct LaunchBrandOverlay: UIViewRepresentable {
    let isActive: Bool
    let reduceMotion: Bool
    let isExiting: Bool
    let backdropDark: Bool
    let onIntroCompleted: () -> Void
    let onExitCompleted: () -> Void

    func makeUIView(context: Context) -> LaunchBrandOverlayView { LaunchBrandOverlayView() }
    func updateUIView(_ view: LaunchBrandOverlayView, context: Context) {
        view.update(active: isActive, reduced: reduceMotion, exiting: isExiting, dark: backdropDark,
                    onIntro: onIntroCompleted, onExit: onExitCompleted)
    }
    static func dismantleUIView(_ view: LaunchBrandOverlayView, coordinator: ()) { view.dispose() }
}

@MainActor
final class LaunchBrandOverlayView: UIView {
    private let cover = UIView()
    private let blue = UIView()
    private let iconContainer = UIView()
    private let icon = UIImageView()
    private let wordmark = UIImageView()
    private let wordmarkMask = CAGradientLayer()
    private var animation = LaunchBrandAnimation()
    private var link: CADisplayLink?
    private var active = false
    private var reduced = false
    private var disposed = false
    private var introDelivered = false
    private var exitDelivered = false
    private var onIntro: (() -> Void)?
    private var onExit: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        cover.backgroundColor = .white
        // Measured from the supplied recording, allowing its small compression variation.
        blue.backgroundColor = UIColor(red: 29 / 255, green: 77 / 255, blue: 247 / 255, alpha: 1)
        addSubview(cover); addSubview(blue); addSubview(wordmark); addSubview(iconContainer)
        iconContainer.addSubview(icon)
        icon.image = LaunchAsset.image("LaunchGlyph")?.withRenderingMode(.alwaysTemplate)
        wordmark.image = LaunchAsset.image("LaunchWordmark")?.withRenderingMode(.alwaysTemplate)
        icon.tintColor = .white; wordmark.tintColor = .white
        icon.contentMode = .scaleAspectFit; wordmark.contentMode = .scaleAspectFit
        // The original resting mask is white→white (0x1037ce0e4).
        wordmarkMask.colors = [UIColor.white.cgColor, UIColor.white.cgColor]
        wordmarkMask.startPoint = CGPoint(x: 0, y: 0.5)
        wordmarkMask.endPoint = CGPoint(x: 1, y: 0.5)
        wordmark.layer.mask = wordmarkMask
    }
    required init?(coder: NSCoder) { return nil }

    func update(active: Bool, reduced: Bool, exiting: Bool, dark: Bool,
                onIntro: @escaping () -> Void, onExit: @escaping () -> Void) {
        self.active = active; self.reduced = reduced
        self.onIntro = onIntro; self.onExit = onExit
        cover.backgroundColor = dark ? .black : .white
        animation.sample(at: CACurrentMediaTime(), isActive: active && window != nil)
        if exiting { animation.beginExit() }
        render()
        reconcile()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        animation.sample(at: CACurrentMediaTime(), isActive: active && window != nil)
        reconcile()
    }
    override func layoutSubviews() { super.layoutSubviews(); render() }

    private func reconcile() {
        let sample = animation.frame(reduceMotion: reduced)
        let moving = active && window != nil && !disposed && !reduced &&
            (animation.isExiting ? !sample.exitComplete : !sample.introComplete)
        if moving && link == nil {
            let display = CADisplayLink(target: self, selector: #selector(step(_:)))
            display.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            display.add(to: .main, forMode: .common)
            link = display
        } else if !moving {
            link?.invalidate(); link = nil
        }
        if active && window != nil { deliverCompletion(sample) }
    }
    @objc private func step(_ display: CADisplayLink) {
        animation.sample(at: display.timestamp, isActive: active && window != nil)
        render(); reconcile()
    }
    private func render() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let sample = animation.frame(reduceMotion: reduced)
        let side = CGFloat(LaunchBrandAnimation.iconSize)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        cover.frame = bounds; blue.frame = bounds
        cover.alpha = sample.coverAlpha; blue.alpha = sample.blueAlpha
        iconContainer.transform = .identity
        iconContainer.frame = CGRect(x: bounds.midX + sample.iconOffset - side / 2,
                                     y: bounds.midY - side / 2, width: side, height: side)
        icon.frame = CGRect(x: -1, y: 0, width: side, height: side)
        iconContainer.transform = CGAffineTransform(scaleX: sample.iconScale, y: sample.iconScale)
        iconContainer.alpha = sample.iconAlpha
        wordmark.frame = CGRect(x: bounds.midX + sample.wordmarkOffset,
                                y: bounds.midY - CGFloat(LaunchBrandAnimation.wordmarkHeight) / 2 + CGFloat(LaunchBrandAnimation.wordmarkVerticalOffset),
                                width: CGFloat(LaunchBrandAnimation.wordmarkWidth), height: CGFloat(LaunchBrandAnimation.wordmarkHeight))
        wordmarkMask.frame = wordmark.bounds
        wordmark.alpha = sample.wordmarkAlpha
        CATransaction.commit()
    }
    private func deliverCompletion(_ sample: LaunchBrandAnimation.Frame) {
        if sample.introComplete && !introDelivered && !animation.isExiting {
            introDelivered = true
            Task { @MainActor [weak self] in
                guard let self, !self.disposed else { return }
                guard self.active, self.window != nil else { self.introDelivered = false; return }
                self.onIntro?()
            }
        }
        if sample.exitComplete && !exitDelivered {
            exitDelivered = true
            Task { @MainActor [weak self] in
                guard let self, !self.disposed else { return }
                guard self.active, self.window != nil else { self.exitDelivered = false; return }
                self.onExit?()
            }
        }
    }
    func dispose() {
        disposed = true; link?.invalidate(); link = nil
        onIntro = nil; onExit = nil
    }
}
