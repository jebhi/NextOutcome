#if os(iOS)
import SwiftUI
import UIKit

/// Retains the navigation stack's edge swipe when this page supplies its own header.
struct EventDetailNavigationBridge: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private weak var popGesture: UIGestureRecognizer?
        private weak var originalDelegate: UIGestureRecognizerDelegate?
        private var originallyEnabled = true

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let navigationController,
                  navigationController.viewControllers.count > 1,
                  let gesture = navigationController.interactivePopGestureRecognizer else { return }
            popGesture = gesture
            originalDelegate = gesture.delegate
            originallyEnabled = gesture.isEnabled
            gesture.delegate = nil
            gesture.isEnabled = true
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let popGesture else { return }
            popGesture.delegate = originalDelegate
            popGesture.isEnabled = originallyEnabled
            self.popGesture = nil
        }
    }
}
#endif
