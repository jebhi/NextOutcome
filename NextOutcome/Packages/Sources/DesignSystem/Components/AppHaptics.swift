import Foundation
#if os(iOS)
import UIKit
#endif

@MainActor
public enum AppHaptics {
    public enum Effect: Equatable, Sendable { case selection, light, soft, medium, heavy }
    public nonisolated static let preferenceKey = "app.hapticsEnabled"
    public static var isEnabled: Bool { UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true }

    #if DEBUG
    static var record: ((Effect) -> Void)?
    #endif
    #if os(iOS)
    private static let selection = UISelectionFeedbackGenerator()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    #endif

    public static func emit(_ effect: Effect) {
        guard isEnabled else { return }
        #if DEBUG
        if let record { record(effect); return }
        #endif
        #if os(iOS)
        switch effect {
        case .selection: selection.selectionChanged()
        case .light: light.impactOccurred()
        case .soft: soft.impactOccurred()
        case .medium: medium.impactOccurred()
        case .heavy: heavy.impactOccurred()
        }
        #endif
    }

    public static func doubleTap() {
        guard isEnabled else { return }
        #if os(iOS)
        light.prepare()
        #endif
        emit(.light)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(160)) { emit(.light) }
    }
}
