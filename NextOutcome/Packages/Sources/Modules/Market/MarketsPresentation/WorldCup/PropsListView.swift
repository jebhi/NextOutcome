//
//  PropsListView.swift
//  NextOutcome
//
//  Created by Sok Pich on 04/07/2026.
//

import SwiftUI
import MarketsDomain
import DesignSystem

/// The hub's Props tab: All / Awards / Player H2H / Group Futures chips over the series'
/// non-game events, rendered with the standard home cards.
struct PropsListView: View {
    /// The prop/futures events to filter and list.
    let props: [Event]
    /// The selected props sub-filter (two-way bound).
    @Binding var filter: PropsFilter
    @Binding var selectedFilters: Set<PropsFilter>
    var showsFilter = true

    var body: some View {
        VStack(spacing: DSLayout.spacing) {
            if showsFilter {
            FilterDropdown("Market type", options: PropsFilter.allCases.map { .init(id: $0, title: $0.title) },
                           selected: selectedFilters.isEmpty ? Set([.all]) : selectedFilters, allowsMultipleSelection: true) { option in
                filter = .all
                if option == .all { selectedFilters = [] }
                else if selectedFilters.contains(option) { selectedFilters.remove(option) }
                else { selectedFilters.insert(option) }
            }
            }
            let visible = props.filter { event in
                selectedFilters.isEmpty ? filter.matches(event) : selectedFilters.contains { $0.matches(event) }
            }.sorted { $0.volume > $1.volume }
            if visible.isEmpty {
                ContentUnavailableView("No markets", systemImage: "tray")
                    .padding(.vertical, DSLayout.spacingXLarge)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { event in
                        HomeCard(event: event)
                    }
                }
            }
        }
    }
}
