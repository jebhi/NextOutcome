import SwiftUI

public struct HomeCategoryPager<Content: View>: View {
    @Environment(\.homeRailProgress) private var railProgress
    private let tabs: [HubTab]
    @Binding private var selectedID: String
    private let content: (HubTab) -> Content

    public init(tabs: [HubTab], selectedID: Binding<String>,
                @ViewBuilder content: @escaping (HubTab) -> Content) {
        self.tabs = tabs
        _selectedID = selectedID
        self.content = content
    }

    public var body: some View {
        #if canImport(UIKit)
        NativePageContainer(ids: tabs.map(\.id), selection: $selectedID,
                            loadsPagesOnDemand: true,
                            selectionRevision: railProgress?.tapRevision ?? 0,
                            bounces: false,
                            onPageProgress: railProgress.map { progress in
                                { progress.update(lower: $0, upper: $1, fraction: $2, moving: $3) }
                            }, onDragBegan: { railProgress?.rail?.stopJump() }) { id in
            if let tab = tabs.first(where: { $0.id == id }) { content(tab) }
        }
        .accessibilityIdentifier("home.categoryPager")
        #else
        SwiftUIHomeCategoryPager(tabs: tabs, selectedID: $selectedID, content: content)
        #endif
    }
}

private struct SwiftUIHomeCategoryPager<Content: View>: View {
    private let tabs: [HubTab]
    @Binding private var selectedID: String
    private let content: (HubTab) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollID: String?
    @State private var settledID: String?
    @State private var phase: ScrollPhase = .idle
    @State private var programmaticTarget: String?
    @State private var didSetInitialPosition = false

    public init(tabs: [HubTab], selectedID: Binding<String>,
                @ViewBuilder content: @escaping (HubTab) -> Content) {
        self.tabs = tabs
        _selectedID = selectedID
        self.content = content
        let validTabs = Self.uniqueTabs(tabs)
        let initial = validTabs.first(where: { $0.id == selectedID.wrappedValue })?.id ?? validTabs.first?.id
        _scrollID = State(initialValue: initial)
        _settledID = State(initialValue: initial)
    }

    private var pages: [HubTab] { Self.uniqueTabs(tabs) }
    private var ids: [String] { pages.map(\.id) }

    public var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                let width = max(1, viewport.size.width)
                let height = max(1, viewport.size.height)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(pages) { tab in
                            content(tab)
                                .environment(\.isHomeCategoryPagerSettled,
                                             phase == .idle && programmaticTarget == nil && scrollID == selectedID)
                                .frame(width: width, height: height)
                                .id(tab.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .frame(width: width, height: height)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $scrollID, anchor: .leading)
                .clipped()
                .onScrollPhaseChange { _, next in
                    phase = next
                    if next == .tracking || next == .interacting {
                        // A new touch takes ownership immediately, including during an animation.
                        programmaticTarget = nil
                    }
                    if next == .idle { commitSettledPage(proxy: proxy) }
                }
                .onAppear {
                    guard !didSetInitialPosition else { return }
                    didSetInitialPosition = true
                    reconcilePages(proxy: proxy)
                }
                .onChange(of: ids) { _, _ in
                    // Catalogue updates must not reposition content under an active finger.
                    // The idle callback reconciles the final target against the current IDs.
                    if phase == .idle, programmaticTarget == nil || legal(programmaticTarget) == nil {
                        reconcilePages(proxy: proxy)
                    }
                }
                .onChange(of: viewport.size.width) { _, _ in
                    // The stable scroll target is remeasured at the new viewport size.
                    // Keep the view identity; rebuilding the scroll view would lose page state.
                    if phase == .idle, programmaticTarget == nil, let target = preferredPosition() {
                        align(to: target, animated: false, proxy: proxy)
                    }
                }
                .onChange(of: selectedID) { _, requested in
                    guard let target = legal(requested) ?? ids.first else { return }
                    if target != scrollID || (programmaticTarget != nil && programmaticTarget != target) {
                        align(to: target, animated: !reduceMotion && target == requested, proxy: proxy)
                    }
                    if target != requested, phase == .idle { commitSettledPage(proxy: proxy) }
                }
                .onChange(of: scrollID) { _, _ in
                    // SwiftUI can publish its final target after the idle phase callback.
                    if phase == .idle, programmaticTarget == nil { commitSettledPage(proxy: proxy) }
                }
                .onChange(of: reduceMotion) { _, reduced in
                    if reduced, let target = preferredPosition() { align(to: target, animated: false, proxy: proxy) }
                }
            }
        }
        .accessibilityIdentifier("home.categoryPager")
    }

    private static func uniqueTabs(_ tabs: [HubTab]) -> [HubTab] {
        var seen = Set<String>()
        return tabs.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }
    private func legal(_ id: String?) -> String? {
        guard let id, ids.contains(id) else { return nil }
        return id
    }
    private func preferredPosition() -> String? {
        // Preserve an explicit rail request when the catalogue updates in the same render.
        let requested = selectedID != settledID ? legal(selectedID) : nil
        return legal(programmaticTarget) ?? requested ?? legal(scrollID) ?? legal(settledID) ?? legal(selectedID) ?? ids.first
    }
    private func reconcilePages(proxy: ScrollViewProxy) {
        guard let target = preferredPosition() else {
            programmaticTarget = nil; scrollID = nil; settledID = nil
            return
        }
        align(to: target, animated: false, proxy: proxy)
        if phase == .idle { commitSettledPage(proxy: proxy) }
    }
    private func align(to target: String, animated: Bool, proxy: ScrollViewProxy) {
        guard legal(target) != nil else { return }
        if animated {
            programmaticTarget = target
            withAnimation(.smooth(duration: 0.32)) {
                scrollID = target
                // The ID binding can already equal an intermediate visible page.
                // An explicit request still redirects an older in-flight destination.
                proxy.scrollTo(target, anchor: .leading)
            }
        } else {
            programmaticTarget = nil
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                scrollID = target
                proxy.scrollTo(target, anchor: .leading)
            }
        }
    }
    private func commitSettledPage(proxy: ScrollViewProxy) {
        guard phase == .idle, let target = legal(scrollID) ?? legal(settledID) ?? legal(selectedID) ?? ids.first else { return }
        // A superseding rail request must not be overwritten by an old animation's idle event.
        if let requested = legal(programmaticTarget), target != requested { return }
        programmaticTarget = nil
        settledID = target
        if scrollID != target { align(to: target, animated: false, proxy: proxy) }
        if selectedID != target { selectedID = target }
    }
}
