import SwiftUI
import UIKit
import DesignSystem
import TradingDomain
import TradingPresentation

/// The Account tab shows the portfolio value in place of its icon, e.g. "$27".
/// The text is drawn once per whole-dollar change into a template image so the native
/// tab bar keeps its own selected, unselected and theme colors.
struct AccountTabGlyph: Equatable {
    let text: String
    let image: UIImage

    init(_ text: String) {
        self.text = text
        let label = NSAttributedString(string: text, attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        ])
        let size = label.size()
        let format = UIGraphicsImageRendererFormat.preferred()
        // Large Content Viewer enlarges tab images; draw above screen scale to stay sharp.
        format.scale = 3
        image = UIGraphicsImageRenderer(size: CGSize(width: ceil(size.width), height: ceil(size.height)), format: format)
            .image { _ in label.draw(at: .zero) }
            .withRenderingMode(.alwaysTemplate)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text }
}

/// Keeps frequent mark updates out of the tab hierarchy's observation scope, like
/// `PaperRiskObserver`. A missing value keeps the last whole-dollar text; only a cold
/// start without any value falls back to the person icon.
struct AccountTabBalanceObserver: View {
    let account: PaperAccountModel
    @Binding var glyph: AccountTabGlyph?
    @Environment(\.scenePhase) private var scenePhase

    private var text: String? { account.equityUSD.map(ShellFormat.tabBalance) }
    /// Positions need one quote round before the first value exists outside the Account page.
    private var needsFirstMarks: Bool {
        scenePhase == .active && glyph == nil && account.account?.positions.isEmpty == false
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: text, initial: true) { _, text in
                if let text, text != glyph?.text { glyph = AccountTabGlyph(text) }
            }
            .task(id: needsFirstMarks) {
                guard needsFirstMarks else { return }
                await account.refreshMarks()
            }
    }
}
