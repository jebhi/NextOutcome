//
//  NextOutcomeApp.swift
//  NextOutcome
//
//  Created by Sok Pich on 28/06/2026.
//

import SwiftUI
import MarketsPresentation

@main
struct NextOutcomeApp: App {
    init() {
        // Expand shared URLCache (32 MB memory / 256 MB disk) so images and cacheable
        // API payloads persist across launches instead of re-downloading over proxy.
        URLCache.shared = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024
        )
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if ProcessInfo.processInfo.arguments.contains("-quotePreviewFixture") {
                    QuotePreviewFixtureView()
                } else {
                    RootView()
                }
            }
            .modifier(WindowLanguage())
        }
    }
}

private struct WindowLanguage: ViewModifier {
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system

    func body(content: Content) -> some View {
        content.environment(\.locale, language.locale)
    }
}
