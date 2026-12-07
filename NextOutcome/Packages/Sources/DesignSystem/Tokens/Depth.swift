import SwiftUI

/// Retained geometry tokens for existing call sites; controls now use system glass.
public enum DSDepth {
    public static let small: CGFloat = 3
    public static let medium: CGFloat = 4
    public static let large: CGFloat = 6
}

public extension View {
    /// Applies the system glass material to a colored control surface.
    /// Legacy lip/depth arguments remain source-compatible without drawing a 3D lip.
    @ViewBuilder
    func dsRaised<Face: ShapeStyle, Lip: ShapeStyle>(
        face: Face,
        lip: Lip,
        cornerRadius: CGFloat = DSLayout.chipRadius,
        depth: CGFloat = DSDepth.medium,
        isPressed: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if let color = face as? Color {
            self.glassEffect(.regular.tint(color).interactive(), in: shape)
        } else {
            self.glassEffect(.regular.interactive(), in: shape)
        }
    }
}

/// Native Liquid Glass button style shared by the number pad and compact actions.
public struct DSRaisedButtonStyle: PrimitiveButtonStyle {
    private let tint: Color?
    private let cornerRadius: CGFloat

    public init<Face: ShapeStyle, Lip: ShapeStyle>(
        face: Face,
        lip: Lip,
        cornerRadius: CGFloat = DSLayout.chipRadius,
        depth: CGFloat = DSDepth.medium
    ) {
        self.tint = face as? Color
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        GlassButtonStyle().makeBody(configuration: configuration)
            .buttonBorderShape(.roundedRectangle(radius: cornerRadius))
            .tint(tint)
    }
}

/// Legacy color helpers retained for call sites that supply control tints.
public enum DSLip {
    /// The lip under an accent-blue face.
    public static let accent = DSColor.accent2.dsDarkened(0.30)
    /// The lip under a positive/green face.
    public static let positive = DSColor.positive2.dsDarkened(0.30)
    /// The lip under a negative/red face.
    public static let negative = DSColor.negative2.dsDarkened(0.30)
    /// The lip under a neutral elevated-surface face (keypad keys, quick-add chips).
    public static let surface = DSColor.surfaceElevated.dsDarkened(0.22)
    /// The lip under a translucent tint face (an unselected Yes/No pill).
    /// - Parameter tint: The tint painted on the face.
    /// - Returns: The matching lip fill.
    public static func tint(_ tint: Color) -> Color { tint.dsDarkened(0.35) }
}

extension Color {
    /// Returns this colour composited over black at `amount` strength — i.e. the same
    /// hue with the light taken out, which is what a shadowed side wall looks like.
    /// - Parameter amount: How far to darken, 0 (unchanged) to 1 (black).
    func dsDarkened(_ amount: Double) -> Color {
        dsBlended(with: .black, amount: amount)
    }

    /// Blends this colour towards `other` by `amount`, resolving both against the
    /// active appearance so dynamic tokens keep their light/dark behaviour.
    /// - Parameters:
    ///   - other: The colour to blend towards.
    ///   - amount: How far to blend, 0 (unchanged) to 1 (fully `other`).
    func dsBlended(with other: Color, amount: Double) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { traits in
            let base = UIColor(self).resolvedColor(with: traits)
            let target = UIColor(other).resolvedColor(with: traits)
            // RGBA mirrors `getRed(_:green:blue:alpha:)`; splitting it would obscure the call.
            // swiftlint:disable:next large_tuple
            var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            // swiftlint:disable:next large_tuple
            var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            base.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            target.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            let t = CGFloat(amount)
            return UIColor(
                red:   r1 + (r2 - r1) * t,
                green: g1 + (g2 - g1) * t,
                blue:  b1 + (b2 - b1) * t,
                alpha: a1 + (a2 - a1) * t
            )
        })
        #else
        return self
        #endif
    }
}
