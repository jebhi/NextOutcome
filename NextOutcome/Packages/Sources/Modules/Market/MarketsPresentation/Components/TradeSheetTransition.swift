#if os(iOS)
import UIKit

@MainActor
final class TradeSheetTransition: NSObject, UIViewControllerTransitioningDelegate,
    UIViewControllerInteractiveTransitioning, UIGestureRecognizerDelegate {
    weak var host: TradeSheetHostingController?
    weak var presentation: TradeSheetPresentationController?
    var reduceMotion = false
    var onPresentationEnded: ((Bool) -> Void)?
    var onDismissalStarted: (() -> Void)?
    var onDismissalEnded: ((Bool) -> Void)?
    private(set) var isInteracting = false
    private(set) var isTransitioning = false
    private var isPresented = false
    private var context: (any UIViewControllerContextTransitioning)?
    private weak var touchedView: UIView?
    private var selectedScrolls: [UIScrollView] = []
    private var disabledScrolls: [UIScrollView] = []
    private var translation: CGFloat = 0
    private var height: CGFloat = 0
    private var safeTop: CGFloat = 0
    private var originalAdditionalTop: CGFloat = 0
    private var originalInteractionEnabled = true
    private var pendingEnd: (cancelled: Bool, velocity: CGFloat)?
    private var settlement: UIViewPropertyAnimator?
    private var settlementFinishes = false
    private var settlementGeneration = 0

    private lazy var pan: UIPanGestureRecognizer = {
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        recognizer.delegate = self
        recognizer.maximumNumberOfTouches = 1
        return recognizer
    }()

    func presentationController(forPresented presented: UIViewController,
                                presenting: UIViewController?, source: UIViewController) -> UIPresentationController? {
        let controller = TradeSheetPresentationController(presentedViewController: presented,
                                                          presenting: presenting, driver: self)
        presentation = controller
        return controller
    }

    func animationController(forPresented presented: UIViewController, presenting: UIViewController,
                             source: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        TradeSheetAnimator(driver: self, presenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        TradeSheetAnimator(driver: self, presenting: false)
    }

    func interactionControllerForDismissal(using animator: any UIViewControllerAnimatedTransitioning)
        -> (any UIViewControllerInteractiveTransitioning)? {
        isInteracting ? self : nil
    }

    func presentationWillBegin() { isTransitioning = true }

    func presentationDidEnd(_ completed: Bool) {
        isTransitioning = false
        isPresented = completed
        if completed { host?.view.addGestureRecognizer(pan) }
        onPresentationEnded?(completed)
    }

    func dismissalWillBegin() {
        isTransitioning = true
        onDismissalStarted?()
    }

    func dismissalDidEnd(_ completed: Bool) {
        isTransitioning = false
        isPresented = !completed
        if completed { pan.view?.removeGestureRecognizer(pan) }
        onDismissalEnded?(completed)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touchedView = touch.view
        var view = touch.view
        while let current = view, current !== host?.view {
            if current is UISlider { return false }
            view = current.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, isPresented, !isTransitioning,
              let host, host.control.allowsDismissal, host.presentedViewController == nil else { return false }
        selectedScrolls = relevantScrollViews(in: host.view)
        let velocity = pan.velocity(in: host.view)
        let allowed = TradeSheetTransitionPolicy.canBegin(
            velocityX: Double(velocity.x), velocityY: Double(velocity.y),
            scrollOffsets: selectedScrolls.map { Double($0.contentOffset.y + $0.adjustedContentInset.top) }
        )
        if !allowed { selectedScrolls.removeAll() }
        return allowed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === pan && otherGestureRecognizer.view is UIScrollView
    }

    // The original scroll provider is unresolved. Prefer the touched vertical scroll
    // ancestry, then the visible sheet scrolls when the drag starts in its header.
    private func relevantScrollViews(in root: UIView) -> [UIScrollView] {
        func isVertical(_ scroll: UIScrollView) -> Bool {
            let inset = scroll.adjustedContentInset
            return scroll.alwaysBounceVertical
                || scroll.contentSize.height + inset.top + inset.bottom > scroll.bounds.height + 1
                || (!scroll.alwaysBounceHorizontal && !scroll.isPagingEnabled
                    && scroll.contentSize.width + inset.left + inset.right <= scroll.bounds.width + 1)
        }
        var ancestors: [UIScrollView] = []
        var view = touchedView
        while let current = view, current !== root {
            if let scroll = current as? UIScrollView, isVertical(scroll) { ancestors.append(scroll) }
            view = current.superview
        }
        if !ancestors.isEmpty { return ancestors }
        var visible: [UIScrollView] = []
        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01,
                  view.convert(view.bounds, to: root).intersects(root.bounds) else { return }
            if let scroll = view as? UIScrollView, isVertical(scroll) { visible.append(scroll) }
            for child in view.subviews { visit(child) }
        }
        visit(root)
        return visible
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let host else { return }
        let coordinateView = host.view.superview
        translation = max(0, recognizer.translation(in: coordinateView).y)
        let velocity = recognizer.velocity(in: coordinateView).y
        switch recognizer.state {
        case .began:
            guard host.control.allowsDismissal, host.presentingViewController != nil else { return }
            height = host.view.bounds.height
            safeTop = host.view.window?.safeAreaInsets.top ?? 0
            originalAdditionalTop = host.additionalSafeAreaInsets.top
            originalInteractionEnabled = host.view.isUserInteractionEnabled
            pendingEnd = nil
            isInteracting = true
            disabledScrolls = selectedScrolls.filter(\.isScrollEnabled)
            for scroll in disabledScrolls { scroll.isScrollEnabled = false }
            host.performDismiss(animated: true)
        case .changed:
            guard isInteracting, settlement == nil else { return }
            if host.control.allowsDismissal { applyInteraction() }
            else { cancelInteraction() }
        case .ended, .cancelled, .failed:
            guard isInteracting, settlement == nil else { return }
            restoreScrolling()
            let cancelled = recognizer.state != .ended || !host.control.allowsDismissal
            endInteraction(cancelled: cancelled, velocity: velocity)
        default:
            break
        }
    }

    var wantsInteractiveStart: Bool { true }

    func startInteractiveTransition(_ transitionContext: any UIViewControllerContextTransitioning) {
        context = transitionContext
        applyInteraction()
        if let pendingEnd { endInteraction(cancelled: pendingEnd.cancelled, velocity: pendingEnd.velocity) }
    }

    private func applyInteraction() {
        guard let host, let context else { return }
        let progress = CGFloat(TradeSheetTransitionPolicy.progress(translation: Double(translation), height: Double(height)))
        if reduceMotion {
            host.view.alpha = 1 - progress
        } else {
            host.view.transform = CGAffineTransform(translationX: 0, y: translation)
            host.additionalSafeAreaInsets.top = originalAdditionalTop + min(translation, safeTop)
        }
        presentation?.apply(dismissalProgress: progress)
        context.updateInteractiveTransition(progress)
    }

    private func endInteraction(cancelled: Bool, velocity: CGFloat) {
        guard let context, let host else {
            pendingEnd = (cancelled, velocity)
            return
        }
        pendingEnd = nil
        let finishing = host.control.allowsDismissal && TradeSheetTransitionPolicy.shouldFinish(
            translation: Double(translation), height: Double(height), velocity: Double(velocity), cancelled: cancelled
        )
        settlementFinishes = finishing
        settlementGeneration += 1
        let generation = settlementGeneration
        if finishing { context.finishInteractiveTransition() }
        else { context.cancelInteractiveTransition() }
        let initialVelocity = TradeSheetTransitionPolicy.springVelocity(
            translation: Double(translation), height: Double(height), velocity: Double(velocity), finishing: finishing
        )
        let duration = reduceMotion ? 0.12 : (finishing ? TradeSheetTransitionPolicy.finishDuration : TradeSheetTransitionPolicy.cancelDuration)
        let timing = UISpringTimingParameters(
            dampingRatio: finishing ? 1 : TradeSheetTransitionPolicy.cancelDamping,
            initialVelocity: CGVector(dx: 0, dy: initialVelocity)
        )
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        settlement = animator
        host.view.isUserInteractionEnabled = false
        animator.addAnimations { [self, weak host] in
            guard let host else { return }
            host.view.transform = reduceMotion || !finishing ? .identity : CGAffineTransform(translationX: 0, y: height)
            host.view.alpha = reduceMotion && finishing ? 0 : 1
            host.additionalSafeAreaInsets.top = originalAdditionalTop
            presentation?.apply(dismissalProgress: finishing ? 1 : 0)
            host.view.layoutIfNeeded()
        }
        animator.addCompletion { [self] _ in
            guard generation == settlementGeneration else { return }
            completeInteraction(finishing)
        }
        animator.startAnimation()
    }

    func cancelInteraction() {
        guard isInteracting else { return }
        restoreScrolling()
        if let settlement {
            guard settlementFinishes, let host else { return }
            settlementGeneration += 1
            let transform = host.view.layer.presentation()?.affineTransform() ?? host.view.transform
            let alpha = host.view.layer.presentation()?.opacity ?? Float(host.view.alpha)
            presentation?.stopAtCurrentPosition()
            settlement.stopAnimation(true)
            self.settlement = nil
            host.view.transform = transform
            host.view.alpha = CGFloat(alpha)
            translation = max(0, transform.ty)
        }
        endInteraction(cancelled: true, velocity: 0)
    }

    private func completeInteraction(_ completed: Bool) {
        guard let context else { return }
        self.context = nil
        settlement = nil
        pendingEnd = nil
        isInteracting = false
        restoreScrolling()
        if let host {
            if completed { host.view.removeFromSuperview() }
            host.view.transform = .identity
            host.view.alpha = 1
            host.additionalSafeAreaInsets.top = originalAdditionalTop
            host.view.isUserInteractionEnabled = originalInteractionEnabled
        }
        context.completeTransition(completed)
    }

    private func restoreScrolling() {
        for scroll in disabledScrolls { scroll.isScrollEnabled = true }
        disabledScrolls.removeAll()
        selectedScrolls.removeAll()
        touchedView = nil
    }
}

@MainActor
final class TradeSheetPresentationController: UIPresentationController, UIAdaptivePresentationControllerDelegate {
    private let driver: TradeSheetTransition
    private let dimmingView = UIView()
    private let backdrop = TradeSheetBackdrop()

    init(presentedViewController: UIViewController, presenting: UIViewController?, driver: TradeSheetTransition) {
        self.driver = driver
        super.init(presentedViewController: presentedViewController, presenting: presenting)
        delegate = self
    }

    override var shouldRemovePresentersView: Bool { false }

    override var frameOfPresentedViewInContainerView: CGRect {
        guard let containerView else { return .zero }
        let bounds = containerView.bounds
        // The regular-size-class card is this app's layout. The original layout1
        // geometry and card preparation remain unresolved in the recorded evidence.
        if traitCollection.horizontalSizeClass == .regular && traitCollection.verticalSizeClass == .regular {
            let width = min(600, max(0, bounds.width - 80))
            let height = min(860, max(0, bounds.height - 80))
            return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        }
        let top = containerView.safeAreaInsets.top + 10
        return CGRect(x: bounds.minX, y: bounds.minY + top, width: bounds.width, height: max(0, bounds.height - top))
    }

    override func presentationTransitionWillBegin() {
        super.presentationTransitionWillBegin()
        guard let containerView else { return }
        driver.presentationWillBegin()
        dimmingView.backgroundColor = .black
        dimmingView.alpha = 0
        dimmingView.isAccessibilityElement = false
        dimmingView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissFromBackdrop)))
        containerView.insertSubview(dimmingView, at: 0)
        layoutPresentedView()
        backdrop.attach(to: presentingViewController.view, cornerSource: dimmingView)
    }

    override func presentationTransitionDidEnd(_ completed: Bool) {
        super.presentationTransitionDidEnd(completed)
        if !completed { cleanUp() }
        driver.presentationDidEnd(completed)
    }

    override func dismissalTransitionWillBegin() {
        super.dismissalTransitionWillBegin()
        driver.dismissalWillBegin()
    }

    override func dismissalTransitionDidEnd(_ completed: Bool) {
        super.dismissalTransitionDidEnd(completed)
        if completed { cleanUp() }
        else { apply(dismissalProgress: 0) }
        driver.dismissalDidEnd(completed)
    }

    override func containerViewWillLayoutSubviews() {
        super.containerViewWillLayoutSubviews()
        layoutPresentedView()
    }

    private func layoutPresentedView() {
        guard let containerView, let presentedView else { return }
        dimmingView.frame = containerView.bounds
        let frame = frameOfPresentedViewInContainerView
        presentedView.bounds = CGRect(origin: .zero, size: frame.size)
        presentedView.center = CGPoint(x: frame.midX, y: frame.midY)
        presentedView.layer.cornerRadius = 32
        presentedView.layer.cornerCurve = .continuous
        presentedView.layer.maskedCorners = frame.maxY < containerView.bounds.maxY
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        presentedView.clipsToBounds = true
    }

    func apply(dismissalProgress progress: CGFloat) {
        dimmingView.alpha = (1 - progress) * 0.3
        backdrop.apply(dismissalProgress: progress, reduceMotion: driver.reduceMotion)
    }

    func stopAtCurrentPosition() {
        let alpha = dimmingView.layer.presentation()?.opacity ?? Float(dimmingView.alpha)
        dimmingView.layer.removeAllAnimations()
        dimmingView.alpha = CGFloat(alpha)
        backdrop.stopAtCurrentPosition()
    }

    private func cleanUp() {
        dimmingView.alpha = 0
        dimmingView.removeFromSuperview()
        backdrop.restore()
    }

    @objc private func dismissFromBackdrop() { driver.host?.dismiss(animated: true) }

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        driver.host?.control.allowsDismissal == true
    }

    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle { .none }
}

@MainActor
private final class TradeSheetAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let driver: TradeSheetTransition
    private let presenting: Bool

    init(driver: TradeSheetTransition, presenting: Bool) {
        self.driver = driver
        self.presenting = presenting
    }

    func transitionDuration(using context: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        guard context?.isAnimated != false else { return 0 }
        if driver.reduceMotion { return 0.15 }
        return presenting ? TradeSheetTransitionPolicy.presentationDuration : TradeSheetTransitionPolicy.dismissalDuration
    }

    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        let key: UITransitionContextViewKey = presenting ? .to : .from
        guard let view = context.view(forKey: key) else {
            context.completeTransition(false)
            return
        }
        let container = context.containerView
        let travel = CGAffineTransform(translationX: 0, y: container.bounds.height)
        if presenting {
            view.frame = driver.presentation?.frameOfPresentedViewInContainerView ?? container.bounds
            container.addSubview(view)
            view.transform = driver.reduceMotion ? .identity : travel
            view.alpha = driver.reduceMotion ? 0 : 1
            driver.presentation?.apply(dismissalProgress: 1)
        }
        let animations = { [self] in
            view.transform = presenting || driver.reduceMotion ? .identity : travel
            view.alpha = !presenting && driver.reduceMotion ? 0 : 1
            driver.presentation?.apply(dismissalProgress: presenting ? 0 : 1)
        }
        let completion: (Bool) -> Void = { [self] _ in
            let completed = !context.transitionWasCancelled
            if presenting != completed { view.removeFromSuperview() }
            view.transform = .identity
            view.alpha = 1
            if !completed { driver.presentation?.apply(dismissalProgress: presenting ? 1 : 0) }
            context.completeTransition(completed)
        }
        let duration = transitionDuration(using: context)
        if presenting && !driver.reduceMotion {
            UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 1,
                           initialSpringVelocity: 1, options: [.allowUserInteraction, .beginFromCurrentState],
                           animations: animations, completion: completion)
        } else {
            UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseIn, .beginFromCurrentState],
                           animations: animations, completion: completion)
        }
    }
}
#endif
