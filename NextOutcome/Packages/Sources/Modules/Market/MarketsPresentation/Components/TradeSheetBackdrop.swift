#if os(iOS)
import UIKit

/// Owns the presenting view's depth effect for the lifetime of one trade transition.
@MainActor
final class TradeSheetBackdrop {
    private weak var view: UIView?
    private var backing: UIView?
    private var originalTransform = CGAffineTransform.identity
    private var originalRadius: CGFloat = 0
    private var originalCornerConfiguration = UICornerConfiguration.corners(
        topLeftRadius: nil, topRightRadius: nil, bottomLeftRadius: nil, bottomRightRadius: nil
    )
    private var originalClipping = false
    private var originalHidden = false
    private var preparedForTransform = false
    private var cornerRadii = TradeSheetTransitionPolicy.CornerRadii.zero

    func attach(to view: UIView, cornerSource: UIView) {
        guard self.view !== view else { return }
        restore()
        self.view = view
        originalTransform = view.transform
        originalRadius = view.layer.cornerRadius
        originalCornerConfiguration = view.cornerConfiguration
        originalClipping = view.clipsToBounds
        originalHidden = view.isHidden
        cornerSource.layoutIfNeeded()
        // The recovered getter reads dimmingView. Its screen-radius provider is
        // unresolved, so this app uses a project fallback of 36 pt when UIKit returns zero.
        func radius(_ corner: UIRectCorner) -> Double {
            let effective = Double(cornerSource.effectiveRadius(corner: corner))
            return effective > 0 ? effective : 36
        }
        cornerRadii = .init(topLeft: radius(.topLeft), topRight: radius(.topRight),
                            bottomLeft: radius(.bottomLeft), bottomRight: radius(.bottomRight))
        if let parent = view.superview {
            // This project owns the black surround through this view, keeping
            // window background ownership with the presenting application.
            let backing = UIView(frame: parent.bounds)
            backing.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            backing.backgroundColor = .black
            backing.isUserInteractionEnabled = false
            backing.accessibilityElementsHidden = true
            parent.insertSubview(backing, belowSubview: view)
            self.backing = backing
        }
    }

    func apply(dismissalProgress: CGFloat, reduceMotion: Bool) {
        guard let view else { return }
        let geometry = TradeSheetTransitionPolicy.backdropGeometry(
            dismissalProgress: reduceMotion ? 1 : Double(dismissalProgress),
            presentingHeight: Double(view.bounds.height), corners: cornerRadii
        )
        preparedForTransform = true
        let scale = CGAffineTransform(scaleX: geometry.scale, y: geometry.scale)
        let translation = CGAffineTransform(translationX: 0, y: geometry.translationY)
        // Preserve the caller's baseline while applying the recovered effect.
        view.transform = originalTransform.concatenating(scale.concatenating(translation))
        setCorners(geometry.corners, on: view)
        view.clipsToBounds = true
    }

    func restore() {
        if let view {
            view.isHidden = originalHidden
            if preparedForTransform {
                preparedForTransform = false
                // This reusable presenter restores caller-owned state for both
                // completed dismissals and failed presentations.
                view.transform = originalTransform
                view.layer.cornerRadius = originalRadius
                view.cornerConfiguration = originalCornerConfiguration
                view.clipsToBounds = originalClipping
            }
            view.superview?.setNeedsLayout()
        }
        backing?.removeFromSuperview()
        backing = nil
        view = nil
    }

    func stopAtCurrentPosition() {
        guard let view, let layer = view.layer.presentation() else { return }
        let transform = layer.affineTransform()
        let effect = originalTransform.inverted().concatenating(transform)
        let progress = (Double(effect.a) - TradeSheetTransitionPolicy.backdropMinimumScale)
            / TradeSheetTransitionPolicy.backdropScaleDelta
        view.layer.removeAllAnimations()
        view.transform = transform
        setCorners(cornerRadii.scaled(by: 1 - progress), on: view)
    }

    private func setCorners(_ radii: TradeSheetTransitionPolicy.CornerRadii, on view: UIView) {
        // Four zeros select the default configuration. A zero in a mixed tuple
        // remains an explicit fixed(0), matching the recovered iOS 26 API calls.
        view.cornerConfiguration = .corners(
            topLeftRadius: radii.isZero ? nil : .fixed(radii.topLeft),
            topRightRadius: radii.isZero ? nil : .fixed(radii.topRight),
            bottomLeftRadius: radii.isZero ? nil : .fixed(radii.bottomLeft),
            bottomRightRadius: radii.isZero ? nil : .fixed(radii.bottomRight)
        )
    }
}
#endif
