import Foundation
import Observation
import LiveActivityDomain
import SharedDomain
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

/// Owns every market Live Activity the app has started.
///
/// The app updates activities locally while it runs; there is no push service, so the
/// stale date in each update is what tells the system a quote stopped refreshing.
/// Updates for one activity are coalesced to `ActivityFreshness.minimumUpdateInterval`,
/// except phase changes, which go out immediately.
@MainActor
@Observable
public final class MarketActivityController {
    public enum StartError: Error, Equatable {
        /// The user turned Live Activities off for the app in Settings.
        case disabled
        /// ActivityKit refused the request (for example the per-app activity limit).
        case rejected(String)
        case unsupported
    }

    /// Tracking IDs of activities that are currently running.
    public private(set) var trackedIDs: Set<String> = []

    public init() {}

    public func isTracking(_ trackingID: String) -> Bool { trackedIDs.contains(trackingID) }
    public var hasActiveActivities: Bool { !trackedIDs.isEmpty }

#if canImport(ActivityKit) && os(iOS)
    private typealias MarketActivity = Activity<MarketActivityAttributes>

    @ObservationIgnored private var activities: [String: MarketActivity] = [:]
    @ObservationIgnored private var lastSent: [String: (date: Date, phase: MarketActivityState.Phase)] = [:]
    @ObservationIgnored private var pending: [String: MarketActivityState] = [:]
    @ObservationIgnored private var flushTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var updateTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var observers: [String: Task<Void, Never>] = [:]

    public var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Re-attaches to activities that survived an app relaunch. Returns their attributes so
    /// the caller can restart the matching data feeds.
    @discardableResult
    public func restore() -> [MarketActivityAttributes] {
        var restored: [MarketActivityAttributes] = []
        for activity in MarketActivity.activities where activity.activityState == .active || activity.activityState == .stale {
            let id = activity.attributes.trackingID
            guard activities[id] == nil else { continue }
            attach(activity)
            restored.append(activity.attributes)
        }
        return restored
    }

    /// Starts tracking, or returns quietly when the same target is already tracked.
    public func start(attributes: MarketActivityAttributes, state: MarketActivityState) throws {
        guard activities[attributes.trackingID] == nil else { return }
        guard areActivitiesEnabled else { throw StartError.disabled }
        do {
            let activity = try MarketActivity.request(attributes: attributes, content: content(state, kind: attributes.kind),
                                                      pushType: nil)
            attach(activity)
            lastSent[attributes.trackingID] = (Date(), state.phase)
        } catch {
            throw StartError.rejected(String(describing: error))
        }
    }

    /// Sends new content, coalescing bursts. Unknown IDs are ignored.
    public func update(trackingID: String, state: MarketActivityState) {
        guard let activity = activities[trackingID] else { return }
        let kind = activity.attributes.kind
        let now = Date()
        if let last = lastSent[trackingID], last.phase == state.phase {
            let wait = ActivityFreshness.minimumUpdateInterval(for: kind, lowDataMode: LowDataMode.isEnabled) - now.timeIntervalSince(last.date)
            if wait > 0 {
                pending[trackingID] = state
                guard flushTasks[trackingID] == nil else { return }
                flushTasks[trackingID] = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(wait))
                    guard !Task.isCancelled else { return }
                    self?.flush(trackingID)
                }
                return
            }
        }
        send(state, to: activity)
    }

    /// Ends one activity. Resolved results stay on the Lock Screen for a while; everything
    /// else leaves immediately.
    public func end(trackingID: String, finalState: MarketActivityState? = nil) async {
        guard let activity = activities[trackingID] else { return }
        detach(trackingID)
        let finalContent = finalState.map { content($0, kind: activity.attributes.kind) }
        let policy: ActivityUIDismissalPolicy = finalState?.phase == .resolved
            ? .after(Date().addingTimeInterval(30 * 60)) : .immediate
        await activity.end(finalContent, dismissalPolicy: policy)
    }

    public func endAll() async {
        await endAll(except: nil)
    }

    /// Ends all active or stale activities except `keepingID`, including any lingering
    /// system activities not yet attached, so switching targets immediately updates the island.
    public func endAll(except keepingID: String?) async {
        for id in Array(activities.keys) where id != keepingID {
            await end(trackingID: id)
        }
        for activity in MarketActivity.activities {
            let id = activity.attributes.trackingID
            guard id != keepingID else { continue }
            guard activity.activityState == .active || activity.activityState == .stale else { continue }
            detach(id)
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Immediately flushes any pending coalesced updates (used right before backgrounding
    /// so the Lock Screen Live Activity always shows the latest quote).
    public func flushAllImmediately() {
        for id in Array(pending.keys) {
            flush(id)
        }
    }

    private func flush(_ trackingID: String) {
        flushTasks[trackingID] = nil
        guard let state = pending.removeValue(forKey: trackingID), let activity = activities[trackingID] else { return }
        send(state, to: activity)
    }

    private func send(_ state: MarketActivityState, to activity: MarketActivity) {
        let id = activity.attributes.trackingID
        lastSent[id] = (Date(), state.phase)
        pending[id] = nil
        flushTasks.removeValue(forKey: id)?.cancel()
        let content = content(state, kind: activity.attributes.kind)
        let previous = updateTasks[id]
        updateTasks[id] = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await activity.update(content)
        }
    }

    private func content(_ state: MarketActivityState, kind: MarketActivityAttributes.Kind) -> ActivityContent<MarketActivityState> {
        ActivityContent(state: state, staleDate: ActivityFreshness.staleDate(for: kind, state: state, lowDataMode: LowDataMode.isEnabled),
                        relevanceScore: Self.relevance(kind: kind, phase: state.phase))
    }

    /// Higher scores win the Dynamic Island when several activities run at once.
    private static func relevance(kind: MarketActivityAttributes.Kind, phase: MarketActivityState.Phase) -> Double {
        switch phase {
        case .live: kind == .upDown ? 90 : kind == .sports ? 80 : 50
        case .awaitingResult: 70
        case .upcoming: 30
        case .resolved, .unavailable: 10
        }
    }

    private func attach(_ activity: MarketActivity) {
        let id = activity.attributes.trackingID
        activities[id] = activity
        trackedIDs.insert(id)
        observers[id]?.cancel()
        observers[id] = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard state == .ended || state == .dismissed else { continue }
                // The user swiped it away or the system ended it (for example the 8-hour limit).
                self?.detach(id)
                return
            }
        }
    }

    private func detach(_ trackingID: String) {
        activities[trackingID] = nil
        lastSent[trackingID] = nil
        pending[trackingID] = nil
        flushTasks.removeValue(forKey: trackingID)?.cancel()
        updateTasks.removeValue(forKey: trackingID)?.cancel()
        observers.removeValue(forKey: trackingID)?.cancel()
        trackedIDs.remove(trackingID)
    }
#else
    public var areActivitiesEnabled: Bool { false }
    @discardableResult public func restore() -> [MarketActivityAttributes] { [] }
    public func start(attributes: MarketActivityAttributes, state: MarketActivityState) throws { throw StartError.unsupported }
    public func update(trackingID: String, state: MarketActivityState) {}
    public func flushAllImmediately() {}
    public func end(trackingID: String, finalState: MarketActivityState? = nil) async {}
    public func endAll() async {}
    public func endAll(except keepingID: String?) async {}
#endif
}
