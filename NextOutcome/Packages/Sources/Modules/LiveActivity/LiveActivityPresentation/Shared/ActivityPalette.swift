import SwiftUI
import LiveActivityDomain

/// Colours for activity surfaces. The Dynamic Island is always black and the lock-screen
/// card uses the same dark base, so only the app's dark-theme token values apply here.
/// Values mirror `DSColor` (dark) because the extension does not link DesignSystem.
public enum ActivityPalette {
    /// Lock-screen card base (`DSColor.surface`, dark).
    public static let background = Color(hex: 0x0D0D0D)
    /// Raised fills such as pills and empty bar segments (`DSColor.surfaceElevated`, dark).
    public static let raised = Color(hex: 0x1C1C1E)
    /// Divider lines (`DSColor.separator`, dark).
    public static let separator = Color(hex: 0x2C2C2E)
    public static let textPrimary = Color(hex: 0xF4F6FB)
    public static let textSecondary = Color(hex: 0xA1A1A6)
    /// Brand blue (`DSColor.accent`).
    public static let accent = Color(hex: 0x3B8AF7)
    /// Rising values and positive P&L text (`DSColor.positive`, dark).
    public static let positive = Color(hex: 0x2FD27A)
    /// Falling values and negative P&L text (`DSColor.negative`, dark).
    public static let negative = Color(hex: 0xFF5E6B)
    /// Up/Down direction fills (`DSColor.cryptoUp` / `cryptoDown`, Display P3).
    public static let cryptoUp = Color(.displayP3, red: 80.0 / 255, green: 175.0 / 255, blue: 83.0 / 255)
    public static let cryptoDown = Color(.displayP3, red: 223.0 / 255, green: 48.0 / 255, blue: 33.0 / 255)
    /// USD price line in the five-minute chart (`DSColor.cryptoPriceLine`).
    public static let priceLine = Color(hex: 0xFF9500)
    /// Live badge red.
    public static let live = Color(hex: 0xFF453A)

    public static func trend(_ trend: ActivityFormat.Trend) -> Color {
        switch trend {
        case .up: positive
        case .down: negative
        case .flat: textSecondary
        }
    }

    /// A team colour usable on the black base. Feed colours that are too dark to read
    /// (navy, black kits) are mixed toward white; missing colours fall back to `fallback`.
    public static func team(_ hex: String?, fallback: Color = textSecondary) -> Color {
        guard let rgb = ActivityRGB(hex: hex) else { return fallback }
        let minimum = 0.18
        guard rgb.luminance < minimum else { return rgb.color }
        // Mix toward white until the relative luminance reaches `minimum`.
        var low = 0.0, high = 1.0
        for _ in 0..<12 {
            let mid = (low + high) / 2
            if rgb.mixed(towardWhite: mid).luminance < minimum { low = mid } else { high = mid }
        }
        return rgb.mixed(towardWhite: high).color
    }
}

/// sRGB triple used for contrast decisions on team colours.
struct ActivityRGB {
    let red: Double, green: Double, blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init?(hex: String?) {
        guard let raw = hex?.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: ""),
              raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func mixed(towardWhite amount: Double) -> ActivityRGB {
        ActivityRGB(red: red + (1 - red) * amount, green: green + (1 - green) * amount, blue: blue + (1 - blue) * amount)
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}
