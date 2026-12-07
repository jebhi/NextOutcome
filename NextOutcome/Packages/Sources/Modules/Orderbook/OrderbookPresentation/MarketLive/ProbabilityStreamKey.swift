import SwiftUI
import OrderbookDomain

private struct ProbabilityStreamKey: EnvironmentKey {
    static let defaultValue: (any ProbabilityStreaming)? = nil
}
public extension EnvironmentValues {
    var probabilityStream: (any ProbabilityStreaming)? {
        get { self[ProbabilityStreamKey.self] }
        set { self[ProbabilityStreamKey.self] = newValue }
    }
}
