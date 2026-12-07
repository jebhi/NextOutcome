import SwiftUI
import DesignSystem

/// Keeps event titles in one line and animates only when the title exceeds its viewport.
struct EventNameMarquee: View {
    let title: String
    let font: Font
    var color: Color = DSColor.textPrimary
    var alignment: Alignment = .leading
    var textAlignment: TextAlignment = .leading

    var body: some View {
        MarqueeText(title, font: font, color: color, alignment: alignment, textAlignment: textAlignment)
    }
}
