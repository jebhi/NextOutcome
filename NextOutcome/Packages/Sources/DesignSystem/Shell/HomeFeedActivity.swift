import SwiftUI

private struct HomeFeedActivityKey: EnvironmentKey {
    static let defaultValue = true
}
private struct HomeCategoryPagerSettledKey: EnvironmentKey {
    static let defaultValue = true
}

private struct HomeCategoryActivity: ViewModifier {
    let isSelected: Bool
    @Environment(\.isHomeCategoryPagerSettled) private var isSettled

    func body(content: Content) -> some View {
        content.environment(\.isHomeFeedActive, isSelected && isSettled)
    }
}

public extension View {
    /// Resume live quotes and pagination once the selected category finishes sliding.
    func homeCategoryActivity(isSelected: Bool) -> some View {
        modifier(HomeCategoryActivity(isSelected: isSelected))
    }
}

public extension EnvironmentValues {
    /// Owning vertical owners ignore transient geometry while the horizontal pager is moving.
    var isHomeCategoryPagerSettled: Bool {
        get { self[HomeCategoryPagerSettledKey.self] }
        set { self[HomeCategoryPagerSettledKey.self] = newValue }
    }

    /// Cached Home pages pause continuous work while another category is selected.
    /// Standalone screens and pushed details remain active by default.
    var isHomeFeedActive: Bool {
        get { self[HomeFeedActivityKey.self] }
        set { self[HomeFeedActivityKey.self] = newValue }
    }
}
