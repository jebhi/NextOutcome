import SwiftUI

private struct PaperAccountKey: EnvironmentKey {
    static let defaultValue: PaperAccountModel? = nil
}
public extension EnvironmentValues {
    var paperAccount: PaperAccountModel? {
        get { self[PaperAccountKey.self] }
        set { self[PaperAccountKey.self] = newValue }
    }
}
