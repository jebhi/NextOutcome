import SwiftUI
import UIKit

@MainActor
struct RootRefreshable: ViewModifier {
    let action: () async -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rootHeaderScrollScope) private var scope
    @Environment(\.isHomeCategoryPagerSettled) private var pagerSettled
    @Environment(\.scenePhase) private var scenePhase
    @State private var decoration: RootRefreshDecoration
    @State private var locksHeader = false
    @State private var gapCompensation: CGFloat = 0
    @State private var visible = false
    private var active: Bool { visible && scenePhase == .active && (scope?.isActive ?? true) && pagerSettled }

    init(action: @escaping () async -> Void, decoration: RootRefreshDecoration? = nil, homeFeedHaptics: Bool = false) {
        self.action = action
        _decoration = State(initialValue: decoration ?? RootRefreshDecoration(homeFeedHaptics: homeFeedHaptics))
    }

    func body(content: Content) -> some View {
        return content
            .scrollBounceBehavior(.always, axes: .vertical)
            .environment(\.rootRefreshLocksHeader, locksHeader)
            .refreshable {
                await decoration.nativeRefresh(action: action)
            }
            .offset(y: gapCompensation)
            .clipped()
            .overlay {
                RootRefreshDecorationBridge(decoration: decoration, reduceMotion: reduceMotion, active: active,
                                            action: action, headerLock: $locksHeader, extraGap: $gapCompensation)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onAppear { visible = true }
            .onDisappear { visible = false; decoration.suspend() }
    }
}

/// The native control can fire while the finger is still down. Both entry points share
/// one request, but a physical pull starts its release track on the pan's ended event.
@MainActor
final class RootRefreshDecoration: NSObject {
    private let homeFeedHaptics: Bool
    private let shakeDistance: Double
    private weak var scrollView: UIScrollView?
    private weak var control: UIRefreshControl?
    private weak var probe: RootRefreshProbe?
    private var originalTint: UIColor?
    private var observation: NSKeyValueObservation?
    private var insetObservation: NSKeyValueObservation?
    private weak var insetOwner: UIScrollView?
    private var restingTopInset: CGFloat = 0
    private var viewportTop: CGFloat = 0
    private var viewportSize: CGSize = .zero
    private var viewportSafeArea: UIEdgeInsets = .zero
    private var restingInsetCandidate: CGFloat?
    private var hasRestingInset: Bool { scrollView != nil && insetOwner === scrollView }
    private var observesNativeRefresh = false
    private var trackingPull = false
    private var pendingRelease: CheckedContinuation<Void, Never>?
    private var nativeActionActive = false
    private var runningNativeFallback = false
    private var request: Task<Void, Never>?
    private var reserveGap = false
    private var appliedGap: CGFloat = 0
    var action: (() async -> Void)?
    var setHeaderLocked: ((Bool) -> Void)?
    var setExtraGap: ((CGFloat) -> Void)?
    private var displayLink: CADisplayLink?
    private lazy var displayTarget = DisplayTarget(owner: self)
    private let glyph = RootRefreshGlyphView(frame: .zero)
    private var overpullSince: CFTimeInterval?
    private var armedDuringDrag = false
    private var softImpactTimer: Timer?
    private(set) var session: UUID?
    private var state: RootRefreshState
    private var beganAt: CFTimeInterval?
    private var firstVisibleAt: CFTimeInterval?
    private var finishedAt: CFTimeInterval?
    private var isFinishing = false
    private var viewportIsValid = true
    private var nativeSettledFrames = 0
    var isEnabled = false
    var reduceMotion = false {
        didSet {
            guard reduceMotion != oldValue else { return }
            if reduceMotion { stopSoftImpacts() }
            if session == nil { updatePull() }
            else { startDisplayLink(); renderFrame() }
        }
    }
    var onSettled: (() -> Void)?

    init(homeFeedHaptics: Bool = false) {
        self.homeFeedHaptics = homeFeedHaptics
        shakeDistance = homeFeedHaptics ? 154 : RootRefreshMotion.overpullDistance
        state = homeFeedHaptics ? RootRefreshState(armedDistance: 64, pullingDistance: 5) : RootRefreshState()
        super.init()
    }

    fileprivate func resolve(from probe: RootRefreshProbe) {
        guard isEnabled, probe.window != nil else { return }
        self.probe = probe
        viewportIsValid = true
        guard probe.bounds.width > 0, probe.bounds.height > 0 else { return }
        if let scroll = probe.resolvedScrollView, scroll.window === probe.window,
           matchesViewport(scroll, probe: probe), let refresh = scroll.refreshControl {
            attach(scroll: scroll, control: refresh)
            return
        }
        probe.resolvedScrollView = nil
        var ancestor = probe.superview
        while let container = ancestor {
            if let scroll = refreshScroll(in: container, matching: probe), let refresh = scroll.refreshControl {
                probe.resetRetries()
                probe.resolvedScrollView = scroll
                attach(scroll: scroll, control: refresh)
                return
            }
            ancestor = container.superview
        }
        probe.retryResolution()
    }

    private func refreshScroll(in view: UIView, matching probe: RootRefreshProbe) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.refreshControl != nil,
           scroll.alwaysBounceVertical || (scroll.contentSize.height > scroll.bounds.height && !scroll.alwaysBounceHorizontal),
           matchesViewport(scroll, probe: probe) {
            return scroll
        }
        // Search the local vertical viewport before reaching an outer horizontal pager.
        for child in view.subviews where child !== probe {
            if let scroll = refreshScroll(in: child, matching: probe) { return scroll }
        }
        return nil
    }

    private func matchesViewport(_ scroll: UIScrollView, probe: RootRefreshProbe) -> Bool {
        var viewport = scroll.convert(scroll.bounds, to: probe)
        if scroll === scrollView { viewport.origin.y -= appliedGap }
        let overlap = viewport.intersection(probe.bounds)
        let area = max(viewport.width * viewport.height, probe.bounds.width * probe.bounds.height)
        return area > 0 && !overlap.isNull && overlap.width * overlap.height / area > 0.85
    }

    private func attach(scroll: UIScrollView, control refresh: UIRefreshControl) {
        guard scrollView !== scroll || control !== refresh else {
            if let probe, !observesNativeRefresh {
                if glyph.superview !== probe || viewportSize != probe.bounds.size || viewportSafeArea != probe.safeAreaInsets {
                    measureViewport(scroll, in: probe)
                    probe.addSubview(glyph)
                    layoutGlyph()
                }
            }
            return
        }
        removeDecoration()
        scrollView = scroll
        control = refresh
        originalTint = refresh.tintColor
        if !refresh.isRefreshing, insetOwner !== scroll || session == nil {
            measureRest(in: scroll)
            insetOwner = scroll
        }
        observesNativeRefresh = refresh.isRefreshing && (session == nil || !hasRestingInset)
        if hasRestingInset, !observesNativeRefresh {
            if glyph.isAvailable { refresh.tintColor = .clear }
            probe?.addSubview(glyph)
        }
        scroll.panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        observation = scroll.observe(\.contentOffset, options: [.initial, .new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updatePull() }
        }
        insetObservation = scroll.observe(\.adjustedContentInset, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updatePull() }
        }
        updatePull()
        if session != nil || !hasRestingInset || observesNativeRefresh {
            startDisplayLink()
            renderFrame()
        }
    }

    private func updatePull() {
        guard isEnabled, hasRestingInset, !observesNativeRefresh,
              let scroll = scrollView, let control else { return }
        let pan = scroll.panGestureRecognizer.state
        if beganAt == nil, !trackingPull, !control.isRefreshing, !scroll.isTracking, !scroll.isDecelerating,
           pan != .began && pan != .changed { measureRest(in: scroll) }
        layoutGlyph()
        if beganAt == nil {
            // UIKit may publish its first returning offset before our pan target gets .ended.
            if trackingPull, pan == .ended || pan == .cancelled { return }
            let pull = max(0, -Double(scroll.contentOffset.y + restingTopInset))
            state.pull(pull)
            if scroll.isDragging && !reduceMotion && pull >= shakeDistance {
                if overpullSince == nil { overpullSince = CACurrentMediaTime() }
                startDisplayLink()
            } else {
                overpullSince = nil
            }
            updatePullHaptics()
            renderPull()
        } else if firstVisibleAt == nil, finishedAt == nil, glyph.canRevealFirstStroke {
            startDisplayLink()
        }
    }

    private var canPlayPullHaptics: Bool {
        guard homeFeedHaptics, isEnabled, session == nil, !runningNativeFallback,
              glyph.isAvailable, glyph.window != nil, let scroll = scrollView, scroll.isDragging else { return false }
        let pan = scroll.panGestureRecognizer.state
        return pan == .began || pan == .changed
    }

    private var shouldPlaySoftImpacts: Bool {
        canPlayPullHaptics && !reduceMotion && overpullSince != nil && AppHaptics.isEnabled
    }

    private func updatePullHaptics() {
        let armed = canPlayPullHaptics && state.phase == .armed
        let enteredArmed = armed && !armedDuringDrag
        armedDuringDrag = armed
        if enteredArmed { AppHaptics.emit(.light) }

        guard shouldPlaySoftImpacts else { stopSoftImpacts(); return }
        guard softImpactTimer == nil else { return }
        let interval: TimeInterval = 0.08
        let timer = Timer(fire: Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.softImpactTimer === timer else { timer.invalidate(); return }
                guard self.shouldPlaySoftImpacts else { self.stopSoftImpacts(); return }
                AppHaptics.emit(.soft)
            }
        }
        softImpactTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopSoftImpacts() {
        softImpactTimer?.invalidate()
        softImpactTimer = nil
    }

    private func endPullHaptics() {
        armedDuringDrag = false
        stopSoftImpacts()
    }

    private func measureRest(in scroll: UIScrollView) {
        restingTopInset = scroll.adjustedContentInset.top
        if let probe { measureViewport(scroll, in: probe) }
    }

    private func measureViewport(_ scroll: UIScrollView, in probe: RootRefreshProbe) {
        viewportSize = probe.bounds.size
        viewportSafeArea = probe.safeAreaInsets
        viewportTop = scroll.convert(scroll.bounds, to: probe).minY - probe.contentShift + restingTopInset
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard isEnabled, pan === scrollView?.panGestureRecognizer else { return }
        switch pan.state {
        case .began, .changed:
            trackingPull = true
            if let scroll = scrollView, session != nil, scroll.contentOffset.y + restingTopInset > 1,
               pan.translation(in: scroll).y < 0 { reserveGap = false }
            updatePull()
        case .ended:
            trackingPull = false
            endPullHaptics()
            if state.phase == .armed || pendingRelease != nil, let action {
                _ = startRequest(action: action, physicalRelease: true)
            }
            releaseNativeWaiter()
        case .cancelled, .failed:
            trackingPull = false
            endPullHaptics()
            state.suspend()
            releaseNativeWaiter()
            if session == nil { renderPull() }
        default: break
        }
    }

    private func releaseNativeWaiter() {
        let waiter = pendingRelease
        pendingRelease = nil
        waiter?.resume()
    }

    func nativeRefresh(action: @escaping () async -> Void) async {
        guard isEnabled, !nativeActionActive else { return }
        nativeActionActive = true
        defer { nativeActionActive = false }
        if let request { await request.value; return }
        guard session == nil else { return }
        guard hasRestingInset, !observesNativeRefresh, glyph.isAvailable, let scroll = scrollView else {
            endPullHaptics()
            runningNativeFallback = true
            defer { runningNativeFallback = false }
            setHeaderLocked?(true)
            await action()
            setHeaderLocked?(false)
            return
        }
        let pan = scroll.panGestureRecognizer.state
        if trackingPull || pan == .began || pan == .changed {
            // Keep UIKit's action open across an early valueChanged. A cancelled pull
            // also releases this waiter, without creating a request.
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if Task.isCancelled { continuation.resume() }
                    else { pendingRelease = continuation }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.releaseNativeWaiter() }
            }
            if let request { await request.value }
        } else if let request = startRequest(action: action) {
            await withTaskCancellationHandler { await request.value } onCancel: { request.cancel() }
        }
    }

    private func startRequest(action: @escaping () async -> Void, physicalRelease: Bool = false) -> Task<Void, Never>? {
        guard session == nil, !runningNativeFallback, glyph.isAvailable,
              let id = begin(reduceMotion: reduceMotion, physicalRelease: physicalRelease) else { return nil }
        setHeaderLocked?(true)
        let task = Task { @MainActor in
            await action()
            await self.finish(session: id)
        }
        request = task
        return task
    }

    private func renderPull() {
        let motion = RootRefreshMotion(pullDistance: state.pullDistance, elapsed: nil,
                                       finishingElapsed: nil, reduceMotion: reduceMotion,
                                       overpullElapsed: overpullSince.map { CACurrentMediaTime() - $0 } ?? 0,
                                       armedDistance: state.armedDistance, shakeDistance: shakeDistance)
        glyph.draw(motion: motion, visible: state.phase != .idle, isRefreshing: false)
    }

    private func layoutGlyph() {
        guard let scroll = scrollView, let probe else { return }
        let displayedOffset = session != nil && !scroll.isDragging
            ? scroll.layer.presentation()?.bounds.minY ?? scroll.bounds.minY
            : scroll.bounds.minY
        let reveal = max(0, -displayedOffset - restingTopInset)
        // UIKit may return the list all the way to rest before the trace finishes.
        // Only add the part of the 64 pt gap that the actual scroll offset hasn't supplied.
        let exit = finishedAt.map { CACurrentMediaTime() - $0 }
        let held = reserveGap ? CGFloat(RootRefreshMotion.heldGap(finishingElapsed: exit, reduceMotion: reduceMotion)) : 0
        updateExtraGap(max(0, held - reveal))
        let frame = CGRect(x: 0, y: viewportTop, width: probe.bounds.width, height: max(reveal, held))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if glyph.frame != frame { glyph.frame = frame }
        glyph.layoutIfNeeded()
        CATransaction.commit()
    }

    private func updateExtraGap(_ height: CGFloat) {
        guard abs(height - appliedGap) >= 0.25 || (height == 0 && appliedGap != 0) else { return }
        appliedGap = height
        setExtraGap?(height)
    }

    func begin(reduceMotion: Bool, physicalRelease: Bool = false) -> UUID? {
        guard isEnabled, viewportIsValid, hasRestingInset, !observesNativeRefresh,
              session == nil else { return nil }
        // Every armed physical release and non-gesture refresh enters the same session.
        reserveGap = physicalRelease || state.phase == .armed || (scrollView.map { $0.contentOffset.y + restingTopInset <= 1 } ?? false)
        if state.phase == .armed {
            guard state.release() else { return nil }
        } else {
            state.pull(max(state.pullDistance, state.armedDistance))
            guard state.start() else { return nil }
        }
        endPullHaptics()
        self.reduceMotion = reduceMotion
        let id = UUID()
        session = id
        overpullSince = nil
        beganAt = CACurrentMediaTime()
        firstVisibleAt = nil
        finishedAt = nil
        nativeSettledFrames = 0
        if let probe { resolve(from: probe) }
        startDisplayLink()
        renderFrame(displayTime: beganAt)
        return id
    }

    func finish(session id: UUID) async {
        guard session == id, !isFinishing, let beganAt else { return }
        isFinishing = true
        guard isEnabled, hasRestingInset, !observesNativeRefresh, control != nil else { settle(); return }
        if firstVisibleAt == nil { renderFrame(displayTime: CACurrentMediaTime()) }
        do {
            // UIKit can reveal the gap after the request has already returned.
            while session == id, isEnabled, hasRestingInset, !observesNativeRefresh, control != nil {
                let remaining = (firstVisibleAt ?? beganAt) + RootRefreshMotion.minimumDisplayDuration - CACurrentMediaTime()
                guard remaining > 0 else { break }
                try await Task.sleep(for: .seconds(remaining))
            }
            guard session == id else { return }
            guard isEnabled, hasRestingInset, !observesNativeRefresh, control != nil else { settle(); return }
            finishedAt = CACurrentMediaTime()
        } catch {
            guard session == id else { return }
            // A cancelled partial stroke has no full logo to retract.
            firstVisibleAt = nil
        }
        guard session == id else { return }
        if finishedAt == nil { finishedAt = CACurrentMediaTime() }
        // Exit the glyph alongside UIKit's native inset retraction.
        state.complete()
        if isEnabled, control != nil {
            startDisplayLink()
            renderFrame(startsExit: true)
        } else {
            settle()
        }
    }

    private func startDisplayLink() {
        guard isEnabled, control != nil, displayLink == nil else { return }
        let link = CADisplayLink(target: displayTarget, selector: #selector(DisplayTarget.frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func renderFrame(displayTime: CFTimeInterval? = nil, startsExit: Bool = false) {
        guard isEnabled else { return }
        guard let control, let scroll = scrollView else {
            if state.phase == .finishing { settle() }
            else {
                stopDisplayLink()
                glyph.hide()
                probe?.scheduleResolution()
            }
            return
        }
        if !hasRestingInset || observesNativeRefresh {
            // A first attachment during refresh has no trustworthy idle inset.
            // Keep UIKit's indicator until its return animation has settled.
            let presentationY = scroll.layer.presentation()?.bounds.minY ?? scroll.bounds.minY
            let atRest = !control.isRefreshing && !scroll.isDragging && !scroll.isDecelerating
                && abs(presentationY - scroll.bounds.minY) < 1
            let stableInset = restingInsetCandidate == scroll.contentInset.top
            restingInsetCandidate = scroll.contentInset.top
            nativeSettledFrames = atRest && stableInset ? nativeSettledFrames + 1 : 0
            guard nativeSettledFrames >= 2 else { return }
            measureRest(in: scroll)
            insetOwner = scroll
            observesNativeRefresh = false
            nativeSettledFrames = 0
            if glyph.isAvailable { control.tintColor = .clear }
            probe?.addSubview(glyph)
            updatePull()
        }
        guard let beganAt else {
            if overpullSince != nil && scroll.isDragging && !reduceMotion {
                renderPull()
            } else {
                stopDisplayLink()
            }
            return
        }
        let now = CACurrentMediaTime()
        layoutGlyph()
        if firstVisibleAt == nil, finishedAt == nil, glyph.canRevealFirstStroke { firstVisibleAt = displayTime }
        let elapsed = firstVisibleAt.map { max(0, now - $0) } ?? 0
        glyph.draw(motion: .init(pullDistance: state.pullDistance, elapsed: elapsed,
                                 finishingElapsed: finishedAt.map { now - $0 }, reduceMotion: reduceMotion),
                   visible: firstVisibleAt != nil || (finishedAt == nil && glyph.canRevealFirstStroke), isRefreshing: true,
                   releaseStart: finishedAt == nil ? firstVisibleAt : nil, reduceMotion: reduceMotion)
        if startsExit, homeFeedHaptics, !glyph.isHidden, glyph.window != nil {
            AppHaptics.emit(.medium)
        }
        if state.phase == .finishing { settleIfReady() }
        else if elapsed >= RootRefreshMotion.minimumDisplayDuration ||
                    (firstVisibleAt == nil && !glyph.canRevealFirstStroke && now - beganAt >= RootRefreshMotion.minimumDisplayDuration) {
            stopDisplayLink()
        }
    }

    private func settleIfReady() {
        guard state.phase == .finishing else { return }
        guard let scroll = scrollView, let control else { settle(); return }
        let exitComplete = appliedGap == 0 && (reduceMotion
            || finishedAt.map { CACurrentMediaTime() - $0 >= RootRefreshMotion.exitDuration } == true)
        let presentationY = scroll.layer.presentation()?.bounds.origin.y ?? scroll.bounds.origin.y
        let stableInset = restingInsetCandidate == scroll.contentInset.top
        restingInsetCandidate = scroll.contentInset.top
        let retractionComplete = !control.isRefreshing && stableInset
            && (scroll.isDragging || abs(presentationY - scroll.bounds.origin.y) < 1)
        nativeSettledFrames = retractionComplete && exitComplete ? nativeSettledFrames + 1 : 0
        if nativeSettledFrames >= 2 { settle() }
    }

    private func settle() {
        let shouldNotify = state.reset()
        session = nil
        request = nil
        reserveGap = false
        updateExtraGap(0)
        beganAt = nil
        firstVisibleAt = nil
        finishedAt = nil
        isFinishing = false
        stopDisplayLink()
        glyph.hide()
        if isEnabled, !hasRestingInset || observesNativeRefresh { startDisplayLink() }
        guard shouldNotify else { return }
        // State notification is deferred outside scroll KVO and UIKit layout callbacks.
        let callback = onSettled
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session == nil else { return }
            self.setHeaderLocked?(false)
            callback?()
        }
    }

    func suspend() {
        isEnabled = false
        viewportIsValid = false
        suspendViewport()
        probe = nil
    }

    fileprivate func viewportRemoved(_ probe: RootRefreshProbe) {
        guard self.probe === probe else { return }
        viewportIsValid = false
        suspendViewport()
        self.probe = nil
    }

    private func suspendViewport() {
        stopDisplayLink()
        removeDecoration()
        state.suspend()
        nativeSettledFrames = 0
        if state.phase == .finishing { settle() }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func removeDecoration() {
        scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(handlePan(_:)))
        trackingPull = false
        endPullHaptics()
        releaseNativeWaiter()
        if appliedGap != 0 {
            appliedGap = 0
            DispatchQueue.main.async { [weak self] in
                if let self, self.appliedGap == 0 { self.setExtraGap?(0) }
            }
        }
        overpullSince = nil
        observation = nil
        insetObservation = nil
        restingInsetCandidate = nil
        observesNativeRefresh = false
        nativeSettledFrames = 0
        if let control { control.tintColor = originalTint }
        glyph.hide()
        glyph.removeFromSuperview()
        scrollView = nil
        control = nil
    }

    @MainActor
    private final class DisplayTarget: NSObject {
        weak var owner: RootRefreshDecoration?
        init(owner: RootRefreshDecoration) { self.owner = owner }
        @objc func frame(_ link: CADisplayLink) { owner?.renderFrame(displayTime: CACurrentMediaTime()) }
    }
}

private struct RootRefreshDecorationBridge: UIViewRepresentable {
    let decoration: RootRefreshDecoration
    let reduceMotion: Bool
    let active: Bool
    let action: () async -> Void
    @Binding var headerLock: Bool
    @Binding var extraGap: CGFloat

    func makeUIView(context: Context) -> RootRefreshProbe {
        let view = RootRefreshProbe()
        view.decoration = decoration
        return view
    }
    func updateUIView(_ view: RootRefreshProbe, context: Context) {
        view.contentShift = extraGap
        decoration.reduceMotion = reduceMotion
        decoration.action = action
        decoration.setHeaderLocked = { headerLock = $0 }
        decoration.setExtraGap = { value in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { extraGap = value }
        }
        decoration.isEnabled = active
        if active { view.scheduleResolution() }
        else { decoration.suspend() }
    }
    static func dismantleUIView(_ view: RootRefreshProbe, coordinator: ()) {
        view.decoration?.viewportRemoved(view)
        view.decoration = nil
    }
}

private final class RootRefreshProbe: UIView {
    weak var decoration: RootRefreshDecoration?
    var contentShift: CGFloat = 0
    // Survives decoration detachment when a retained tab becomes inactive.
    weak var resolvedScrollView: UIScrollView?
    private var resolutionScheduled = false
    private var retries = 0
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { decoration?.viewportRemoved(self) }
        else { scheduleResolution() }
    }
    override func didMoveToSuperview() { super.didMoveToSuperview(); scheduleResolution() }
    override func layoutSubviews() { super.layoutSubviews(); scheduleResolution() }

    func scheduleResolution() {
        guard decoration?.isEnabled == true, !resolutionScheduled else { return }
        resolutionScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.resolutionScheduled = false
            self.decoration?.resolve(from: self)
        }
    }

    func retryResolution() {
        guard retries < 5, !resolutionScheduled else { return }
        retries += 1
        resolutionScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.resolutionScheduled = false
            self.decoration?.resolve(from: self)
        }
    }

    func resetRetries() { retries = 0 }
}

private final class RootRefreshGlyphView: UIView {
    private struct Row: Decodable {
        let top: Int
        let y: Int
        let height: Int
    }

    private struct Atlas {
        let image: CGImage
        let rows: [Row]

        init?() {
            func url(_ ext: String) -> URL? {
                Bundle.main.url(forResource: "RootRefreshFrames", withExtension: ext, subdirectory: "ShellAssets")
                    ?? Bundle.main.url(forResource: "RootRefreshFrames", withExtension: ext)
            }
            guard let png = url("png"), let image = UIImage(contentsOfFile: png.path)?.cgImage,
                  let json = url("json"), let data = try? Data(contentsOf: json),
                  let rows = try? JSONDecoder().decode([Row].self, from: data),
                  image.width == 16 * 64, rows.count == 17,
                  rows.allSatisfy({ $0.height > 0 && $0.top >= 0 && $0.top + $0.height <= 150 && $0.y >= 0 && $0.y + $0.height <= image.height })
            else { return nil }
            for reduced in [false, true] {
                for frame in RootRefreshMotion.releaseFrames {
                    let row = rows[RootRefreshMotion.tile(for: frame, reduceMotion: reduced) / 16]
                    guard row.top == 0, row.height == 150 else { return nil }
                }
            }
            self.image = image
            self.rows = rows
        }

        func contentsRect(for tile: Int) -> CGRect {
            let row = rows[tile / 16]
            return CGRect(x: CGFloat(tile % 16) / 16, y: CGFloat(row.y) / CGFloat(image.height),
                          width: 1.0 / 16, height: CGFloat(row.height) / CGFloat(image.height))
        }
    }

    private static let atlas = Atlas()
    var isAvailable: Bool { Self.atlas != nil }
    private let ink = CALayer()
    private let coverage = CALayer()
    private var currentTile = 0
    private var drawingWithReducedMotion: Bool?
    // The first ink occupies rows 77...83 below the recorded category divider.
    var canRevealFirstStroke: Bool { bounds.width > 0 && bounds.height >= 84 / CGFloat(RootRefreshMotion.pixelsPerPoint) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "root.refreshIndicator"
        clipsToBounds = true
        isHidden = true
        coverage.contents = Self.atlas?.image
        coverage.contentsGravity = .resize
        ink.mask = coverage
        layer.addSublayer(ink)
        updateTint()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RootRefreshGlyphView, _: UITraitCollection) in
            view.updateTint()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateTint() {
        ink.backgroundColor = traitCollection.userInterfaceStyle == .dark
            ? UIColor(DSColor.textSecondary).resolvedColor(with: traitCollection).cgColor
            : UIColor(red: 124 / 255, green: 133 / 255, blue: 141 / 255, alpha: 1).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateContents()
    }

    private func updateContents() {
        guard let atlas = Self.atlas else { return }
        let row = atlas.rows[currentTile / 16]
        let scale = CGFloat(RootRefreshMotion.pixelsPerPoint)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ink.frame = CGRect(x: bounds.midX - 32 / scale, y: CGFloat(row.top) / scale,
                           width: 64 / scale, height: CGFloat(row.height) / scale)
        coverage.frame = ink.bounds
        coverage.contentsRect = atlas.contentsRect(for: currentTile)
        CATransaction.commit()
    }

    private func setTile(_ tile: Int) {
        guard currentTile != tile else { return }
        currentTile = tile
        updateContents()
    }

    private func playRelease(since start: CFTimeInterval, reduceMotion: Bool) {
        guard drawingWithReducedMotion != reduceMotion, let atlas = Self.atlas else { return }
        let trace = CAKeyframeAnimation(keyPath: "contentsRect")
        trace.calculationMode = .discrete
        trace.timingFunction = CAMediaTimingFunction(name: .linear)
        trace.keyTimes = RootRefreshMotion.releaseKeyTimes.map { NSNumber(value: $0) }
        trace.values = RootRefreshMotion.releaseFrames.map { frame in
            let tile = RootRefreshMotion.tile(for: frame, reduceMotion: reduceMotion)
            return NSValue(cgRect: atlas.contentsRect(for: tile))
        }
        trace.duration = RootRefreshMotion.minimumDisplayDuration
        trace.beginTime = coverage.convertTime(start, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setTile(RootRefreshMotion.formedFrame - RootRefreshMotion.firstFrame)
        coverage.add(trace, forKey: "releaseTrace")
        CATransaction.commit()
        drawingWithReducedMotion = reduceMotion
    }

    private func stopRelease() {
        guard drawingWithReducedMotion != nil else { return }
        coverage.removeAnimation(forKey: "releaseTrace")
        drawingWithReducedMotion = nil
    }

    func draw(motion: RootRefreshMotion, visible: Bool, isRefreshing: Bool,
              releaseStart: CFTimeInterval? = nil, reduceMotion: Bool = false) {
        isHidden = !visible
        accessibilityLabel = isRefreshing ? "Refreshing" : "Pull to refresh"
        if let releaseStart, CACurrentMediaTime() - releaseStart < RootRefreshMotion.minimumDisplayDuration {
            playRelease(since: releaseStart, reduceMotion: reduceMotion)
        } else {
            stopRelease()
            setTile(RootRefreshMotion.tile(for: motion.frame, reduceMotion: reduceMotion))
        }
        if motion.pulsesLogo {
            guard ink.animation(forKey: "pulse") == nil else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.4
            pulse.duration = 0.6
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            ink.add(pulse, forKey: "pulse")
        } else if ink.animation(forKey: "pulse") != nil {
            ink.removeAnimation(forKey: "pulse")
        }
    }

    func hide() {
        stopRelease()
        ink.removeAnimation(forKey: "pulse")
        isHidden = true
    }
}

public extension View {
    func rootRefreshable(homeFeedHaptics: Bool = false, _ action: @escaping () async -> Void) -> some View {
        modifier(RootRefreshable(action: action, homeFeedHaptics: homeFeedHaptics))
    }
}
