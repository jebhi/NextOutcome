import Observation
import SwiftUI

struct SportsCardColors: Equatable {
    let leading: Color?
    let trailing: Color?

    func mixed(with other: Self, by fraction: Double) -> Self {
        func mix(_ first: Color?, _ second: Color?) -> Color? {
            guard first != nil || second != nil else { return nil }
            return (first ?? .clear).mix(with: second ?? .clear, by: fraction)
        }
        return Self(leading: mix(leading, other.leading), trailing: mix(trailing, other.trailing))
    }
}

/// Scroll position is read by the glow layers, so the odds and score rows
/// don't need to update for each change in the content offset.
@Observable
final class CarouselSportsColors {
    var page: CGFloat = 0
    private var eventIDs: [String] = []
    var palettes: [String: SportsCardColors] = [:]

    func updateEvents(_ ids: [String]) {
        eventIDs = ids
        palettes = palettes.filter { ids.contains($0.key) }
    }

    func colors(for eventID: String, base: SportsCardColors) -> SportsCardColors {
        guard let index = eventIDs.firstIndex(of: eventID) else { return base }
        guard eventIDs.count > 1 else { return base }
        let count = CGFloat(eventIDs.count)
        var distance = page - CGFloat(index)
        if distance > count / 2 { distance -= count }
        if distance < -count / 2 { distance += count }
        let neighbor = (index + (distance < 0 ? -1 : 1) + eventIDs.count) % eventIDs.count
        guard abs(distance) < 1,
              let other = palettes[eventIDs[neighbor]] else { return base }

        // Both visible cards meet at the same mixed palette halfway through.
        // A card returning to an edge preview regains its own palette.
        let progress = 2 * Double(min(abs(distance), 1 - abs(distance)))
        let eased = 0.5 * progress * progress * (3 - 2 * progress)
        return eased > 0 ? base.mixed(with: other, by: eased) : base
    }
}

struct SportsCardAmbient: View {
    let eventID: String
    let colors: SportsCardColors
    @Environment(CarouselSportsColors.self) private var carousel: CarouselSportsColors?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let palette = reduceMotion ? colors : carousel?.colors(for: eventID, base: colors) ?? colors
        let leadingX = layoutDirection == .leftToRight ? 0.08 : 0.92
        ZStack {
            if let leading = palette.leading {
                glow(leading, center: UnitPoint(x: leadingX, y: 0.04))
            }
            if let trailing = palette.trailing {
                glow(trailing, center: UnitPoint(x: 1 - leadingX, y: 0.04))
            }
        }
        .mask {
            LinearGradient(stops: [
                .init(color: .white, location: 0.28),
                .init(color: .white.opacity(0.45), location: 0.54),
                .init(color: .clear, location: 0.76)
            ], startPoint: .top, endPoint: .bottom)
        }
        .onChange(of: colors, initial: true) { _, palette in
            carousel?.palettes[eventID] = palette
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glow(_ color: Color, center: UnitPoint) -> some View {
        let tint = color.mix(with: .gray, by: 0.20)
        return EllipticalGradient(stops: [
            .init(color: tint.opacity(0.17), location: 0),
            .init(color: tint.opacity(0.10), location: 0.42),
            .init(color: tint.opacity(0.035), location: 0.72),
            .init(color: tint.opacity(0), location: 1)
        ], center: center, endRadiusFraction: 0.82)
    }
}
