import SwiftUI

/// The common control for sorting, market types and every other list filter.
/// Selection semantics belong to the caller: both single and multiple selections
/// use the same checkboxes and the same native menu.
public struct FilterDropdown<ID: Hashable>: View {
    public struct Option {
        public let id: ID
        public let title: String
        public let systemImage: String?
        public init(id: ID, title: String, systemImage: String? = nil) {
            self.id = id; self.title = title; self.systemImage = systemImage
        }
    }
    private let title: String
    private let options: [Option]
    private let selected: Set<ID>
    private let onSelect: (ID) -> Void
    private let allowsMultipleSelection: Bool
    private let showsTitle: Bool
    public init(_ title: String, options: [Option], selected: Set<ID>, allowsMultipleSelection: Bool = false,
                showsTitle: Bool = true, onSelect: @escaping (ID) -> Void) {
        self.title = title; self.options = options; self.selected = selected; self.onSelect = onSelect
        self.allowsMultipleSelection = allowsMultipleSelection
        self.showsTitle = showsTitle
    }
    public var body: some View {
        Menu {
            ForEach(options, id: \.id) { option in
                Button { onSelect(option.id) } label: {
                    HStack(spacing: 8) {
                        if let systemImage = option.systemImage {
                            Image(systemName: systemImage)
                        }
                        Text(LocalizedStringKey(option.title))
                        Spacer()
                        Image(systemName: selected.contains(option.id) ? "checkmark.square.fill" : "square")
                    }
                }
            }
        } label: {
            HStack(spacing: 7) {
                if showsTitle { Text(LocalizedStringKey(title)).foregroundStyle(DSColor.textSecondary) }
                if selected.count == 1, let option = options.first(where: { selected.contains($0.id) }) {
                    if let systemImage = option.systemImage {
                        Image(systemName: systemImage).foregroundStyle(DSColor.textPrimary)
                    }
                    Text(LocalizedStringKey(option.title)).foregroundStyle(DSColor.textPrimary).lineLimit(1)
                } else if selected.count > 1 {
                    Text("\(selected.count)").foregroundStyle(DSColor.accent).monospacedDigit()
                } else {
                    Text("All").foregroundStyle(DSColor.textPrimary)
                }
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(DSColor.textSecondary)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(minHeight: 44)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .menuActionDismissBehavior(allowsMultipleSelection ? .disabled : .automatic)
        .accessibilityLabel(Text(LocalizedStringKey(title)))
        .accessibilityValue(selected.count == 1 ? Text(LocalizedStringKey(options.first { selected.contains($0.id) }?.title ?? "All")) : Text("\(selected.count)"))
        .accessibilityIdentifier("filters.dropdown.\(title)")
    }
}
