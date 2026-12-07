import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Routes dismissal to the trade session without dismissing its calling page.
public struct TradeSheetDismissAction {
    let action: (@MainActor () -> Void)?
    public var isPresented: Bool { action != nil }
    @MainActor public func callAsFunction() { action?() }
}

private struct TradeSheetDismissKey: EnvironmentKey {
    static let defaultValue = TradeSheetDismissAction(action: nil)
}

public extension EnvironmentValues {
    var tradeSheetDismiss: TradeSheetDismissAction {
        get { self[TradeSheetDismissKey.self] }
        set { self[TradeSheetDismissKey.self] = newValue }
    }
}

public extension View {
    func tradeSheet<Item: Identifiable, Sheet: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Sheet
    ) -> some View {
        #if os(iOS)
        background {
            TradeSheetPresenter(item: item, onDismiss: onDismiss, content: content)
                .frame(width: 0, height: 0)
        }
        #else
        sheet(item: item, onDismiss: onDismiss, content: content)
        #endif
    }

    func tradeSheet<Sheet: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Sheet
    ) -> some View {
        tradeSheet(item: Binding(
            get: { isPresented.wrappedValue ? TradeSheetBooleanItem() : nil },
            set: { isPresented.wrappedValue = $0 != nil }
        ), onDismiss: onDismiss) { _ in content() }
    }

    func tradeSheetDismissDisabled(_ disabled: @autoclosure @escaping () -> Bool) -> some View {
        #if os(iOS)
        background { TradeSheetDismissalGuard(disabled: disabled) }
            .interactiveDismissDisabled(disabled())
        #else
        interactiveDismissDisabled(disabled())
        #endif
    }
}

private struct TradeSheetBooleanItem: Identifiable { let id = 0 }

#if os(iOS)
@MainActor
final class TradeSheetPresentationControl {
    var condition: (() -> Bool)?
    var presentationActiveChanged: ((Bool) -> Void)?
    var disabled = false
    var availabilityChanged: (() -> Void)?
    var allowsDismissal: Bool { !disabled && (condition?() ?? true) }

    func setDisabled(_ value: Bool) {
        guard disabled != value else { return }
        disabled = value
        availabilityChanged?()
    }
}

private struct TradeSheetControlKey: EnvironmentKey {
    static let defaultValue: TradeSheetPresentationControl? = nil
}

extension EnvironmentValues {
    var tradeSheetPresentationControl: TradeSheetPresentationControl? {
        get { self[TradeSheetControlKey.self] }
        set { self[TradeSheetControlKey.self] = newValue }
    }
}

private struct TradeSheetDismissalGuard: UIViewRepresentable {
    let disabled: () -> Bool
    @Environment(\.tradeSheetPresentationControl) private var control

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        updateControl()
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { updateControl() }

    private func updateControl() {
        let disabled = disabled
        control?.condition = { !disabled() }
        control?.setDisabled(disabled())
    }
}

private struct TradeSheetPresenter<Item: Identifiable, Content: View>: UIViewControllerRepresentable {
    @Binding var item: Item?
    let onDismiss: (() -> Void)?
    let content: (Item) -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> TradeSheetAnchorController {
        let controller = TradeSheetAnchorController()
        context.coordinator.anchor = controller
        controller.onAppear = { [weak coordinator = context.coordinator] in coordinator?.schedule() }
        return controller
    }

    func updateUIViewController(_ controller: TradeSheetAnchorController, context: Context) {
        context.coordinator.update(item: $item, environment: context.environment,
                                   onDismiss: onDismiss, content: content)
    }

    static func dismantleUIViewController(_ controller: TradeSheetAnchorController, coordinator: Coordinator) {
        controller.onAppear = nil
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        weak var anchor: TradeSheetAnchorController?
        private var selection: Binding<Item?>?
        private var environment = EnvironmentValues()
        private var content: ((Item) -> Content)?
        private var onDismiss: (() -> Void)?
        private var state = TradeSheetPresentationState<Item.ID>()
        private var host: TradeSheetHostingController?
        private var presentedItem: Item?
        private var scheduled = false
        private var attached = true
        private var closeRequested = false
        private var closeAnimated = true
        private var closeCompletions: [() -> Void] = []

        func update(item: Binding<Item?>, environment: EnvironmentValues,
                    onDismiss: (() -> Void)?, content: @escaping (Item) -> Content) {
            selection = item
            self.environment = environment
            self.onDismiss = onDismiss
            self.content = content
            state.request(item.wrappedValue?.id)
            if !state.needsDismissal { presentedItem = item.wrappedValue }
            if environment.scenePhase != .active { host?.driver.cancelInteraction() }
            schedule()
        }

        func schedule() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                self.reconcile()
            }
        }

        func detach() {
            attached = false
            state.request(nil)
            host?.driver.cancelInteraction()
            schedule()
        }

        private func reconcile() {
            if attached { state.request(selection?.wrappedValue?.id) }
            if let host {
                guard state.phase == .shown else { return }
                if (!attached || state.needsDismissal || closeRequested), host.control.allowsDismissal {
                    state.willDismiss()
                    host.performDismiss(animated: attached && closeAnimated)
                } else if attached, let presentedItem {
                    host.rootView = hostedContent(presentedItem, host: host)
                }
                return
            }

            guard attached, environment.scenePhase == .active,
                  let item = selection?.wrappedValue, let anchor,
                  anchor.viewIfLoaded?.window != nil else { return }
            var presenter: UIViewController = anchor
            while let parent = presenter.parent { presenter = parent }
            guard presenter.presentedViewController == nil,
                  !presenter.isBeingPresented, !presenter.isBeingDismissed,
                  state.beginPresentation() != nil else { return }

            let host = TradeSheetHostingController()
            self.host = host
            presentedItem = item
            host.driver.reduceMotion = environment.accessibilityReduceMotion
            // Retain this session until teardown, including owner removal during submission.
            host.onDismissRequest = { [self, weak host] animated, completion in
                guard host?.control.allowsDismissal == true else { return }
                closeRequested = true
                closeAnimated = closeAnimated && animated
                if let completion { closeCompletions.append(completion) }
                schedule()
            }
            host.control.availabilityChanged = { [weak self, weak host] in
                if host?.control.allowsDismissal == false { host?.driver.cancelInteraction() }
                self?.schedule()
            }
            host.driver.onDismissalStarted = { [weak self, weak host] in
                self?.state.willDismiss()
                host?.control.presentationActiveChanged?(false)
            }
            host.driver.onDismissalEnded = { [self, weak host] completed in
                if !completed { host?.control.presentationActiveChanged?(true) }
                finishDismissal(completed)
            }
            host.driver.onPresentationEnded = { [self, weak host] completed in
                state.didPresent(completed)
                if completed { host?.control.presentationActiveChanged?(true) }
                if !completed { releaseHost() }
                if completed { schedule() }
            }
            host.rootView = hostedContent(item, host: host)
            presenter.present(host, animated: true)
        }

        private func hostedContent(_ item: Item, host: TradeSheetHostingController) -> AnyView {
            guard let content else { return AnyView(EmptyView()) }
            host.driver.reduceMotion = environment.accessibilityReduceMotion
            host.overrideUserInterfaceStyle = environment.colorScheme == .dark ? .dark : .light
            var inherited = environment
            inherited.tradeSheetPresentationControl = host.control
            inherited.tradeSheetDismiss = TradeSheetDismissAction(action: { [weak host] in
                host?.dismiss(animated: true)
            })
            return AnyView(content(item).environment(\.self, inherited))
        }

        private func finishDismissal(_ completed: Bool) {
            guard state.phase == .dismissing else { return }
            if attached { state.request(selection?.wrappedValue?.id) }
            let dismissedID = state.presentedID
            let clearSelection = state.didDismiss(completed)
            guard completed else {
                schedule()
                return
            }
            let completions = closeCompletions
            releaseHost()
            // A new selection, including nil -> the same ID, owns the next presentation.
            if attached, clearSelection, selection?.wrappedValue?.id == dismissedID {
                selection?.wrappedValue = nil
            }
            onDismiss?()
            completions.forEach { $0() }
            schedule()
        }

        private func releaseHost() {
            host?.onDismissRequest = nil
            host?.control.condition = nil
            host?.control.presentationActiveChanged = nil
            host?.control.availabilityChanged = nil
            host?.driver.onDismissalStarted = nil
            host?.driver.onDismissalEnded = nil
            host?.driver.onPresentationEnded = nil
            host = nil
            presentedItem = nil
            closeRequested = false
            closeAnimated = true
            closeCompletions.removeAll()
        }
    }
}

private final class TradeSheetAnchorController: UIViewController {
    var onAppear: (() -> Void)?
    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppear?()
    }
}

final class TradeSheetHostingController: UIHostingController<AnyView> {
    let control = TradeSheetPresentationControl()
    let driver = TradeSheetTransition()
    var onDismissRequest: ((Bool, (() -> Void)?) -> Void)?

    init() {
        super.init(rootView: AnyView(EmptyView()))
        driver.host = self
        modalPresentationStyle = .custom
        modalPresentationCapturesStatusBarAppearance = true
        transitioningDelegate = driver
        view.backgroundColor = .systemBackground
        view.accessibilityViewIsModal = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        if presentedViewController != nil {
            super.dismiss(animated: flag, completion: completion)
        } else if control.allowsDismissal {
            onDismissRequest?(flag, completion)
        }
    }

    func performDismiss(animated: Bool) { super.dismiss(animated: animated) }

    override func accessibilityPerformEscape() -> Bool {
        guard control.allowsDismissal else { return false }
        dismiss(animated: true)
        return true
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        driver.cancelInteraction()
        super.viewWillTransition(to: size, with: coordinator)
    }
}
#endif
