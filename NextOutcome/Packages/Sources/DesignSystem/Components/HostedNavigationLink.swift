import SwiftUI

/// Routes typed links across UIHostingController boundaries to the owning navigation stack.
public struct HostedNavigationAction {
    private let action: (AnyHashable) -> Void
    public init(_ action: @escaping (AnyHashable) -> Void) { self.action = action }
    public func callAsFunction<Value: Hashable>(_ value: Value) { action(AnyHashable(value)) }
}

private struct HostedNavigationActionKey: EnvironmentKey {
    static let defaultValue: HostedNavigationAction? = nil
}

public extension EnvironmentValues {
    var hostedNavigation: HostedNavigationAction? {
        get { self[HostedNavigationActionKey.self] }
        set { self[HostedNavigationActionKey.self] = newValue }
    }
}

public struct HostedNavigationLink<Value: Hashable, Label: View>: View {
    let value: Value
    let label: Label
    @Environment(\.hostedNavigation) private var navigate

    public init(value: Value, @ViewBuilder label: () -> Label) {
        self.value = value
        self.label = label()
    }

    public var body: some View {
        if let navigate {
            Button { navigate(value) } label: { label }
        } else {
            NavigationLink(value: value) { label }
        }
    }
}
