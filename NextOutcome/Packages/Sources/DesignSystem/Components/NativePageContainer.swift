import SwiftUI
#if canImport(UIKit)
import UIKit

/// Charts and other horizontal editors keep ownership of a drag that begins inside them.
protocol NativePageGesturePriority: AnyObject {}

/// Scroll progress is delivered directly to the capsule, without per-frame SwiftUI state.
@MainActor
public final class NativePageProgress {
    weak var control: CapsuleSegmentControl.Control?
    private(set) var position: CGFloat = 0
    private(set) var isMoving = false

    public init() {}

    func update(position: CGFloat, isMoving: Bool) {
        self.position = position
        self.isMoving = isMoving
        control?.trackPage(position: position, isMoving: isMoving)
    }
}

/// UIKit owns paging and child-controller lifetime. Each hosted page retains its own state.
public struct NativePageContainer<ID: Hashable, Content: View>: UIViewControllerRepresentable {
    public enum Animation: Equatable { case scrolling, detailSpring }

    private let ids: [ID]
    @Binding private var selection: ID
    private let progress: NativePageProgress?
    private let selectionRevision: UInt
    private let bounces: Bool
    private let onPageProgress: ((ID, ID, CGFloat, Bool) -> Void)?
    private let onDragBegan: (() -> Void)?
    private let animation: Animation
    private let loadsPagesOnDemand: Bool
    private let onMovementChanged: (Bool) -> Void
    private let content: (ID) -> Content

    public init(ids: [ID], selection: Binding<ID>, progress: NativePageProgress? = nil,
                animation: Animation = .scrolling, loadsPagesOnDemand: Bool = false,
                selectionRevision: UInt = 0, bounces: Bool = true,
                onPageProgress: ((ID, ID, CGFloat, Bool) -> Void)? = nil,
                onDragBegan: (() -> Void)? = nil,
                onMovementChanged: @escaping (Bool) -> Void = { _ in },
                @ViewBuilder content: @escaping (ID) -> Content) {
        self.ids = ids
        self._selection = selection
        self.selectionRevision = selectionRevision
        self.bounces = bounces
        self.onPageProgress = onPageProgress
        self.onDragBegan = onDragBegan
        self.progress = progress
        self.animation = animation
        self.loadsPagesOnDemand = loadsPagesOnDemand
        self.onMovementChanged = onMovementChanged
        self.content = content
    }

    public func makeUIViewController(context: Context) -> Controller { Controller() }

    public func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onSelection = { selection = $0 }
        controller.onMovement = onMovementChanged
        controller.onPageProgress = onPageProgress
        controller.onDragBegan = onDragBegan
        controller.progress = progress
        controller.animation = animation
        controller.loadsPagesOnDemand = loadsPagesOnDemand
        controller.allowsBounce = bounces
        controller.update(ids: ids, selected: selection, revision: selectionRevision, environment: context.environment, content: content)
    }

    public static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.stop()
        controller.onSelection = nil
        controller.onMovement = nil
        controller.onPageProgress = nil
        controller.onDragBegan = nil
    }

    public final class Controller: UIViewController, UIScrollViewDelegate {
        private let scroll = PagingScrollView()
        private var hosts: [ID: UIHostingController<PageContent>] = [:]
        private struct PageUpdate: Equatable {
            let revision: UInt
            let active: Bool
            let settled: Bool
        }
        private var applied: [ID: PageUpdate] = [:]
        private var contentRevision: UInt = 0
        private var lastActivePage: ID?
        private var viewportPage: Int?
        fileprivate var loadsPagesOnDemand = false
        fileprivate var allowsBounce = true {
            didSet { scroll.bounces = allowsBounce && ids.count > 1 }
        }
        private var ids: [ID] = []
        private var suppliedIDs: [ID] = []
        private var selected: ID?
        private var suppliedSelection: ID?
        private var suppliedRevision: UInt = 0
        private var requested: ID?
        private var environment: EnvironmentValues?
        private var content: ((ID) -> Content)?
        private var viewportWidth: CGFloat = 0
        private var moving = false
        private var layingOut = false
        private var isRTL = false
        private var springRunning = false
        private var springGeneration = 0
        private var springUpdates: UIUpdateLink?
        fileprivate var animation = Animation.scrolling
        fileprivate var onPageProgress: ((ID, ID, CGFloat, Bool) -> Void)?
        fileprivate var onDragBegan: (() -> Void)?
        fileprivate var onSelection: ((ID) -> Void)?
        fileprivate var onMovement: ((Bool) -> Void)?
        fileprivate var progress: NativePageProgress?

        public override func loadView() {
            view = UIView()
            view.backgroundColor = .systemBackground
            view.clipsToBounds = true
            scroll.delegate = self
            scroll.isPagingEnabled = true
            scroll.isDirectionalLockEnabled = true
            scroll.showsHorizontalScrollIndicator = false
            scroll.showsVerticalScrollIndicator = false
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.scrollsToTop = false
            scroll.backgroundColor = .clear
            view.addSubview(scroll)
        }

        public override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            guard !layingOut else { return }
            layingOut = true
            let oldWidth = viewportWidth
            let completesSpring = springRunning && oldWidth != view.bounds.width
            if completesSpring { cancelSpring() }
            let position = oldWidth > 0 ? scroll.contentOffset.x / oldWidth : physicalIndex(selected)
            scroll.frame = view.bounds
            viewportWidth = scroll.bounds.width
            scroll.contentSize = CGSize(width: viewportWidth * CGFloat(ids.count), height: scroll.bounds.height)
            for (index, id) in ids.enumerated() {
                hosts[id]?.view.frame = CGRect(x: physicalIndex(index) * viewportWidth, y: 0,
                                              width: viewportWidth, height: scroll.bounds.height)
            }
            if viewportWidth != oldWidth {
                scroll.setContentOffset(CGPoint(x: position * viewportWidth, y: 0), animated: false)
            }
            layingOut = false
            if completesSpring { align(animated: false) }
            else { publishProgress() }
        }

        public override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if let pop = navigationController?.interactivePopGestureRecognizer {
                scroll.panGestureRecognizer.require(toFail: pop)
            }
            align(animated: false)
        }

        fileprivate func update(ids supplied: [ID], selected next: ID, revision: UInt,
                                environment: EnvironmentValues, content: @escaping (ID) -> Content) {
            loadViewIfNeeded()
            var seen = Set<ID>()
            suppliedIDs = supplied.filter { seen.insert($0).inserted }
            self.environment = environment
            self.content = content
            contentRevision &+= 1
            let changed = suppliedSelection != next || suppliedRevision != revision
            suppliedRevision = revision
            suppliedSelection = next
            if changed { selected = next; requested = next }
            if changed && scroll.isDecelerating && !scroll.isTracking && !scroll.isDragging && ids.contains(next) {
                align(animated: !environment.accessibilityReduceMotion && environment.scenePhase == .active)
            } else if !scroll.isTracking && !scroll.isDragging && !scroll.isDecelerating {
                let directionChanged = reconcileDirection()
                reconcilePages()
                if changed || directionChanged || environment.accessibilityReduceMotion || environment.scenePhase != .active {
                    align(animated: changed && !environment.accessibilityReduceMotion
                          && !directionChanged && environment.scenePhase == .active && view.window != nil)
                }
            }
            updateContents()
        }

        @discardableResult
        private func reconcileDirection() -> Bool {
            let next = environment?.layoutDirection == .rightToLeft
            guard isRTL != next else { return false }
            isRTL = next
            view.setNeedsLayout()
            view.layoutIfNeeded()
            return true
        }

        private func physicalIndex(_ index: Int) -> CGFloat {
            CGFloat(NativePagePosition.physicalIndex(index, count: ids.count, rightToLeft: isRTL))
        }

        private func physicalIndex(_ id: ID?) -> CGFloat {
            physicalIndex(id.flatMap { ids.firstIndex(of: $0) } ?? 0)
        }

        private var logicalPosition: CGFloat {
            CGFloat(NativePagePosition.logicalPosition(offset: Double(scroll.contentOffset.x),
                                                       width: Double(viewportWidth), count: ids.count,
                                                       rightToLeft: isRTL))
        }

        private func reconcilePages() {
            guard suppliedIDs != ids else { return }
            for id in ids where !suppliedIDs.contains(id) {
                applied.removeValue(forKey: id)
                guard let host = hosts.removeValue(forKey: id) else { continue }
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
            }
            ids = suppliedIDs
            scroll.bounces = allowsBounce && ids.count > 1
            updateContents()
            view.setNeedsLayout()
            view.layoutIfNeeded()
            align(animated: false)
        }

        private func updateContents() {
            guard let environment, let content else { return }
            // Keep visited controllers (and their scroll positions). Rebind parked pages
            // with the newest environment and content when they approach the viewport.
            let visibleIndex = moving ? NativePagePosition.pageIndex(progress: Double(logicalPosition)) : nil
            viewportPage = visibleIndex
            let indices = loadsPagesOnDemand
                ? NativePagePosition.hostIndices(count: ids.count, selected: selected.flatMap { ids.firstIndex(of: $0) },
                                                 viewport: visibleIndex, previouslyActive: lastActivePage.flatMap { ids.firstIndex(of: $0) })
                : Array(ids.indices)
            for index in indices {
                let id = ids[index]
                let update = PageUpdate(revision: contentRevision, active: id == selected && !moving, settled: !moving)
                guard applied[id] != update else { continue }
                applied[id] = update
                let page = PageContent(content: content(id), environment: environment,
                                       active: update.active, settled: update.settled)
                if let host = hosts[id] {
                    host.rootView = page
                } else {
                    let host = UIHostingController(rootView: page)
                    host.safeAreaRegions = []
                    addChild(host)
                    host.view.backgroundColor = .clear
                    host.view.frame = CGRect(x: physicalIndex(index) * viewportWidth, y: 0,
                                             width: viewportWidth, height: scroll.bounds.height)
                    scroll.addSubview(host.view)
                    host.didMove(toParent: self)
                    hosts[id] = host
                }
                hosts[id]?.view.accessibilityElementsHidden = id != selected || moving
            }
            lastActivePage = moving ? nil : selected
        }

        private func align(animated: Bool) {
            guard viewportWidth > 0, !ids.isEmpty else { return }
            cancelSpring()
            let target = requested.flatMap { ids.contains($0) ? $0 : nil }
                ?? selected.flatMap { ids.contains($0) ? $0 : nil } ?? ids[0]
            let offset = CGPoint(x: physicalIndex(target) * viewportWidth, y: 0)
            let distance = abs(scroll.contentOffset.x - offset.x)
            let crossesPages = loadsPagesOnDemand && distance > viewportWidth + 0.5
            if animated && !crossesPages && distance > 0.5 {
                setMoving(true)
                if animation == .detailSpring { animateDetail(to: offset) }
                else { scroll.setContentOffset(offset, animated: true) }
            } else {
                if scroll.contentOffset != offset { scroll.setContentOffset(offset, animated: false) }
                requested = nil
                setMoving(false)
                commit(target)
            }
            publishProgress()
        }

        private func animateDetail(to offset: CGPoint) {
            springGeneration += 1
            let generation = springGeneration
            springRunning = true
            if springUpdates == nil {
                springUpdates = UIUpdateLink(view: scroll) { [weak self] _, _ in
                    guard let self, self.springRunning else { return }
                    self.publishProgress(visibleOffset: self.scroll.layer.presentation()?.bounds.origin.x)
                }
                springUpdates?.requiresContinuousUpdates = true
            }
            springUpdates?.isEnabled = true
            // DETAIL-NAVIGATION-BINDING proves these parameters for detail programmatic paging.
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.82,
                           initialSpringVelocity: 1, options: UIView.AnimationOptions(rawValue: 0x20002)) {
                self.scroll.contentOffset = offset
            } completion: { [weak self] _ in
                guard let self, self.springGeneration == generation else { return }
                self.springRunning = false
                self.springUpdates?.isEnabled = false
                self.settle()
            }
        }

        private func cancelSpring() {
            guard springRunning else { return }
            let visible = scroll.layer.presentation()?.bounds.origin ?? scroll.contentOffset
            springGeneration += 1
            springRunning = false
            springUpdates?.isEnabled = false
            scroll.layer.removeAllAnimations()
            scroll.setContentOffset(visible, animated: false)
        }

        public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            onDragBegan?()
            cancelSpring()
            requested = nil
            setMoving(true)
        }

        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !layingOut, !springRunning else { return }
            if loadsPagesOnDemand, moving,
               NativePagePosition.pageIndex(progress: Double(logicalPosition)) != viewportPage {
                updateContents()
            }
            publishProgress(from: scrollView)
        }

        public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle() }
        }

        public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
        public func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

        private func settle() {
            guard !ids.isEmpty else { return }
            if let requested, ids.contains(requested),
               abs(scroll.contentOffset.x - physicalIndex(requested) * viewportWidth) > 0.5 {
                align(animated: environment?.accessibilityReduceMotion != true)
                return
            }
            let index = min(ids.count - 1, max(0, NativePagePosition.pageIndex(progress: Double(logicalPosition)) ?? 0))
            let target = ids[index]
            requested = nil
            commit(target)
            setMoving(false)
            let directionChanged = reconcileDirection()
            reconcilePages()
            if directionChanged { align(animated: false) }
            publishProgress()
        }

        private func commit(_ id: ID) {
            guard selected != id else { return }
            selected = id
            updateContents()
            // UIKit layout/update callbacks must not synchronously mutate a SwiftUI binding.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.selected == id else { return }
                self.onSelection?(id)
            }
        }

        private func setMoving(_ value: Bool) {
            guard moving != value else { return }
            moving = value
            updateContents()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.moving == value else { return }
                self.onMovement?(value)
            }
        }

        private func publishProgress(from source: UIScrollView? = nil, visibleOffset: CGFloat? = nil) {
            let source = source ?? scroll
            // Gesture callbacks use the argument's bounds and offset, including rubber-banding.
            // A programmatic animation separately samples its visible position for the capsule.
            let offset = visibleOffset ?? (springRunning ? source.layer.presentation()?.bounds.origin.x : nil)
                ?? source.contentOffset.x
            guard let raw = NativePagePosition.progress(offset: Double(offset), width: Double(source.bounds.width)) else { return }
            let logical = isRTL ? Double(max(0, ids.count - 1)) - raw : raw
            progress?.update(position: CGFloat(logical), isMoving: moving)
            if let onPageProgress, let span = NativePagePosition.span(logical, count: ids.count) {
                onPageProgress(ids[span.lower], ids[span.upper], CGFloat(span.fraction), moving)
            }
        }

        fileprivate func stop() {
            cancelSpring()
            scroll.setContentOffset(scroll.contentOffset, animated: false)
            requested = nil
            setMoving(false)
            publishProgress()
        }

        private struct PageContent: View {
            let content: Content
            let environment: EnvironmentValues
            let active: Bool
            let settled: Bool

            var body: some View {
                var inherited = environment
                inherited.isHomeFeedActive = environment.isHomeFeedActive && active
                inherited.isHomeCategoryPagerSettled = settled
                return content.environment(\.self, inherited)
            }
        }
    }
}

private final class PagingScrollView: UIScrollView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = panGestureRecognizer.velocity(in: self)
        guard abs(velocity.x) > abs(velocity.y) else { return false }
        var touched = hitTest(panGestureRecognizer.location(in: self), with: nil)
        while let candidate = touched, candidate !== self {
            if candidate is NativePageGesturePriority || candidate is UIControl { return false }
            if let nested = candidate as? UIScrollView,
               nested.isScrollEnabled && (nested.alwaysBounceHorizontal || nested.contentSize.width > nested.bounds.width + 1) {
                return false
            }
            touched = candidate.superview
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}
#endif
