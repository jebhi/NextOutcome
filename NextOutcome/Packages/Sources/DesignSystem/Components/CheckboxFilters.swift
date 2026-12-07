import SwiftUI

public struct CheckboxFilters: View {
    public struct Item: Identifiable {
        public let id: String
        public let title: String
        public let symbol: String
        public init(id: String, title: String, symbol: String? = nil) {
            self.id = id; self.title = title; self.symbol = symbol ?? TopicSymbol.name(for: title)
        }
    }
    private let items: [Item]
    private let selected: Set<String>
    private let onToggle: (String) -> Void
    private let title: String
    public init(_ title: String = "Market type", items: [Item], selected: Set<String>, onToggle: @escaping (String) -> Void) {
        self.title = title; self.items = items; self.selected = selected; self.onToggle = onToggle
    }
    public var body: some View {
        FilterDropdown(title, options: items.map { .init(id: $0.id, title: $0.title, systemImage: $0.symbol) }, selected: selected, allowsMultipleSelection: true, onSelect: onToggle)
        .accessibilityIdentifier("filters.checkboxes")
    }
}
