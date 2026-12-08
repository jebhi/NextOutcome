import SwiftUI
import DesignSystem

/// The Home feed shares the rich spot-price destination and its simulated quick bets.
private struct CryptoUpDownDestination: ViewModifier {
    let hubViewModel: CryptoHubViewModel
    @State private var tradeContext: TradeSheetContext?
    @State private var tradePresented = false
    @Environment(\.isHomeFeedActive) private var isHomeFeedActive
    @Environment(\.tradeSubmitter) private var tradeSubmitter

    func body(content: Content) -> some View {
        content
            .homeNavigationDestination(for: CryptoUpDownNavigationTarget.self) { target in
                LiveWindowDestination(target: target, hubViewModel: hubViewModel, tradeContext: $tradeContext)
                    .environment(\.isHomeFeedActive, isHomeFeedActive && tradeContext == nil && !tradePresented)
            }
            .onChange(of: tradeContext?.id) { _, id in
                if id != nil { tradePresented = true }
            }
            .tradeSheet(item: $tradeContext, onDismiss: { tradePresented = false }) { context in
                TradeSheet(viewModel: TradeSheetViewModel(market: context.market, side: context.side,
                                                          submitter: tradeSubmitter,
                                                          initialDollars: context.initialDollars))
            }
    }
}

private struct CryptoHubViewModelKey: EnvironmentKey {
    static let defaultValue: CryptoHubViewModel? = nil
}

public extension EnvironmentValues {
    var cryptoHubViewModel: CryptoHubViewModel? {
        get { self[CryptoHubViewModelKey.self] }
        set { self[CryptoHubViewModelKey.self] = newValue }
    }
}

public extension View {
    func cryptoUpDownDestination(hubViewModel: CryptoHubViewModel) -> some View {
        modifier(CryptoUpDownDestination(hubViewModel: hubViewModel))
    }
}
