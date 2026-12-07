import SwiftUI

private struct RegistersHomeNavigationKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    /// A host disables per-page destinations when it registers routes at the stack root.
    /// Standalone feeds and pushed details keep their local destinations enabled by default.
    var registersHomeNavigation: Bool {
        get { self[RegistersHomeNavigationKey.self] }
        set { self[RegistersHomeNavigationKey.self] = newValue }
    }
}

private struct HomeNavigationDestination<Data: Hashable, Destination: View>: ViewModifier {
    let data: Data.Type
    let destination: (Data) -> Destination
    @Environment(\.registersHomeNavigation) private var registersHomeNavigation

    @ViewBuilder
    func body(content: Content) -> some View {
        if registersHomeNavigation {
            content.navigationDestination(for: data, destination: destination)
        } else {
            content
        }
    }
}

public extension View {
    /// Registers a typed route unless its host supplies a stable root registration.
    /// Cached Home pages disable this to avoid competing routes in their shared stack.
    func homeNavigationDestination<Data: Hashable, Destination: View>(
        for data: Data.Type,
        @ViewBuilder destination: @escaping (Data) -> Destination
    ) -> some View {
        modifier(HomeNavigationDestination(data: data, destination: destination))
    }
}
