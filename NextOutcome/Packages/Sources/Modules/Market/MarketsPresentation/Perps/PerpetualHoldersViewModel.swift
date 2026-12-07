import Foundation
import SwiftUI
import MarketsDomain
import SharedDomain

@MainActor @Observable
public final class PerpetualHoldersViewModel {
    public private(set) var state: LoadState<PerpetualHolderSnapshot> = .idle
    private let instrumentID: Int
    private let fetch: @Sendable (Int) async throws -> PerpetualHolderSnapshot
    private var isLoading = false
    public init(instrumentID: Int, fetch: @escaping @Sendable (Int) async throws -> PerpetualHolderSnapshot) {
        self.instrumentID = instrumentID; self.fetch = fetch
    }
    public func load() async {
        guard !isLoading else { return }
        isLoading = true; defer { isLoading = false }
        if case .loaded = state {} else { state = .loading }
        do {
            let snapshot = try await fetch(instrumentID)
            guard !Task.isCancelled else { return }
            if snapshot.holders.isEmpty {
                state = snapshot.total == 0 ? .empty : .failed(message: "Public holder data is unavailable.")
            } else { state = .loaded(snapshot) }
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(message: "Couldn't load public perpetual positions.")
        }
    }
}
public struct PerpetualHoldersViewModelFactory: Sendable {
    private let make: @Sendable @MainActor (Int) -> PerpetualHoldersViewModel
    public init(_ make: @escaping @Sendable @MainActor (Int) -> PerpetualHoldersViewModel) { self.make = make }
    @MainActor public func callAsFunction(_ instrumentID: Int) -> PerpetualHoldersViewModel { make(instrumentID) }
}
private struct PerpetualHoldersFactoryKey: EnvironmentKey { static let defaultValue: PerpetualHoldersViewModelFactory? = nil }
public extension EnvironmentValues {
    var perpetualHoldersFactory: PerpetualHoldersViewModelFactory? {
        get { self[PerpetualHoldersFactoryKey.self] }
        set { self[PerpetualHoldersFactoryKey.self] = newValue }
    }
}
