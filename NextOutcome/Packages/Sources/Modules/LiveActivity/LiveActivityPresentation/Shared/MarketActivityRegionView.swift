import SwiftUI
import LiveActivityDomain

/// The places ActivityKit renders one activity.
public enum ActivityRegion: Sendable {
    case lockScreen
    case compactLeading
    case compactTrailing
    case minimal
    /// Expanded island, beside the camera: small header text only.
    case expandedLeading
    case expandedTrailing
    /// Expanded island, under the camera between the side regions.
    case expandedCenter
    /// Expanded island, full width below: the main row, a divider and the status row.
    case expandedBottom
}

/// Everything a region needs, decoupled from `ActivityViewContext` so views can be
/// previewed and rendered by the app as well as by the extension.
public struct ActivityRenderContext {
    public let attributes: MarketActivityAttributes
    public let state: MarketActivityState
    /// `context.isStale`: the stale date passed without a newer update.
    public let isStale: Bool

    public init(attributes: MarketActivityAttributes, state: MarketActivityState, isStale: Bool) {
        self.attributes = attributes
        self.state = state
        self.isStale = isStale
    }

    public var language: ActivityLanguage { attributes.language }
}

/// Routes a region to the view of the activity's market kind.
public struct MarketActivityRegionView: View {
    private let region: ActivityRegion
    private let context: ActivityRenderContext

    public init(_ region: ActivityRegion, context: ActivityRenderContext) {
        self.region = region
        self.context = context
    }

    public var body: some View {
        regionContent
            .modifier(ExpandedIslandSafePadding(region: region))
    }

    @ViewBuilder
    private var regionContent: some View {
        switch context.attributes.kind {
        case .sports: SportsActivityView(region: region, context: context)
        case .upDown: UpDownActivityView(region: region, context: context)
        case .event: EventActivityView(region: region, context: context)
        }
    }

    /// Tint of the island's keyline (the thin outline in some system contexts).
    public static func keylineTint(for context: ActivityRenderContext) -> Color {
        switch context.attributes.kind {
        case .sports: SportsActivityView.keylineTint(for: context)
        case .upDown: UpDownActivityView.keylineTint(for: context)
        case .event: EventActivityView.keylineTint(for: context)
        }
    }
}

/// Insets expanded Dynamic Island regions clear of the pill's rounded corner mask
/// (top-left, top-right, and bottom corners).
private struct ExpandedIslandSafePadding: ViewModifier {
    let region: ActivityRegion

    func body(content: Content) -> some View {
        switch region {
        case .compactLeading:
            content
                .padding(.leading, 1)
                .padding(.trailing, 3)
        case .compactTrailing:
            content
                .padding(.leading, 4)
                .padding(.trailing, 1)
        case .expandedLeading:
            content
                .padding(.leading, 12)
                .padding(.top, 6)
        case .expandedTrailing:
            content
                .padding(.trailing, 12)
                .padding(.top, 6)
        case .expandedBottom:
            content
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
        case .lockScreen, .minimal, .expandedCenter:
            content
        }
    }
}
