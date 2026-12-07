#if canImport(UIKit) && canImport(SwiftUI)
import XCTest
import SwiftUI
import UIKit
@testable import DesignSystem

@MainActor
final class RootRefreshLifecycleHostTests: XCTestCase {
    func testBackgroundRestoreKeepsTheGatedRefreshAndHeaderLock() async throws {
        let harness = RefreshHostHarness()
        let decoration = RootRefreshDecoration()
        let host = UIHostingController(rootView: RefreshTestHost(harness: harness, decoration: decoration))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        defer {
            harness.openActionGate()
            window.isHidden = true
            window.rootViewController = nil
        }
        await waitForEnvironment(harness) { harness.refresh != nil && harness.observedPhase == .active }
        await drainMainQueue()
        let refresh = try XCTUnwrap(harness.refresh)
        let started = expectation(description: "The refresh action reaches its gate")
        harness.onActionStarted = { started.fulfill() }
        let request = Task { await refresh() }
        await fulfillment(of: [started], timeout: 1)
        await waitForEnvironment(harness) { harness.locksHeader }
        let session = try XCTUnwrap(decoration.session)

        harness.phase = .inactive
        await waitForEnvironment(harness) { harness.observedPhase == .inactive }
        await drainMainQueue()
        XCTAssertFalse(decoration.isEnabled)
        XCTAssertEqual(decoration.session, session)
        XCTAssertTrue(harness.locksHeader, "Hiding the viewport must not complete a suspended action")
        XCTAssertEqual(harness.actionCount, 1)

        harness.phase = .active
        await waitForEnvironment(harness) { harness.observedPhase == .active }
        host.view.layoutIfNeeded()
        await drainMainQueue()
        decoration.renderFrame()
        XCTAssertTrue(decoration.isEnabled)
        XCTAssertEqual(decoration.session, session)
        XCTAssertTrue(harness.locksHeader)
        let glyph = try XCTUnwrap(findIndicator(in: host.view))
        XCTAssertFalse(glyph.isHidden)
        XCTAssertEqual(glyph.accessibilityLabel, "Refreshing")

        let duplicateReturned = expectation(description: "A duplicate refresh returns without entering the gate")
        let duplicate = Task {
            await harness.refresh?()
            duplicateReturned.fulfill()
        }
        await fulfillment(of: [duplicateReturned], timeout: 1)
        XCTAssertEqual(harness.actionCount, 1, "Foreground restoration must not admit another action")
        harness.openActionGate()
        await request.value
        await duplicate.value
        // A queued finish for the restored session must not restart its exit.
        await decoration.finish(session: session)
        decoration.renderFrame()
        decoration.renderFrame()
        await drainMainQueue()
        await waitForEnvironment(harness) { !harness.locksHeader }
        XCTAssertNil(decoration.session)
        XCTAssertEqual(harness.actionCount, 1)
        XCTAssertEqual(harness.lockTransitions, [false, true, false])
        await decoration.finish(session: session)
        await drainMainQueue()
        XCTAssertEqual(harness.lockTransitions, [false, true, false])
    }

    func testSuspendedCompletionAndCancellationSettleOnceAndIgnoreTheirQueuedFinish() async throws {
        for cancelsRequest in [false, true] {
            let harness = RefreshHostHarness()
            let decoration = RootRefreshDecoration()
            decoration.isEnabled = true
            var settledCount = 0
            decoration.onSettled = { settledCount += 1 }
            let session = try XCTUnwrap(decoration.begin(reduceMotion: true))
            let started = expectation(description: "The action reaches its gate")
            harness.onActionStarted = { started.fulfill() }
            let request = Task {
                await harness.runAction()
                await decoration.finish(session: session)
            }
            await fulfillment(of: [started], timeout: 1)
            decoration.suspend()
            if cancelsRequest { request.cancel() }
            XCTAssertEqual(decoration.session, session)
            XCTAssertEqual(settledCount, 0)
            harness.openActionGate()
            await request.value
            await drainMainQueue()
            XCTAssertNil(decoration.session)
            XCTAssertEqual(settledCount, 1)
            XCTAssertEqual(harness.actionCount, 1)

            decoration.isEnabled = true
            decoration.onSettled = { settledCount += 1 }
            let nextSession = try XCTUnwrap(decoration.begin(reduceMotion: true))
            await decoration.finish(session: session)
            XCTAssertEqual(decoration.session, nextSession)
            XCTAssertEqual(settledCount, 1)
            await decoration.finish(session: nextSession)
            await decoration.finish(session: nextSession)
            await drainMainQueue()
            XCTAssertEqual(settledCount, 2)
        }
    }

    private func waitForEnvironment(_ harness: RefreshHostHarness, condition: @escaping () -> Bool) async {
        guard !condition() else { return }
        let update = expectation(description: "The hosted refresh environment updates")
        harness.onEnvironmentChanged = {
            guard condition() else { return }
            harness.onEnvironmentChanged = nil
            update.fulfill()
        }
        await fulfillment(of: [update], timeout: 1)
        harness.onEnvironmentChanged = nil
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func findIndicator(in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == "root.refreshIndicator" { return view }
        return view.subviews.lazy.compactMap { findIndicator(in: $0) }.first
    }
}

@MainActor
private final class RefreshHostHarness: ObservableObject {
    @Published var phase: ScenePhase = .active
    var refresh: RefreshAction?
    var observedPhase: ScenePhase?
    var locksHeader = false
    var lockTransitions: [Bool] = []
    var actionCount = 0
    var onActionStarted: (() -> Void)?
    var onEnvironmentChanged: (() -> Void)?
    private var actionGates: [CheckedContinuation<Void, Never>] = []

    func runAction() async {
        actionCount += 1
        await withCheckedContinuation { continuation in
            actionGates.append(continuation)
            onActionStarted?()
        }
    }

    func openActionGate() {
        let continuations = actionGates
        actionGates.removeAll()
        continuations.forEach { $0.resume() }
    }

    func record(refresh: RefreshAction?, phase: ScenePhase, locksHeader: Bool) {
        self.refresh = refresh
        observedPhase = phase
        self.locksHeader = locksHeader
        if lockTransitions.last != locksHeader { lockTransitions.append(locksHeader) }
        onEnvironmentChanged?()
    }
}

@MainActor
private struct RefreshTestHost: View {
    @ObservedObject var harness: RefreshHostHarness
    let decoration: RootRefreshDecoration

    var body: some View {
        ScrollView {
            RefreshEnvironmentProbe(harness: harness).frame(height: 1)
            Color.clear.frame(height: 1_200)
        }
        .modifier(RootRefreshable(action: { await harness.runAction() }, decoration: decoration))
        .environment(\.scenePhase, harness.phase)
        .environment(\.accessibilityReduceMotion, true)
    }
}

@MainActor
private struct RefreshEnvironmentProbe: UIViewRepresentable {
    let harness: RefreshHostHarness
    @Environment(\.refresh) private var refresh
    @Environment(\.scenePhase) private var phase
    @Environment(\.rootRefreshLocksHeader) private var locksHeader

    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {
        harness.record(refresh: refresh, phase: phase, locksHeader: locksHeader)
    }
}
#endif
