import SwiftUI
import Observation

/// Root owns the active page's continuously sampled collapse progress.
@MainActor @Observable
public final class RootHeaderScrollState {
    public private(set) var activeScopeID: String?
    public private(set) var collapseProgress: Double = 0
    public var isBrandVisible: Bool { collapseProgress < 1 }
    @ObservationIgnored private var policy = RootHeaderScrollPolicy()

    public init() {}
    public func setActiveScope(_ id: String?) {
        policy.setActiveScope(id)
        activeScopeID = id
        publishProgress()
    }
    fileprivate func collapseProgress(for id: String) -> Double {
        activeScopeID == id ? collapseProgress : policy.collapseProgress(for: id)
    }
    func record(_ sample: RootScrollSample, scopeID: String, ownerID: String,
                            isActive: Bool, interaction: RootScrollInteraction) {
        policy.record(sample, scopeID: scopeID, ownerID: ownerID, isActive: isActive, interaction: interaction)
        publishProgress()
    }
    private func publishProgress() {
        let progress = policy.collapseProgress
        if collapseProgress != progress { collapseProgress = progress }
    }
}

struct RootHeaderScrollScope {
    let id: String
    let state: RootHeaderScrollState
    let isActive: Bool
    @MainActor var collapseProgress: Double { state.collapseProgress(for: id) }
}
private struct RootHeaderScrollScopeKey: EnvironmentKey {
    static let defaultValue: RootHeaderScrollScope? = nil
}
private struct RootRefreshLocksHeaderKey: EnvironmentKey {
    static let defaultValue = false
}
private struct RootScrollBottomClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}
private struct RootScrollTopClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var rootHeaderScrollScope: RootHeaderScrollScope? {
        get { self[RootHeaderScrollScopeKey.self] }
        set { self[RootHeaderScrollScopeKey.self] = newValue }
    }
    var rootRefreshLocksHeader: Bool {
        get { self[RootRefreshLocksHeaderKey.self] }
        set { self[RootRefreshLocksHeaderKey.self] = newValue }
    }
    var rootScrollBottomClearance: CGFloat {
        get { self[RootScrollBottomClearanceKey.self] }
        set { self[RootScrollBottomClearanceKey.self] = newValue }
    }
    var rootScrollTopClearance: CGFloat {
        get { self[RootScrollTopClearanceKey.self] }
        set { self[RootScrollTopClearanceKey.self] = newValue }
    }
}

/// Project spacing for the floating native tab bar, not a reconstructed native metric.
private enum RootScrollLayout {
    static let minimumBottomClearance: CGFloat = 88
    static let lastActionGap: CGFloat = 16
}

private struct RootContentUnderlap: ViewModifier {
    func body(content: Content) -> some View {
        // Read the root's original safe-area before the content ignores only the container.
        // Keyboard safe-area remains in force, including for the Search-role tab.
        GeometryReader { viewport in
            content
                .environment(\.rootScrollBottomClearance,
                             max(RootScrollLayout.minimumBottomClearance, viewport.safeAreaInsets.bottom)
                                + RootScrollLayout.lastActionGap)
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }
}

@MainActor
private final class OwningRootScrollObservation {
    var cache = RootScrollSampleCache()
    var sample: RootScrollSample? { cache.sample }
    var interaction: RootScrollInteraction = .idle
}

@MainActor
private struct OwningRootScroll: ViewModifier {
    let ownerID: String
    @Environment(\.rootHeaderScrollScope) private var scope
    @Environment(\.rootScrollBottomClearance) private var bottomClearance
    @Environment(\.rootScrollTopClearance) private var topClearance
    @Environment(\.isHomeCategoryPagerSettled) private var pagerSettled
    @Environment(\.rootRefreshLocksHeader) private var refreshLocksHeader
    @State private var observation = OwningRootScrollObservation()
    private var isActive: Bool { scope?.isActive == true && pagerSettled && !refreshLocksHeader }

    @ViewBuilder
    func body(content: Content) -> some View {
        if scope != nil { observed(content) }
        else { content }
    }

    private func observed(_ content: Content) -> some View {
        content
            .contentMargins(.top, topClearance, for: .scrollContent)
            .contentMargins(.bottom, bottomClearance, for: .scrollContent)
            .scrollEdgeEffectHidden(true, for: .bottom)
            .onScrollGeometryChange(for: RootScrollSample.self) { geometry in
                RootScrollSample(offsetY: Double(geometry.contentOffset.y),
                                 adjustedTopInset: Double(geometry.contentInsets.top),
                                 bottomInset: Double(geometry.contentInsets.bottom),
                                 contentHeight: Double(geometry.contentSize.height),
                                 viewportHeight: Double(geometry.containerSize.height))
            } action: { _, sample in
                guard observation.cache.record(sample, isActive: isActive) else { return }
                record(sample, interaction: observation.interaction)
            }
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .idle: observation.interaction = .idle
                case .tracking: observation.interaction = .tracking
                case .interacting: observation.interaction = .dragging
                case .decelerating: observation.interaction = .decelerating
                case .animating: observation.interaction = .animating
                @unknown default: observation.interaction = .idle
                }
                if let sample = observation.sample { record(sample, interaction: observation.interaction) }
            }
            .onChange(of: isActive) { _, active in
                if active, let sample = observation.sample { record(sample, interaction: .idle) }
            }
            .onChange(of: scope?.isActive == true ? scope?.state.activeScopeID : nil) { _, id in
                if id == scope?.id, isActive, let sample = observation.sample {
                    record(sample, interaction: .idle)
                }
            }
            .onChange(of: ownerID) { _, _ in
                if let sample = observation.sample { record(sample, interaction: .idle) }
            }
            .onChange(of: scope?.id) { _, _ in
                if let sample = observation.sample { record(sample, interaction: .idle) }
            }
    }

    private func record(_ sample: RootScrollSample, interaction: RootScrollInteraction) {
        guard let scope else { return }
        scope.state.record(sample, scopeID: scope.id, ownerID: ownerID, isActive: isActive, interaction: interaction)
    }

}

public extension View {
    /// Stable root/page identity; cached inactive pages cannot consume header movement.
    func rootHeaderScrollScope(id: String, state: RootHeaderScrollState, isActive: Bool) -> some View {
        environment(\.rootHeaderScrollScope, RootHeaderScrollScope(id: id, state: state, isActive: isActive))
    }
    /// Apply directly to the owning VERTICAL ScrollView/List, never a pager or horizontal rail.
    /// The same owner also controls last-action clearance and only its bottom iOS26 edge effect.
    func owningRootScroll(_ ownerID: String) -> some View { modifier(OwningRootScroll(ownerID: ownerID)) }
    /// Apply to root viewports only. It does not alter UITabBar or any pushed detail's policy.
    func rootContentUnderlap() -> some View { modifier(RootContentUnderlap()) }
}
