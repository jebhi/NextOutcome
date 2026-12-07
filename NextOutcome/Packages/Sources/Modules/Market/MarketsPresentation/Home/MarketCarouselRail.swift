import SwiftUI
import DesignSystem

private struct MarketCarouselPosition<ID: Hashable>: Hashable {
    let id: ID
    let copy: Int
}

private struct MarketCarouselTile<Item: Identifiable>: Identifiable {
    let item: Item
    let id: MarketCarouselPosition<Item.ID>
}

private struct MarketCarouselHeight: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct MarketCarouselAutoplayTaskID<ID: Hashable>: Equatable {
    let itemIDs: [ID]
    let isEnabled: Bool
}

/// Shared geometry for the Home and Breaking market rails. The visual effect
/// doesn't change the scroll target frames.
struct MarketCarouselRail<Item: Identifiable, Card: View>: View {
    let items: [Item]
    let height: CGFloat
    @Binding var selection: Item.ID?
    var onPageChange: ((CGFloat) -> Void)? = nil
    var onPhaseChange: ((ScrollPhase) -> Void)? = nil
    var preferredCardWidth: ((CGFloat) -> CGFloat)? = nil
    var spacing: CGFloat = 16
    var usesCardChrome = true
    var loops = false
    var autoplays = false
    /// Perps mobile rails start at the leading16pt gutter and have no centre/depth effects.
    /// Home/Breaking keep the default centre-aligned geometry and transforms.
    var leadingPlain = false
    /// Small rails can grow past their minimum height to fit the tallest card.
    var fitsCardHeight = false
    @ViewBuilder let card: (Item) -> Card
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var measuredCardHeight: CGFloat = 0
    @State private var scrollPosition: MarketCarouselPosition<Item.ID>?
    private let shadowInset: CGFloat = 10

    private var isLooping: Bool { loops && items.count > 1 }
    private var copyCount: Int { isLooping ? 3 : 1 }
    private var middleCopy: Int { isLooping ? 1 : 0 }
    private var shouldAutoplay: Bool { autoplays && isLooping && !reduceMotion }

    var body: some View {
        GeometryReader { viewport in
            rail(width: viewport.size.width)
        }
        .frame(height: (fitsCardHeight ? max(height, measuredCardHeight) : height)
            + (leadingPlain ? 0 : shadowInset + 2))
        .padding(.horizontal, -DSLayout.margin)
        .onChange(of: items.map(\.id), initial: true) { _, ids in
            guard let firstID = ids.first else {
                selection = nil
                scrollPosition = nil
                return
            }
            let selectedID = selection.flatMap { ids.contains($0) ? $0 : nil } ?? firstID
            selection = selectedID
            scrollPosition = position(for: selectedID, copy: middleCopy)
        }
        .onChange(of: selection) { _, selectedID in
            guard let selectedID else {
                scrollPosition = nil
                return
            }
            guard items.contains(where: { $0.id == selectedID }) else { return }
            guard scrollPosition?.id != selectedID else { return }
            let copy = scrollPosition.map { preferredCopy(for: selectedID, from: $0) } ?? middleCopy
            scrollPosition = position(for: selectedID, copy: copy)
        }
        .onChange(of: scrollPosition) { _, newPosition in
            guard let newPosition, items.contains(where: { $0.id == newPosition.id }) else { return }
            if selection != newPosition.id { selection = newPosition.id }
        }
    }

    private func rail(width viewportWidth: CGFloat) -> some View {
        let layout = MarketCarouselLayout(viewportWidth: Double(viewportWidth),
                                          preferredCardWidth: preferredCardWidth.map { Double($0(viewportWidth)) },
                                          spacing: Double(spacing))
        let inset = leadingPlain ? DSLayout.margin : CGFloat(layout.inset)
        let width = CGFloat(layout.cardWidth)
        let anchor: UnitPoint = leadingPlain ? .leading : .center
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: spacing) {
                tiles(width: width)
            }
            .scrollTargetLayout()
            .padding(.top, leadingPlain ? 0 : 2)
            .padding(.bottom, leadingPlain ? 0 : shadowInset)
        }
        .contentMargins(.horizontal, inset, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: anchor))
        .scrollPosition(id: $scrollPosition, anchor: anchor)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onPreferenceChange(MarketCarouselHeight.self) { measuredCardHeight = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            guard onPageChange != nil else { return 0 }
            let offset = layoutDirection == .leftToRight
                ? geometry.contentOffset.x + geometry.contentInsets.leading
                : geometry.contentSize.width + geometry.contentInsets.leading
                    - geometry.containerSize.width - geometry.contentOffset.x
            let page = layout.page(at: Double(offset))
            guard isLooping else { return CGFloat(page) }
            let wrappedPage = page.truncatingRemainder(dividingBy: Double(items.count))
            return CGFloat(wrappedPage >= 0 ? wrappedPage : wrappedPage + Double(items.count))
        } action: { _, page in
            onPageChange?(page)
        }
        .onScrollPhaseChange { _, phase in
            onPhaseChange?(phase)
            if phase == .idle { recenterIfNeeded() }
        }
        .task(id: MarketCarouselAutoplayTaskID(itemIDs: items.map(\.id), isEnabled: shouldAutoplay)) {
            guard shouldAutoplay else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
                guard shouldAutoplay, !Task.isCancelled else { return }
                advanceToNextItem()
            }
        }
        .clipped()
    }

    private func tiles(width: CGFloat) -> some View {
        let slots = (0..<copyCount).flatMap { copy in
            items.map { MarketCarouselTile(item: $0, id: position(for: $0.id, copy: copy)) }
        }
        return ForEach(slots) { slot in
            tile(slot.item, width: width)
                .id(slot.id)
                .accessibilityHidden(isLooping && slot.id.copy != middleCopy)
        }
    }

    private func position(for id: Item.ID, copy: Int) -> MarketCarouselPosition<Item.ID> {
        MarketCarouselPosition(id: id, copy: copy)
    }

    private func preferredCopy(for id: Item.ID, from current: MarketCarouselPosition<Item.ID>) -> Int {
        guard isLooping,
              let currentIndex = items.firstIndex(where: { $0.id == current.id }),
              let targetIndex = items.firstIndex(where: { $0.id == id }) else { return middleCopy }

        let count = items.count
        if targetIndex == (currentIndex + 1) % count {
            let nextCopy = current.copy + (targetIndex == 0 ? 1 : 0)
            return (0..<copyCount).contains(nextCopy) ? nextCopy : middleCopy
        }
        if targetIndex == (currentIndex - 1 + count) % count {
            let previousCopy = current.copy - (targetIndex == count - 1 ? 1 : 0)
            return (0..<copyCount).contains(previousCopy) ? previousCopy : middleCopy
        }
        return middleCopy
    }

    private func advanceToNextItem() {
        guard let current = scrollPosition,
              let currentIndex = items.firstIndex(where: { $0.id == current.id }) else { return }

        let nextIndex = (currentIndex + 1) % items.count
        let nextCopy = current.copy + (nextIndex == 0 ? 1 : 0)
        let copy = (0..<copyCount).contains(nextCopy) ? nextCopy : middleCopy
        withAnimation(.smooth(duration: 0.4)) {
            scrollPosition = position(for: items[nextIndex].id, copy: copy)
        }
    }

    private func recenterIfNeeded() {
        guard isLooping, let current = scrollPosition, current.copy != middleCopy else { return }
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            scrollPosition = position(for: current.id, copy: middleCopy)
        }
    }

    @ViewBuilder private func sizedCard(_ item: Item, width: CGFloat) -> some View {
        if fitsCardHeight {
            card(item)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: width)
                .frame(minHeight: height, alignment: .topLeading)
                .background {
                    GeometryReader { bounds in
                        Color.clear.preference(key: MarketCarouselHeight.self, value: bounds.size.height)
                    }
                }
        } else {
            card(item).frame(width: width, height: height, alignment: .topLeading)
        }
    }

    @ViewBuilder private func tile(_ item: Item, width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20)
        let usesDepth = !reduceMotion
        let base = sizedCard(item, width: width)
            .clipShape(shape)
            .background {
                if usesCardChrome { shape.fill(colorScheme == .dark ? DSColor.surface : DSColor.background)
                    .shadow(color: .black.opacity(0.08), radius: 4, x: 0, y: 3) }
            }
            .overlay { if usesCardChrome { shape.strokeBorder(DSColor.separator, lineWidth: 0.5).allowsHitTesting(false) } }
        if leadingPlain { base }
        else {
            base.scrollTransition(.interactive.threshold(.centered), axis: .horizontal) { content, phase in
                let position = usesDepth ? phase.value : 0
                let distance = abs(position)
                return content
                    .scaleEffect(1 - 0.03 * distance)
                    .rotation3DEffect(.degrees(-position * 1.3), axis: (x: 0, y: 1, z: 0), perspective: 0.25)
                    .offset(y: 2 * distance)
            }
        }
    }
}
