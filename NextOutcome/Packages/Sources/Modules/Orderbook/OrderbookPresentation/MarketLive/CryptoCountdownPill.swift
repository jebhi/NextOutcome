import SwiftUI
import DesignSystem
#if canImport(UIKit)
import UIKit

/// UIKit owns the one-second ring interpolation. The displayed seconds update directly.
struct CryptoCountdownPill: UIViewRepresentable {
    let text: String
    let progress: Double
    let predictedProgress: Double
    let showsRing: Bool
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var active

    func makeUIView(context: Context) -> Pill { Pill() }
    func updateUIView(_ view: Pill, context: Context) {
        view.update(text: text, progress: progress, predicted: predictedProgress, showsRing: showsRing,
                    color: UIColor(color), animated: active && scenePhase == .active && !reduceMotion)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Pill, context: Context) -> CGSize? {
        let natural = uiView.intrinsicContentSize
        return CGSize(width: min(proposal.width ?? natural.width, natural.width), height: natural.height)
    }
    static func dismantleUIView(_ uiView: Pill, coordinator: ()) { uiView.ring.removeAllAnimations() }

    final class Pill: UIView {
        let label = UILabel()
        let track = CAShapeLayer()
        let ring = CAShapeLayer()
        private var lastProgress: Double?
        private var lastPrediction: Double?
        private var wasAnimated = false

        init() {
            super.init(frame: .zero)
            label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .monospacedDigitSystemFont(ofSize: 15, weight: .bold))
            label.adjustsFontForContentSizeCategory = true
            label.textAlignment = .center
            label.numberOfLines = 1
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.65
            addSubview(label)
            for shape in [track, ring] {
                shape.fillColor = UIColor.clear.cgColor
                shape.lineWidth = 2
                shape.lineCap = .round
                layer.addSublayer(shape)
            }
            isAccessibilityElement = true
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
        override var intrinsicContentSize: CGSize {
            .init(width: max(58, label.intrinsicContentSize.width + 16), height: max(28, label.intrinsicContentSize.height + 8))
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            label.frame = bounds.insetBy(dx: 8, dy: 3)
            let path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: bounds.height / 2).cgPath
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            track.path = path
            ring.path = path
            CATransaction.commit()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { ring.removeAllAnimations(); wasAnimated = false }
        }
        func update(text: String, progress: Double, predicted: Double, showsRing: Bool, color: UIColor, animated: Bool) {
            if label.text != text {
                label.text = text
                accessibilityLabel = text
                invalidateIntrinsicContentSize()
            }
            label.textColor = UIColor(DSColor.textPrimary)
            track.strokeColor = UIColor(DSColor.separator).cgColor
            track.isHidden = !showsRing
            ring.isHidden = !showsRing
            let colorChanged = ring.strokeColor != color.cgColor
            if colorChanged {
                let old = ring.presentation()?.strokeColor ?? ring.strokeColor
                ring.strokeColor = color.cgColor
                if animated, let old {
                    let fade = CABasicAnimation(keyPath: "strokeColor")
                    fade.fromValue = old
                    fade.toValue = color.cgColor
                    fade.duration = 0.25
                    ring.add(fade, forKey: "tone")
                }
            }
            guard progress != lastProgress || predicted != lastPrediction || animated != wasAnimated || !showsRing else { return }
            let from = ring.presentation()?.strokeStart ?? CGFloat(1 - progress)
            let shouldAnimate = animated && wasAnimated && showsRing && window != nil
            let target = CGFloat(1 - (shouldAnimate ? predicted : progress))
            ring.removeAnimation(forKey: "countdown")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.strokeStart = min(1, max(0, target))
            CATransaction.commit()
            if shouldAnimate {
                let step = CABasicAnimation(keyPath: "strokeStart")
                step.fromValue = from
                step.toValue = target
                step.duration = 1
                step.timingFunction = CAMediaTimingFunction(name: .linear)
                ring.add(step, forKey: "countdown")
            }
            if !animated || !showsRing { ring.removeAllAnimations() }
            lastProgress = progress
            lastPrediction = predicted
            wasAnimated = animated
        }
    }
}
#endif
