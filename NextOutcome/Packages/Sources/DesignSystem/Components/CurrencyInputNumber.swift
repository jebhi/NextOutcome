import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Keypad input preserves its canonical buffer and existing amount motion profile.
public struct CurrencyInputNumber: View {
    private let input: String
    private let prefix: String
    private let maxDecimals: Int
    private let pointSize: CGFloat
    private let weight: Font.Weight
    private let color: Color?
    private let isActive: Bool
    private let showsCursor: Bool
    private let maximumWidth: CGFloat?
    private let expands: Bool
    private let role: GlyphNumberRole
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var feedActive
    @State private var isVisible = true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.glyphNumberReduceMotionOverride) private var motionOverride

    public init(input: String, prefix: String = "$", maxDecimals: Int = 2,
                pointSize: CGFloat, weight: Font.Weight = .bold, color: Color? = nil, isActive: Bool = true,
                showsCursor: Bool = true, maximumWidth: CGFloat? = nil, expands: Bool = false,
                role: GlyphNumberRole = .amount) {
        self.input = input; self.prefix = prefix; self.maxDecimals = maxDecimals
        self.pointSize = pointSize; self.weight = weight; self.color = color; self.isActive = isActive
        self.showsCursor = showsCursor; self.maximumWidth = maximumWidth; self.expands = expands
        self.role = role
    }

    public var body: some View {
        let formatting = CurrencyInputFormatting(locale: locale)
        let presentation = formatting.presentation(input: input, prefix: prefix, maxDecimals: maxDecimals, isActive: isActive)
        renderedInput(presentation: presentation, formatting: formatting)
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onScrollVisibilityChange(threshold: 0.01) { isVisible = $0 }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: presentation.text))
            .accessibilityValue(Text(verbatim: presentation.text))
    }

    @ViewBuilder
    private func renderedInput(presentation: CurrencyInputPresentation, formatting: CurrencyInputFormatting) -> some View {
        #if canImport(UIKit)
        UIKitGlyphNumberRenderer(configuration: configuration(presentation: presentation, formatting: formatting))
            .frame(maxWidth: expands ? .infinity : nil)
        #else
        let prefixes = Set(presentation.characters.filter { $0.kind == .prefix }.map(\.glyph))
        SwiftUIGlyphNumberRenderer(input: .text(presentation.text), role: role, format: .currency,
            metrics: GlyphMotionNumber.metrics(pointSize: pointSize, weight: weight, role: role,
                extraGlyphs: prefix + formatting.decimalSeparator + formatting.groupingSeparator),
            font: .system(size: pointSize, weight: weight, design: role == .amount ? .rounded : .default),
            pointSize: pointSize, layout: .currency(maximumWidth: maximumWidth, expands: expands, showsCursor: showsCursor && isActive),
            decimalSeparator: formatting.decimalSeparator, groupingSeparator: formatting.groupingSeparator,
            reduceMotion: systemReduceMotion || motionOverride == true,
            active: scenePhase == .active && feedActive && isVisible,
            glyphColor: { glyph in
                let inactive = !isActive || (presentation.isPlaceholder && !prefixes.contains(glyph.glyph))
                return color ?? (inactive ? DSColor.textSecondary : DSColor.textPrimary)
            }, cursorColor: DSColor.textPrimary)
        #endif
    }

    #if canImport(UIKit)
    private func configuration(presentation: CurrencyInputPresentation, formatting: CurrencyInputFormatting) -> GlyphNumberViewConfiguration {
        var result = GlyphNumberViewConfiguration(input: .text(presentation.text), role: role, format: .currency,
            metrics: GlyphMotionNumber.metrics(pointSize: pointSize, weight: weight, role: role,
                extraGlyphs: prefix + formatting.decimalSeparator + formatting.groupingSeparator),
            font: GlyphMotionNumber.platformFont(pointSize: pointSize, weight: weight, role: role),
            layout: .currency(maximumWidth: maximumWidth, expands: expands, showsCursor: showsCursor && isActive))
        result.decimalSeparator = formatting.decimalSeparator
        result.groupingSeparator = formatting.groupingSeparator
        result.reduceMotion = systemReduceMotion || motionOverride == true
        result.active = scenePhase == .active && feedActive && isVisible
        let primary = UIColor(color ?? DSColor.textPrimary)
        let secondary = UIColor(color ?? DSColor.textSecondary)
        let prefixes = Set(presentation.characters.filter { $0.kind == .prefix }.map(\.glyph))
        result.glyphColor = { glyph in
            let inactive = !isActive || (presentation.isPlaceholder && !prefixes.contains(glyph.glyph))
            return inactive ? secondary : primary
        }
        result.cursorColor = UIColor(DSColor.textPrimary)
        return result
    }
    #endif
}
