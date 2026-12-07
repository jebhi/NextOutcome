import SwiftUI
import DesignSystem

struct WorldCupTabBar: View {
    @Binding var selection: WorldCupTab
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(WorldCupTab.allCases, id: \.self) { tab in
                    SubSectionPillButton(
                        tab.title,
                        isSelected: selection == tab,
                        pillID: tab
                    ) {
                        selection = tab
                    }
                }
            }
            .subSectionPillTrack(selectedID: selection)
            .padding(.horizontal, DSLayout.margin - 3.5)
            .padding(.vertical, 4)
        }
    }
}
