import Foundation

/// The same center is reachable for the first and last cards, without spacer targets.
struct MarketCarouselLayout: Equatable {
    let viewportWidth: Double
    let cardWidth: Double
    let spacing: Double
    var inset: Double { max(0, (viewportWidth - cardWidth) / 2) }
    var stride: Double { max(1, cardWidth + spacing) }

    init(viewportWidth: Double, preferredCardWidth: Double? = nil, spacing: Double = 16) {
        let width = viewportWidth.isFinite ? max(1, viewportWidth) : 1
        self.viewportWidth = width
        self.spacing = spacing.isFinite ? max(0, spacing) : 0
        let requested = preferredCardWidth.flatMap { $0.isFinite ? $0 : nil }
            ?? (width - 2 * min(28, width * 0.1))
        cardWidth = min(width, max(1, requested))
    }

    func page(at offset: Double) -> Double { offset.isFinite ? offset / stride : 0 }
    func offset(for index: Int) -> Double { Double(max(0, index)) * stride }
    func contentWidth(count: Int) -> Double { count > 0 ? Double(count) * stride - spacing + 2 * inset : 0 }
}
