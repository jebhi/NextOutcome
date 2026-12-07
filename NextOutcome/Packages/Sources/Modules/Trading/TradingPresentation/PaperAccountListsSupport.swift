import Foundation
import SwiftUI
import DesignSystem

struct PaperAccountListStrings {
    let locale: Locale
    private let bundle: Bundle

    init(_ locale: Locale) {
        self.locale = locale
        let main = Bundle.main
        let language = Bundle.preferredLocalizations(from: main.localizations, forPreferences: [locale.identifier]).first
        bundle = language.flatMap { main.url(forResource: $0, withExtension: "lproj") }
            .flatMap(Bundle.init(url:)) ?? main
    }

    subscript(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: "AccountLists")
    }

    func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: self[key], locale: locale, arguments: arguments)
    }

    func message(_ message: String) -> String {
        let listMessage = bundle.localizedString(forKey: message, value: "", table: "AccountLists")
        if !listMessage.isEmpty { return listMessage }
        return bundle.localizedString(forKey: message, value: message, table: nil)
    }

    func money(_ value: Decimal, signed: Bool = false) -> String {
        let style = Decimal.FormatStyle.Currency(code: "USD", locale: locale)
        return signed ? value.formatted(style.sign(strategy: .always(showZero: false))) : value.formatted(style)
    }

    func quantity(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(0...6)).locale(locale))
    }
}

public enum PaperAccountListStatus: Equatable {
    case none, loading, empty, error(String), retained(String), retainedEmpty(String)

    init(loading: Bool, error: String?, hasRows: Bool) {
        if loading { self = .loading }
        else if let error, !error.isEmpty { self = .error(error) }
        else { self = hasRows ? .none : .empty }
    }

    @MainActor init(model: PaperAccountModel?, hasRows: Bool) {
        let error = model?.accountLoadMessage
        self.init(loading: model?.isLoadingAccount == true || (model?.account == nil && error == nil),
                  error: error, hasRows: hasRows)
    }
}

struct PaperAccountListLine: View {
    @Environment(\.displayScale) private var scale

    var body: some View {
        Rectangle().fill(DSColor.separator).frame(height: 1 / max(1, scale))
            .accessibilityHidden(true)
    }
}

struct PaperAccountListArtwork: View {
    let size: CGFloat
    let symbol: String
    var tint = DSColor.textSecondary
    var url: URL? = nil

    var body: some View {
        Group {
            CachedRemoteImage(url: url, maxPointSize: size) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private var fallback: some View {
        ZStack {
            DSColor.surfaceElevated
            Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(tint)
        }
    }
}

struct PaperAccountListSkeleton: View {
    let inset: CGFloat
    let iconSize: CGFloat
    let rowHeight: CGFloat
    var gap: CGFloat = 12
    var showsTrailing = true

    var body: some View {
        HStack(spacing: gap) {
            RoundedRectangle(cornerRadius: 8).frame(width: iconSize, height: iconSize)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().frame(maxWidth: 144).frame(height: 12)
                Capsule().frame(maxWidth: 96).frame(height: 9)
            }
            Spacer(minLength: 0)
            if showsTrailing {
                VStack(alignment: .trailing, spacing: 6) {
                    Capsule().frame(width: 52, height: 12)
                    Capsule().frame(width: 34, height: 9)
                }
            }
        }
        .foregroundStyle(DSColor.skeleton)
        .padding(.horizontal, inset)
        .frame(height: rowHeight)
        .accessibilityHidden(true)
    }
}

struct PaperAccountListMessage: View {
    let text: String
    var color = DSColor.textSecondary
    var top: CGFloat = 24
    var bottom: CGFloat = 24

    var body: some View {
        Text(verbatim: text)
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, top)
            .padding(.bottom, bottom)
    }
}
