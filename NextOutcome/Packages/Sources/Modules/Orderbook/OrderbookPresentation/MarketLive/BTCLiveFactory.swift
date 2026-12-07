//
//  BTCLiveFactory.swift
//  NextOutcome
//

import SwiftUI

/// App-provided builder for a `BTCLiveViewModel`, so feature screens can open the live
/// BTC screen without importing the Data layer. `onQuickBet` forwards an amount tile's
/// (side, stake) to the host's trade-sheet / order-flow entry point.
public struct BTCLiveViewModelFactory: Sendable {
    /// The closure (supplied by `AppContainer`) that builds the view model from a context
    /// and a quick-bet callback.
    private let make: @Sendable @MainActor (BTCLiveContext, @escaping @MainActor (BTCLiveViewModel.BetSide, Int) -> Void) -> BTCLiveViewModel

    /// Wraps a builder closure.
    /// - Parameter make: Builds a `BTCLiveViewModel` from a context and quick-bet handler.
    public init(
        _ make: @escaping @Sendable @MainActor (BTCLiveContext, @escaping @MainActor (BTCLiveViewModel.BetSide, Int) -> Void) -> BTCLiveViewModel
    ) {
        self.make = make
    }

    /// Calls the factory like a function: `factory(context, onQuickBet:)`.
    /// - Parameters:
    ///   - context: The resolved event details (asset, event, window end).
    ///   - onQuickBet: Called with the selected side and stake when an amount tile is
    ///     tapped; the host opens its trade flow already holding that amount.
    /// - Returns: A ready-to-use `BTCLiveViewModel`.
    @MainActor
    public func callAsFunction(
        _ context: BTCLiveContext,
        onQuickBet: @escaping @MainActor (BTCLiveViewModel.BetSide, Int) -> Void
    ) -> BTCLiveViewModel {
        make(context, onQuickBet)
    }
}

/// Environment plumbing so the factory can be read with `@Environment(\.btcLiveFactory)`.
private struct BTCLiveFactoryKey: EnvironmentKey {
    /// No factory by default (previews/tests without a container).
    static let defaultValue: BTCLiveViewModelFactory? = nil
}

public extension EnvironmentValues {
    /// The BTC-live view-model factory injected by `AppContainer`; `nil` if not provided.
    var btcLiveFactory: BTCLiveViewModelFactory? {
        get { self[BTCLiveFactoryKey.self] }
        set { self[BTCLiveFactoryKey.self] = newValue }
    }
}
