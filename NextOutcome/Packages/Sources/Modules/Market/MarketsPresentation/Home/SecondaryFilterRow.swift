import SwiftUI
import MarketsDomain
import DesignSystem

public struct HomeFilterRow: View {
    private let viewModel: EventListViewModel
    private let isPolitics: Bool
    private let allSubTopicPillID = "__home_subtopic_all__"

    public init(viewModel: EventListViewModel, isPolitics: Bool = false) {
        self.viewModel = viewModel
        self.isPolitics = isPolitics
    }

    // These are the two category shortcuts on the Politics page. Each ID is a Gamma tag.
    private var shortcuts: [Tag] {
        if isPolitics {
            return [Tag(id: "789", label: "US Politics", slug: "us-politics"),
                    Tag(id: "101426", label: "International Politics", slug: "international-politics")]
        }
        return viewModel.subTopicChips
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !shortcuts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        SubSectionPillButton(
                            "All",
                            isSelected: viewModel.selectedSubTopicTagID == nil && viewModel.selectedSubTopicTagIDs.isEmpty,
                            minHeight: 36,
                            horizontalPadding: 14,
                            pillID: allSubTopicPillID
                        ) {
                            if viewModel.setSubTopicSelection(tagID: nil) {
                                Task { await viewModel.load() }
                            }
                        }
                        .accessibilityIdentifier("subcategory.all")
                        ForEach(shortcuts) { tag in
                            let selected = viewModel.selectedSubTopicTagID == tag.id
                            SubSectionPillButton(
                                isSelected: selected,
                                minHeight: 36,
                                horizontalPadding: 13,
                                pillID: tag.id,
                                action: {
                                    if viewModel.setSubTopicSelection(tagID: tag.id) {
                                        Task { await viewModel.load() }
                                    }
                                }
                            ) {
                                Label(LocalizedStringKey(tag.label), systemImage: symbol(for: tag))
                            }
                            .accessibilityIdentifier("subcategory.\(tag.id)")
                        }
                    }
                    .subSectionPillTrack(selectedID: viewModel.selectedSubTopicTagID ?? allSubTopicPillID)
                    .padding(.vertical, 2)
                }
            }
            Menu {
                if !viewModel.subTopicChips.isEmpty {
                    Menu("Market type") {
                        choice("All", selected: viewModel.selectedSubTopicTagID == nil) {
                            Task { await viewModel.selectSubTopicChip(tagID: nil) }
                        }
                        ForEach(viewModel.subTopicChips) { tag in
                            choice(tag.label, selected: viewModel.selectedSubTopicTagID == tag.id) {
                                Task { await viewModel.selectSubTopicChip(tagID: tag.id) }
                            }
                        }
                    }
                }
                if viewModel.showsSortFilter {
                    Menu("Sort") {
                        ForEach(EventListViewModel.MarketSort.options(for: viewModel.status), id: \.self) { sort in
                            choice(sort.title, selected: sort == viewModel.sort) { Task { await viewModel.setSort(sort) } }
                        }
                    }
                }
                if viewModel.showsStatusFilter {
                    Menu("Status") {
                        ForEach(EventListViewModel.MarketStatus.allCases, id: \.self) { status in
                            choice(status.title, selected: status == viewModel.status) { Task { await viewModel.setStatus(status) } }
                        }
                    }
                }
                Menu("Period") {
                    ForEach(EventListViewModel.MarketPeriod.allCases, id: \.self) { period in
                        choice(period.title, selected: period == viewModel.period) { Task { await viewModel.setPeriod(period) } }
                    }
                }
                Menu("Visibility") {
                    choice("Hide sports", selected: viewModel.hideSports) { viewModel.toggleHideSports() }
                    choice("Hide crypto", selected: viewModel.hideCrypto) { viewModel.toggleHideCrypto() }
                    choice("Hide earnings", selected: viewModel.hideEarnings) { viewModel.toggleHideEarnings() }
                }
                Button("Clear filter") { Task { await viewModel.clearFilters() } }
                if isPolitics {
                    HostedNavigationLink(value: MidtermsHubDestination()) { Text("2026 Midterms Predictions") }
                }
            } label: {
                Text("All Events").font(.headline.weight(.bold)).foregroundStyle(DSColor.textPrimary)
                    .frame(minHeight: 34, alignment: .leading)
            }
            .menuStyle(.button).buttonStyle(.plain)
            .accessibilityHint(Text("Filters"))
            .accessibilityIdentifier("home.filters")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func symbol(for tag: Tag) -> String {
        switch tag.slug {
        case "us-politics": "building.columns.fill"
        case "international-politics": "globe.europe.africa.fill"
        default: TopicSymbol.name(for: tag.slug)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(LocalizedStringKey(title), systemImage: "checkmark") }
            else { Text(LocalizedStringKey(title)) }
        }
    }
}

public struct AdvancedFilterRow: View {
    private let viewModel: EventListViewModel
    public init(viewModel: EventListViewModel) { self.viewModel = viewModel }
    public var body: some View { HomeFilterRow(viewModel: viewModel) }
}
