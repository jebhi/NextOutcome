import SwiftUI
import DesignSystem
import SharedDomain
import TradingPresentation
import PortfolioPresentation
import MarketsPresentation

enum AppLanguage: String, CaseIterable {
    case system, english, simplifiedChinese

    nonisolated static let storageKey = "app.language"

    var locale: Locale {
        switch self {
        case .system: .autoupdatingCurrent
        case .english: Locale(identifier: "en")
        case .simplifiedChinese: Locale(identifier: "zh-Hans")
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Follow System"
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }
}

struct AppSettingsView: View {
    let leaderboardViewModel: LeaderboardViewModel
    let onOpenGlobe: () -> Void
    @Environment(ThemeManager.self) private var theme
    @Environment(\.paperAccount) private var account
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system
    @AppStorage(AppHaptics.preferenceKey) private var hapticsEnabled = true
    @AppStorage(LiveActivityCoordinator.autoTrackTradesKey) private var autoTrackLiveActivities = true
    @AppStorage(LowDataMode.preferenceKey) private var lowDataMode = false
    @State private var confirmsReset = false

    var body: some View {
        Form {
            Picker("App Language", selection: $language) {
                ForEach(AppLanguage.allCases, id: \.self) { option in
                    Text(option.title)
                        .tag(option)
                        .accessibilityIdentifier("settings.language.\(option.rawValue)")
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings.language")
            Picker("Appearance", selection: Binding(get: { theme.isDarkMode }, set: { theme.setDarkMode($0) })) {
                Text("Dark").tag(true)
                Text("Light").tag(false)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings.appearance")
            Toggle("Haptic feedback", isOn: $hapticsEnabled)
            Toggle("Auto-track trades in Dynamic Island", isOn: $autoTrackLiveActivities)
            Section {
                Toggle("Low Data Mode", isOn: $lowDataMode)
                    .accessibilityIdentifier("settings.lowDataMode")
            } footer: {
                Text("Reduces live price and probability update frequency, background refreshes, tab preloading, and image resolution to save data.")
            }
            // Moved from the former Account toolbar menu; the Portfolio header keeps only profile and settings.
            Section("Simulated account") {
                NavigationLink { LeaderboardView(viewModel: leaderboardViewModel) } label: { Label("Leaderboard", systemImage: "trophy") }
                    .accessibilityIdentifier("account.leaderboard")
                Button(action: onOpenGlobe) { Label("Globe", systemImage: "globe.americas") }
                    .accessibilityIdentifier("account.globe")
                Button(role: .destructive) { confirmsReset = true } label: { Label("Reset simulation", systemImage: "arrow.counterclockwise") }
                    .disabled(account == nil || account?.isBusy == true)
                    .accessibilityIdentifier("account.reset")
            }
        }
        .scrollContentBackground(.hidden)
        .background(DSColor.background)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Reset the simulated account?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset to $10,000", role: .destructive) { Task { await account?.reset() } }
        } message: { Text("This deletes simulated positions and trade history on this device.") }
        .environment(\.locale, language.locale)
    }
}
