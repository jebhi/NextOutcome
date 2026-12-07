import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A reversible drag commits only at the far edge. Returning motion remains grabbable.
public struct SlideToConfirm: View {
    private let title: LocalizedStringKey
    private let amountText: String?
    private let amountInput: String?
    private let amountPrefix: String
    private let amountMaxDecimals: Int
    private let isEnabled: Bool
    private let isBusy: Bool
    private let hasEmptyAmount: Bool
    private let tint: Color
    private let validate: () -> Bool
    private let onConfirm: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption) private var amountPointSize: CGFloat = 13
    @State private var state = SlideConfirmationState()

    public init(_ title: LocalizedStringKey, amountText: String? = nil,
                amountInput: String? = nil, amountPrefix: String = "$", amountMaxDecimals: Int = 2,
                isEnabled: Bool = true, isBusy: Bool = false, hasEmptyAmount: Bool = false,
                tint: Color = DSColor.accent, validate: @escaping () -> Bool = { true },
                onConfirm: @escaping () -> Void) {
        self.title = title; self.amountText = amountText; self.amountInput = amountInput
        self.amountPrefix = amountPrefix; self.amountMaxDecimals = amountMaxDecimals
        self.isEnabled = isEnabled; self.isBusy = isBusy
        self.hasEmptyAmount = hasEmptyAmount
        self.tint = tint; self.validate = validate; self.onConfirm = onConfirm
    }

    public var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let thumbWidth = min(max(width * 0.76, 170), max(44, width - 44))
            let travel = max(0, width - thumbWidth - 8)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: state.returnStarted == nil)) { timeline in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint)
                    if isBusy {
                        HStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("Submitting").font(.headline).foregroundStyle(.white)
                        }.frame(maxWidth: .infinity)
                    } else {
                        Capsule().fill(DSColor.background)
                            .frame(width: thumbWidth, height: 56)
                            .overlay {
                                HStack(spacing: 6) {
                                    Text(title).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.65)
                                        .frame(maxWidth: .infinity)
                                    if let amountText {
                                        CurrencyInputNumber(input: amountInput ?? canonicalInput(amountText),
                                            prefix: amountInput == nil ? (amountText.contains("$") ? "$" : "") : amountPrefix,
                                            maxDecimals: amountMaxDecimals, pointSize: amountPointSize, color: tint,
                                            isActive: !isBusy, showsCursor: false,
                                            maximumWidth: max(0, (thumbWidth - 24) * 0.38), role: .buttonAmount)
                                    }
                                    Image(systemName: "chevron.right.2").font(.subheadline.weight(.bold))
                                }.foregroundStyle(tint).padding(.horizontal, 12)
                            }
                            .overlay {
                                SlideConfirmationTouchSurface(isEnabled: (isEnabled || hasEmptyAmount) && !isBusy,
                                    changed: { translation in
                                        state.drag(translation: translation, travel: travel,
                                                   enabled: isEnabled, busy: isBusy, at: Date(), feedback: emit)
                                }, ended: {
                                    if hasEmptyAmount, !isEnabled, !isBusy { AppHaptics.doubleTap(); return }
                                    if state.end(travel: travel, enabled: isEnabled && validate(), busy: isBusy,
                                                 reduceMotion: reduceMotion, at: Date(), feedback: emit) { onConfirm() }
                                }, cancelled: {
                                    state.cancel(reduceMotion: reduceMotion, at: Date())
                                })
                                .id(hasEmptyAmount)
                                .accessibilityHidden(true)
                            }
                            .offset(x: 4 + min(travel, max(0, state.presentationOffset(at: timeline.date))))
                            .contentShape(Capsule())
                    }
                }
            }
        }
        .frame(height: 64)
        .opacity(isEnabled || isBusy ? 1 : 0.42)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint("Double tap to confirm the simulated order.")
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isBusy ? Text("Submitting") : isEnabled ? Text("Ready") : Text("Unavailable"))
        .disabled((!isEnabled && !hasEmptyAmount) || isBusy)
        .accessibilityAction { if state.confirmAccessibly(enabled: isEnabled && validate(), busy: isBusy) { onConfirm() } }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { state.reset(reduceMotion: reduceMotion, at: Date()) }
        }
        .onChange(of: isBusy) { _, busy in
            if !busy { state.reset(reduceMotion: reduceMotion, at: Date()) }
        }
        .onChange(of: amountText) { _, _ in state.reset(reduceMotion: reduceMotion, at: Date()) }
        .onChange(of: amountInput) { _, _ in state.reset(reduceMotion: reduceMotion, at: Date()) }
        .task(id: state.returnStarted) {
            guard let started = state.returnStarted else { return }
            do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
            state.finishReturn(started: started)
        }
        .accessibilityIdentifier("trade.slideToConfirm")
    }

    /// Compatibility for the existing USD-margin caller. This only recovers its
    /// display buffer; order validation/amounts continue to use that caller's ledger.
    private func canonicalInput(_ text: String) -> String {
        let format = CurrencyInputFormatting(locale: locale)
        return text.replacingOccurrences(of: format.groupingSeparator, with: "")
            .replacingOccurrences(of: format.decimalSeparator, with: ".")
            .filter { $0.isNumber || $0 == "." }
    }

    private func emit(_ feedback: SlideConfirmationState.Feedback) {
        switch feedback {
        case .heavy: AppHaptics.emit(.heavy)
        case .doubleTap: AppHaptics.doubleTap()
        }
    }
    private var accessibilityTitle: Text {
        if let amountText { return Text(title) + Text(verbatim: " " + amountText) }
        return Text(title)
    }
}

#if os(iOS)
/// Reject vertical movement before recognition so the native scroll/sheet pan can own it.
private struct SlideConfirmationTouchSurface: UIViewRepresentable {
    let isEnabled: Bool
    let changed: (CGFloat) -> Void
    let ended: () -> Void
    let cancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(surface: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = isEnabled
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.surface = self
        if let pan = view.gestureRecognizers?.first, pan.isEnabled != isEnabled {
            pan.isEnabled = isEnabled
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: SlideConfirmationTouchSurface
        init(surface: SlideConfirmationTouchSurface) { self.surface = surface }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard surface.isEnabled, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                surface.changed(recognizer.translation(in: recognizer.view?.window).x)
            case .ended:
                surface.changed(recognizer.translation(in: recognizer.view?.window).x)
                surface.ended()
            case .cancelled, .failed:
                surface.cancelled()
            default:
                break
            }
        }
    }
}
#else
private struct SlideConfirmationTouchSurface: View {
    let isEnabled: Bool
    let changed: (CGFloat) -> Void
    let ended: () -> Void
    let cancelled: () -> Void

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard isEnabled, abs(value.translation.width) > abs(value.translation.height) else { return }
                    changed(value.translation.width)
                }
                .onEnded { _ in ended() })
    }
}
#endif
