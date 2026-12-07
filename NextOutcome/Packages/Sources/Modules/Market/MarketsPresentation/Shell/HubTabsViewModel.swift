import Foundation
import Observation
import MarketsDomain
import DesignSystem

/// Combines Gamma's ranked topics with the international and US Predict navigation.
@MainActor
@Observable
public final class HubTabsViewModel {
    public private(set) var tabs = HubTab.fallbackNav
    private let fetchRelatedTags: FetchRelatedTagsUseCase
    private var isLoading = false
    private var hasLoaded = false

    public init(fetchRelatedTags: FetchRelatedTagsUseCase) {
        self.fetchRelatedTags = fetchRelatedTags
    }

    public func loadDynamicTabsIfNeeded() async {
        guard !hasLoaded, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard let tags = try? await fetchRelatedTags.execute(slug: "top-navbar"),
              !tags.isEmpty, !Task.isCancelled else { return }
        tabs = HubTab.predictionNavigation(ranked: tags.map { .topic($0.slug, $0.label, $0.id) })
        hasLoaded = true
    }
}
