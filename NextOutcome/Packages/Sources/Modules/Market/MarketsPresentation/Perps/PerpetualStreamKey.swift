import SwiftUI
import MarketsDomain

private struct PerpetualStreamKey: EnvironmentKey {
    static let defaultValue: (any PerpetualStreaming)? = nil
}
public extension EnvironmentValues {
    var perpetualStream: (any PerpetualStreaming)? {
        get { self[PerpetualStreamKey.self] }
        set { self[PerpetualStreamKey.self] = newValue }
    }
}
