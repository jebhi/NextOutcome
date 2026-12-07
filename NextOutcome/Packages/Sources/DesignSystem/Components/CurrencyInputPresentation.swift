import Foundation

public enum CurrencyInputCharacterKind: String, Sendable, Equatable {
    case digit, decimalSeparator, groupingSeparator, prefix, placeholder
}
public struct CurrencyInputCharacter: Sendable, Equatable {
    public let glyph: String
    public let kind: CurrencyInputCharacterKind
}

/// Locale metadata is measured once by the renderer, not reconstructed every frame.
/// The editing buffer remains ASCII/canonical; localization is presentation only.
public struct CurrencyInputFormatting: Sendable, Equatable {
    public let decimalSeparator: String
    public let groupingSeparator: String
    public let groupingSize: Int
    public let secondaryGroupingSize: Int
    public init(locale: Locale = Locale(identifier: "en_US_POSIX")) {
        let formatter = NumberFormatter()
        formatter.locale = locale; formatter.numberStyle = .decimal
        decimalSeparator = formatter.decimalSeparator ?? "."
        groupingSeparator = formatter.groupingSeparator ?? ","
        groupingSize = max(1, formatter.groupingSize)
        secondaryGroupingSize = formatter.secondaryGroupingSize > 0 ? formatter.secondaryGroupingSize : groupingSize
    }
    private func grouped(_ digits: String) -> String {
        guard digits.count > groupingSize else { return digits }
        var remaining = digits, groups: [String] = [], size = groupingSize
        while remaining.count > size {
            groups.insert(String(remaining.suffix(size)), at: 0)
            remaining.removeLast(size); size = secondaryGroupingSize
        }
        groups.insert(remaining, at: 0)
        return groups.joined(separator: groupingSeparator)
    }
    public func presentation(input: String, prefix: String = "", maxDecimals: Int = 2,
                             isActive: Bool = true) -> CurrencyInputPresentation {
        let placeholder = input.isEmpty
        let parts = input.split(separator: ".", omittingEmptySubsequences: false)
        let integer = parts.first.map(String.init).flatMap { $0.isEmpty ? nil : $0 } ?? "0"
        let grouped = grouped(integer)
        var characters = prefix.map { CurrencyInputCharacter(glyph: String($0), kind: .prefix) }
        characters += grouped.map { glyph in
            .init(glyph: String(glyph), kind: placeholder ? .placeholder : glyph.isNumber ? .digit : .groupingSeparator)
        }
        if parts.count > 1 && maxDecimals > 0 {
            characters += decimalSeparator.map { .init(glyph: String($0), kind: .decimalSeparator) }
            characters += parts[1].prefix(max(0, maxDecimals)).map { .init(glyph: String($0), kind: .digit) }
        }
        return .init(characters: characters, isPlaceholder: placeholder, isActive: isActive)
    }
}

/// CUICurrencyInput semantics, distinct from CUIAnimatedLabel's payout wheel.
/// No synthesized second decimal or inferred cash value: "15.", "15.5" and
/// "15.50" are different editing states even when the ledger amounts coincide.
public struct CurrencyInputPresentation: Sendable, Equatable {
    public let characters: [CurrencyInputCharacter]
    public let isPlaceholder: Bool
    public let isActive: Bool
    public var text: String { characters.map(\.glyph).joined() }
}

/// Container fitting includes prefix, separators, transition bounds AND cursor.
/// This is display scaling only; it never changes the canonical buffer/ledger precision.
public struct CurrencyInputLayout: Sendable, Equatable {
    public let scale: Double
    public let width: Double
    public let cursorX: Double
    public static func resolve(textWidth: Double, availableWidth: Double, showsCursor: Bool,
                               cursorWidth: Double = 2, cursorSpacing: Double = 3) -> Self {
        let text = max(0, textWidth)
        let cursor = showsCursor ? max(0, cursorWidth) + max(0, cursorSpacing) : 0
        let measured = text + cursor
        let available = availableWidth.isFinite ? max(0, availableWidth) : measured
        let scale = measured > 0 ? min(1, available / measured) : 1
        return .init(scale: scale, width: measured * scale,
                     cursorX: (text + (showsCursor ? cursorSpacing + cursorWidth / 2 : 0)) * scale)
    }
}
