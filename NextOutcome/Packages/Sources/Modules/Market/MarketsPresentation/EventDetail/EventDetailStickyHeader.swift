#if os(iOS)
import SwiftUI
import UIKit
import DesignSystem

/// Observes the title's owning scroll view without publishing scroll offsets to SwiftUI.
@MainActor
final class EventDetailScrollCoordinator {
    private weak var marker: UIView?
    private weak var dock: EventDetailHeaderDock?
    private weak var scroll: UIScrollView?
    private var observation: NSKeyValueObservation?
    private var enabled = false

    func register(marker: UIView) {
        self.marker = marker
        attach()
    }

    func remove(marker: UIView) {
        guard self.marker === marker else { return }
        self.marker = nil
        detach()
        dock?.present(headerBottom: 0, enabled: false)
    }

    func register(dock: EventDetailHeaderDock, enabled: Bool) {
        self.dock = dock
        self.enabled = enabled
        attach()
    }

    func remove(dock: EventDetailHeaderDock) {
        guard self.dock === dock else { return }
        self.dock = nil
        detach()
    }

    func attach() {
        guard enabled, let marker, let dock, marker.window != nil,
              marker.window === dock.window else {
            detach()
            dock?.present(headerBottom: 0, enabled: false)
            return
        }
        var ancestor = marker.superview
        var owner: UIScrollView?
        while let current = ancestor {
            if let scrollView = current as? UIScrollView {
                owner = scrollView
                break
            }
            ancestor = current.superview
        }
        if scroll !== owner {
            detach()
            scroll = owner
            observation = owner?.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
        update()
    }

    func update() {
        guard enabled, let marker, let dock, let scroll,
              marker.window != nil, marker.window === dock.window,
              !scroll.isHidden else {
            dock?.present(headerBottom: 0, enabled: false)
            return
        }
        let rect = marker.convert(marker.bounds, to: dock)
        dock.present(headerBottom: Double(rect.maxY), enabled: true)
    }

    private func detach() {
        observation?.invalidate()
        observation = nil
        scroll = nil
    }
}

/// The landmark ends at the full title/cover, before auxiliary rows and the legend.
struct EventDetailTitleLandmark: UIViewRepresentable {
    let coordinator: EventDetailScrollCoordinator

    func makeUIView(context: Context) -> Landmark {
        let view = Landmark()
        view.coordinator = coordinator
        return view
    }

    func updateUIView(_ view: Landmark, context: Context) {
        coordinator.register(marker: view)
    }

    static func dismantleUIView(_ view: Landmark, coordinator: Void) {
        view.coordinator?.remove(marker: view)
    }

    final class Landmark: UIView {
        weak var coordinator: EventDetailScrollCoordinator?
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.register(marker: self)
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            coordinator?.attach()
        }
    }
}

struct EventDetailStickyHeader<Content: View>: UIViewControllerRepresentable {
    let coordinator: EventDetailScrollCoordinator
    let enabled: Bool
    let content: Content

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller(content: content, locale: context.environment.locale,
                                    colorScheme: context.environment.colorScheme, coordinator: coordinator)
        controller.loadViewIfNeeded()
        coordinator.register(dock: controller.dock, enabled: enabled)
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        controller.host.rootView = LocalizedContent(content: content, locale: context.environment.locale,
                                                   colorScheme: context.environment.colorScheme)
        coordinator.register(dock: controller.dock, enabled: enabled)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController controller: Controller, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = controller.host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(CGFloat(EventDetailHeaderLayout.compactHeight), size.height.rounded(.up)))
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: Void) {
        controller.scrollCoordinator.remove(dock: controller.dock)
    }

    struct LocalizedContent: View {
        let content: Content
        let locale: Locale
        let colorScheme: ColorScheme

        var body: some View {
            content.environment(\.locale, locale).environment(\.colorScheme, colorScheme)
        }
    }

    final class Controller: UIViewController {
        let host: UIHostingController<LocalizedContent>
        let dock = EventDetailHeaderDock()
        let scrollCoordinator: EventDetailScrollCoordinator

        init(content: Content, locale: Locale, colorScheme: ColorScheme, coordinator: EventDetailScrollCoordinator) {
            host = UIHostingController(rootView: LocalizedContent(content: content, locale: locale, colorScheme: colorScheme))
            scrollCoordinator = coordinator
            super.init(nibName: nil, bundle: nil)
            overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func loadView() {
            view = dock
            dock.coordinator = scrollCoordinator
            addChild(host)
            host.view.backgroundColor = .clear
            dock.content.addSubview(host.view)
            host.view.frame = dock.content.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.didMove(toParent: self)
        }
    }
}

/// An opaque clipped cover expands over content while its text fades into place.
/// Its outer frame fits the compact content and stays independent of scroll progress.
@MainActor
final class EventDetailHeaderDock: UIView {
    weak var coordinator: EventDetailScrollCoordinator?
    let content = UIView()
    private let cover = UIView()
    private let separator = UIView()
    private var headerBottom = 0.0
    private var isEnabled = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true
        cover.backgroundColor = UIColor(DSColor.background)
        cover.clipsToBounds = true
        addSubview(cover)
        cover.addSubview(content)
        separator.backgroundColor = UIColor(DSColor.separator)
        cover.addSubview(separator)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        coordinator?.attach()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyPresentation()
        coordinator?.update()
    }

    func present(headerBottom: Double, enabled: Bool) {
        guard self.headerBottom != headerBottom || isEnabled != enabled else { return }
        self.headerBottom = headerBottom
        isEnabled = enabled
        applyPresentation()
    }

    private func applyPresentation() {
        let progress = isEnabled ? EventDetailHeaderLayout.progress(headerBottom: headerBottom) : 0
        let height = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let visibleHeight = isEnabled ? EventDetailHeaderLayout.revealedHeight(headerBottom: headerBottom, height: Double(height)) : 0
        cover.frame = CGRect(x: 0, y: 0, width: bounds.width, height: CGFloat(visibleHeight))
        content.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        content.center = CGPoint(x: bounds.width / 2, y: height / 2)
        content.transform = CGAffineTransform(translationX: 0, y: CGFloat(EventDetailHeaderLayout.contentTranslation(headerBottom: headerBottom)))
        content.alpha = progress
        separator.frame = CGRect(x: 0, y: max(0, cover.bounds.height - 0.5), width: bounds.width, height: 0.5)
        cover.isHidden = progress == 0
        content.accessibilityElementsHidden = progress < 1
        CATransaction.commit()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        isEnabled && content.alpha > 0.95 && cover.frame.contains(point)
    }
}
#endif
