import SwiftUI

/// System segmented picker shared by tabs with a small number of options.
public struct SegmentToggle: View {
    /// Describes a single segment's label and whether it should show a "live" dot.
    public struct Segment {
        /// The text shown for this segment.
        public let title: String
        /// Whether to show a small red dot before the title, typically to
        /// indicate this segment shows live/real-time data.
        public let showsLiveDot: Bool

        /// Creates a segment description.
        /// - Parameters:
        ///   - title: The label to display.
        ///   - showsLiveDot: Whether to show the live indicator dot. Defaults to `false`.
        public init(title: String, showsLiveDot: Bool = false) {
            self.title = title
            self.showsLiveDot = showsLiveDot
        }
    }

    /// The segments to display, in order.
    private let segments: [Segment]
    /// The index into `segments` of the currently selected one.
    @Binding private var selection: Int

    /// Creates a segmented toggle.
    /// - Parameters:
    ///   - segments: The segments to display.
    ///   - selection: A binding to the selected segment's index.
    public init(segments: [Segment], selection: Binding<Int>) {
        self.segments = segments
        self._selection = selection
    }

    public var body: some View {
        #if canImport(UIKit)
        CapsuleSegmentControl(items: segments.map {
            .init(String(localized: String.LocalizationValue($0.title)), showsLiveDot: $0.showsLiveDot)
        }, selection: $selection)
        #else
        Picker("View", selection: $selection) {
            ForEach(segments.indices, id: \.self) { index in
                let segment = segments[index]
                if segment.showsLiveDot {
                    Label(LocalizedStringKey(segment.title), systemImage: "dot.radiowaves.left.and.right")
                        .tag(index)
                } else {
                    Text(LocalizedStringKey(segment.title)).tag(index)
                }
            }
        }
        .pickerStyle(.segmented)
        #endif
    }
}
