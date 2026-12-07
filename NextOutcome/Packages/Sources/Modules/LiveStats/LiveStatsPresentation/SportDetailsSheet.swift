import SwiftUI
import LiveStatsDomain
import DesignSystem

/// Pure snapshot UI. The parent screen owns refresh/streaming, including while this sheet is open.
public struct SportDetailsSheet: View {
    private let match: MatchState?
    private let kind: SportKind
    @Environment(\.dismiss) private var dismiss

    public init(match: MatchState?, kind: SportKind) {
        self.match = match
        self.kind = kind
    }
    public var body: some View {
        NavigationStack {
            ScrollView {
                SportDetailsPanel(match: match, kind: kind).padding(DSLayout.margin)
            }
            .background(DSColor.background)
            .navigationTitle("Match statistics")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("sports.stats.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sports.stats.sheet")
    }
}
