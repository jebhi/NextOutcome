import SwiftUI
import MarketsDomain
import DesignSystem

/// Keeps Home routes attached to the stable stack root while category pages are cached.
private struct HomeNavigationRoot: ViewModifier {
    let cryptoHub: CryptoHubViewModel
    let politicsHub: PoliticsHubViewModel
    let esportsHub: EsportsHubViewModel
    @Binding var path: NavigationPath
    let isTabActive: Bool
    @Environment(\.esportsMatchDetailFactory) private var esportsMatchDetailFactory
    @Environment(\.tradeSubmitter) private var tradeSubmitter
    @Environment(\.teamProfileFactory) private var teamProfileFactory
    @State private var tradeContext: TradeSheetContext?
    @State private var tradePresented = false

    func body(content: Content) -> some View {
        content
            .environment(\.hostedNavigation, HostedNavigationAction { value in
                switch value.base {
                case let event as Event: path.append(event)
                case let target as MarketNavigationTarget: path.append(target)
                case let target as CryptoUpDownNavigationTarget: path.append(target)
                case let target as MidtermsHubDestination: path.append(target)
                case let target as TeamProfileTarget: path.append(target)
                case let mover as Mover: path.append(mover)
                default: assertionFailure("Unregistered hosted Home route")
                }
            })
            .navigationDestination(for: Event.self) { event in
                eventDestination(event)
                    .environment(\.hostedNavigation, nil)
                    .environment(\.registersHomeNavigation, true)
                    .environment(\.isHomeFeedActive, isTabActive)
            }
            .navigationDestination(for: MarketNavigationTarget.self) { target in
                MarketDetailView(target: target)
                    .environment(\.hostedNavigation, nil)
                    .environment(\.registersHomeNavigation, true)
                    .environment(\.isHomeFeedActive, isTabActive)
            }
            .navigationDestination(for: MidtermsHubDestination.self) { _ in
                PoliticsHubView(viewModel: politicsHub)
                    .environment(\.hostedNavigation, nil)
                    .environment(\.registersHomeNavigation, true)
                    .environment(\.isHomeFeedActive, isTabActive)
            }
            .navigationDestination(for: CryptoUpDownNavigationTarget.self) { target in
                LiveWindowDestination(target: target, hubViewModel: cryptoHub,
                                      tradeContext: $tradeContext)
                    .environment(\.hostedNavigation, nil)
                    .environment(\.registersHomeNavigation, true)
                    .environment(\.isHomeFeedActive, isTabActive && tradeContext == nil && !tradePresented)
            }
            .navigationDestination(for: TeamProfileTarget.self) { target in
                if let teamProfileFactory {
                    TeamProfileView(viewModel: teamProfileFactory(target))
                        .environment(\.hostedNavigation, nil)
                        .environment(\.registersHomeNavigation, true)
                        .environment(\.isHomeFeedActive, isTabActive)
                }
            }
            .navigationDestination(for: Mover.self) { mover in
                BreakingEventDestination(mover: mover)
                    .environment(\.hostedNavigation, nil)
                    .environment(\.registersHomeNavigation, true)
                    .environment(\.isHomeFeedActive, isTabActive)
            }
            .onChange(of: tradeContext?.id) { _, id in
                if id != nil { tradePresented = true }
            }
            .tradeSheet(item: $tradeContext, onDismiss: { tradePresented = false }) { context in
                TradeSheet(viewModel: TradeSheetViewModel(
                    market: context.market, side: context.side, submitter: tradeSubmitter,
                    initialDollars: context.initialDollars
                ))
                .environment(\.registersHomeNavigation, true)
                .environment(\.isHomeFeedActive, true)
            }
    }

    @ViewBuilder
    private func eventDestination(_ event: Event) -> some View {
        if EsportsCatalog.isEsportsMatch(event), let esportsMatchDetailFactory {
            EsportsMatchDetailView(viewModel: esportsMatchDetailFactory(event, esportsHub.league(for: event)))
        } else {
            EventDetailView(event: event)
        }
    }
}

public extension View {
    /// Apply once inside Home's NavigationStack, outside its changing category pages.
    /// The pages disable their local routes with `registersHomeNavigation = false`;
    /// pushed details receive `true` so their own nested navigation still works.
    func homeNavigationRoot(
        cryptoHub: CryptoHubViewModel,
        politicsHub: PoliticsHubViewModel,
        esportsHub: EsportsHubViewModel,
        path: Binding<NavigationPath>,
        isTabActive: Bool = true
    ) -> some View {
        modifier(HomeNavigationRoot(cryptoHub: cryptoHub, politicsHub: politicsHub,
                                    esportsHub: esportsHub, path: path, isTabActive: isTabActive))
    }
}
