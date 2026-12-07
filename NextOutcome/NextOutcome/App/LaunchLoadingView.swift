import SwiftUI
import UIKit
import DesignSystem
import SharedDomain

/// Native brand collapse plus the video's two-stage exit. Logical content/intro
/// readiness and visible exit completion are separate gates.
struct LaunchLoadingView: View {
    @Binding var readiness: LaunchReadiness
    let onRetry: () -> Void
    var backdropDark = false
    var onExit: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @State private var patience = LaunchActiveClock()
    @State private var rendererFallback = false
    @State private var startedSport = false

    private var reduced: Bool { reduceMotion || voiceOver || rendererFallback }
    var body: some View {
        ZStack {
            LaunchBrandOverlay(isActive: scenePhase == .active, reduceMotion: reduced,
                               isExiting: !readiness.isPresented, backdropDark: backdropDark,
                               onIntroCompleted: { readiness.finishBrandIntro() }, onExitCompleted: onExit)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if startedSport && !readiness.sportFinished && readiness.isPresented && !reduced {
                GeometryReader { geometry in
                    let height = min(260, geometry.size.height * 0.4, geometry.size.width * 320 / 300)
                    Group {
                        switch readiness.intro {
                        case .basketball, .helmet:
                            LaunchIntroModel(intro: readiness.intro, isActive: scenePhase == .active,
                                             onCompletion: { readiness.finishSportIntro() })
                        case .footballThrow:
                            LaunchFootballThrowView(isActive: scenePhase == .active,
                                                    onCompletion: { readiness.finishSportIntro() })
                        case .brandOnly:
                            EmptyView()
                        }
                    }
                    .frame(width: height * 300 / 320, height: height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2 - height / 2 - 12)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            if readiness.isPresented {
                VStack(spacing: 14) {
                    if readiness.phase == .slow || readiness.phase == .failed {
                        Text(LocalizedStringKey(readiness.phase == .failed ? "Couldn't load markets" : "Hmm…"))
                            .font(.title3.weight(.semibold))
                        Text(LocalizedStringKey(readiness.phase == .failed ? "Check your connection and try again." : "This is taking longer than expected."))
                            .font(.subheadline).multilineTextAlignment(.center)
                        if readiness.phase == .failed {
                            Button("Retry", action: onRetry).buttonStyle(.glassProminent).controlSize(.large)
                                .accessibilityIdentifier("launch.retry")
                        }
                        Button("Continue browsing") { readiness.continueBrowsing() }
                            .buttonStyle(.glass).controlSize(.large).accessibilityIdentifier("launch.continue")
                    }
                }
                .foregroundStyle(.white)
                .tint(.white)
                .padding(.horizontal, 24).padding(.bottom, 30)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Loading Polymarket")
        .accessibilityIdentifier("launch.loading")
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: readiness.sportFinished)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active && !reduced && !readiness.sportFinished { startedSport = true }
        }
        .onChange(of: reduced, initial: true) { _, shouldSkip in
            if shouldSkip { readiness.finishSportIntro() }
        }
        .task(id: scenePhase == .active) {
            let active = scenePhase == .active
            patience.sample(at: ProcessInfo.processInfo.systemUptime, isActive: active)
            guard active else { return }
            while !Task.isCancelled, readiness.isPresented {
                patience.sample(at: ProcessInfo.processInfo.systemUptime, isActive: true)
                if !readiness.introFinished, patience.seconds >= LaunchReadiness.introDeadline {
                    rendererFallback = true
                }
                readiness.elapsed(patience.seconds)
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
        // The visible exit normally takes 260 ms. A lost final display-link
        // callback must still release the tab bar once the scene is active.
        .task(id: scenePhase == .active && !readiness.isPresented) {
            guard scenePhase == .active, !readiness.isPresented else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard !Task.isCancelled, scenePhase == .active, !readiness.isPresented else { return }
            onExit()
        }
        .onChange(of: scenePhase) { _, phase in
            patience.sample(at: ProcessInfo.processInfo.systemUptime, isActive: phase == .active)
        }
        .onChange(of: readiness.retryCount) { _, _ in
            patience.reset(at: ProcessInfo.processInfo.systemUptime, isActive: scenePhase == .active)
        }
    }
}
