import SwiftUI
import MarketsDomain
import DesignSystem

struct SubTopicChipRow: View {
    let chips: [Tag]
    let selectedTagIDs: Set<String>
    let onSelect: (String) -> Void
    var body: some View {
        CheckboxFilters(items: chips.map { .init(id: $0.id, title: $0.label, symbol: TopicSymbol.name(for: $0.slug)) },
                        selected: selectedTagIDs, onToggle: onSelect)
            .padding(.horizontal, DSLayout.margin)
    }
}
