import Foundation
import SwiftUI
import WidgetKit
import ActivityKit
import LiveActivityDomain
import LiveActivityPresentation

@main
struct NextOutcomeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        MarketLiveActivityWidget()
    }
}

/// One configuration serves all market kinds; `MarketActivityRegionView` picks the layout.
struct MarketLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MarketActivityAttributes.self) { context in
            MarketActivityRegionView(.lockScreen, context: Self.render(context))
                .activityBackgroundTint(ActivityPalette.background)
                .activitySystemActionForegroundColor(ActivityPalette.textPrimary)
                .widgetURL(ActivityLink.url(for: context.attributes, state: context.state))
        } dynamicIsland: { context in
            let render = Self.render(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    MarketActivityRegionView(.expandedLeading, context: render)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    MarketActivityRegionView(.expandedTrailing, context: render)
                }
                DynamicIslandExpandedRegion(.center) {
                    MarketActivityRegionView(.expandedCenter, context: render)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    MarketActivityRegionView(.expandedBottom, context: render)
                }
            } compactLeading: {
                MarketActivityRegionView(.compactLeading, context: render)
            } compactTrailing: {
                MarketActivityRegionView(.compactTrailing, context: render)
            } minimal: {
                MarketActivityRegionView(.minimal, context: render)
            }
            .widgetURL(ActivityLink.url(for: context.attributes, state: context.state))
            .keylineTint(MarketActivityRegionView.keylineTint(for: render))
        }
    }

    private static func render(_ context: ActivityViewContext<MarketActivityAttributes>) -> ActivityRenderContext {
        ActivityRenderContext(attributes: context.attributes, state: context.state, isStale: context.isStale)
    }
}
