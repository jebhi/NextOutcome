import SwiftUI

/// The header brand mark. Same geometry as DesignSystem's `PolymarketMark`, which the
/// extension cannot link; keep the two paths identical.
public struct ActivityBrandMarkShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 35.5))
        path.addLine(to: CGPoint(x: 136.3, y: 0))
        path.addLine(to: CGPoint(x: 136.3, y: 168))
        path.addLine(to: CGPoint(x: 0, y: 132.5))
        path.closeSubpath()
        let triangles: [[CGPoint]] = [
            [.init(x: 27.9, y: 122.2), .init(x: 121, y: 148.3), .init(x: 121, y: 96.1)],
            [.init(x: 15.2, y: 110.1), .init(x: 108.2, y: 84), .init(x: 15.2, y: 57.9)],
            [.init(x: 27.9, y: 45.8), .init(x: 121, y: 71.9), .init(x: 121, y: 19.7)]
        ]
        for points in triangles {
            path.move(to: points[0])
            path.addLine(to: points[1])
            path.addLine(to: points[2])
            path.closeSubpath()
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 136.3, y: rect.height / 168))
            .applying(CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }
}

/// Small grey mark + wordmark for the top-right header slot, like Flighty's "FLIGHTY".
public struct ActivityBrandLabel: View {
    private let showsWordmark: Bool

    public init(showsWordmark: Bool = true) {
        self.showsWordmark = showsWordmark
    }

    public var body: some View {
        HStack(spacing: 4) {
            ActivityBrandMarkShape()
                .fill(style: FillStyle(eoFill: true))
                .frame(width: 9, height: 11)
            if showsWordmark {
                Text(verbatim: "POLYMARKET")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.4)
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(ActivityPalette.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Polymarket"))
    }
}
