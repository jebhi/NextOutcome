import Observation
import SwiftUI
import UIKit
import XCTest
import SharedDomain
@testable import NextOutcome

@MainActor
final class LaunchOverlayRecoveryTests: XCTestCase {
    @Observable private final class Fixture {
        var readiness = LaunchReadiness()
        var phase = ScenePhase.active
    }

    private struct Screen: View {
        @Bindable var fixture: Fixture
        let onExit: () -> Void

        var body: some View {
            LaunchLoadingView(readiness: $fixture.readiness, onRetry: {}, onExit: onExit)
                .environment(\.scenePhase, fixture.phase)
        }
    }

    func testExitAfterForegroundingWhenTheRendererDropsItsCompletion() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let fixture = Fixture()
        let exited = expectation(description: "The active scene releases its launch cover")
        var backgroundExit = false
        let screen = Screen(fixture: fixture) {
            if fixture.phase == .active { exited.fulfill() } else { backgroundExit = true }
        }
        let host = UIHostingController(rootView: screen)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        host.view.layoutIfNeeded()
        let deadline = ContinuousClock.now + .seconds(3)
        while renderer(in: host.view) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let overlay = try XCTUnwrap(renderer(in: host.view))
        // Drop the real renderer's display link and callbacks while the SwiftUI
        // cover is still mounted. Only its independent recovery can finish.
        overlay.dispose()
        fixture.phase = .background
        fixture.readiness.continueBrowsing()
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertFalse(backgroundExit)
        fixture.phase = .active
        await fulfillment(of: [exited], timeout: 4)
    }

    private func renderer(in view: UIView) -> LaunchBrandOverlayView? {
        if let overlay = view as? LaunchBrandOverlayView { return overlay }
        for child in view.subviews {
            if let overlay = renderer(in: child) { return overlay }
        }
        return nil
    }
}
