import SwiftUI
import UIKit

@MainActor @Observable
final class HomeRailProgress {
    struct Sample: Equatable {
        let lower: String
        let upper: String
        let fraction: CGFloat
        let moving: Bool
    }

    private(set) var tapRevision: UInt = 0
    func requestSelection() { tapRevision &+= 1 }

    @ObservationIgnored private(set) var sample: Sample?
    @ObservationIgnored weak var rail: CategoryStrip?

    func update(lower: String, upper: String, fraction: CGFloat, moving: Bool) {
        let next = Sample(lower: lower, upper: upper, fraction: fraction, moving: moving)
        guard next != sample else { return }
        sample = next
        rail?.track(next)
    }
}

private struct HomeRailProgressKey: EnvironmentKey {
    static let defaultValue: HomeRailProgress? = nil
}

extension EnvironmentValues {
    var homeRailProgress: HomeRailProgress? {
        get { self[HomeRailProgressKey.self] }
        set { self[HomeRailProgressKey.self] = newValue }
    }
}

public struct CategoryRail: View {
    private let tabs: [HubTab]
    @Binding private var selected: HubTab
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 15

    public init(tabs: [HubTab] = HubTab.fallbackNav, selected: Binding<HubTab>) {
        self.tabs = tabs
        self._selected = selected
    }

    public var body: some View {
        CategoryStripBridge(tabs: tabs, selected: $selected, labelSize: labelSize)
            .frame(height: max(44, ceil(UIFont.boldSystemFont(ofSize: labelSize).lineHeight) + 24))
            .overlay(alignment: .bottom) {
                Rectangle().fill(DSColor.separator).frame(height: 0.5).allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

private struct CategoryStripBridge: UIViewRepresentable {
    let tabs: [HubTab]
    @Binding var selected: HubTab
    let labelSize: CGFloat
    @Environment(\.homeRailProgress) private var progress
    @Environment(\.layoutDirection) private var direction
    @Environment(\.locale) private var locale

    func makeUIView(context: Context) -> CategoryStrip { CategoryStrip() }

    func updateUIView(_ strip: CategoryStrip, context: Context) {
        strip.onSelect = { id in
            if let tab = tabs.first(where: { $0.id == id }) {
                if progress?.sample?.moving == true { progress?.requestSelection() }
                selected = tab
            }
        }
        strip.configure(tabs: tabs, selected: selected.id, size: labelSize, locale: locale,
                        rightToLeft: direction == .rightToLeft, progress: progress)
    }
}

@MainActor
final class CategoryStrip: UIView {
    private let scroll = CategoryScrollView()
    private let indicator = UIView()
    private var buttons: [CategoryButton] = []
    private var items: [HubTab] = []
    private var selectedID = ""
    private var locale: Locale?
    private var size: CGFloat = 0
    private var rtl = false
    private weak var progress: HomeRailProgress?
    private var sample: HomeRailProgress.Sample?
    private struct Jump {
        let target: String
        let weights: [CGFloat]
        let indicator: CGRect
        let offset: CGFloat
        var start: CFTimeInterval?
    }
    private var jump: Jump?
    private var jumpLink: UIUpdateLink?
    private var viewport: CGSize = .zero
    private var needsCenter = true
    // A swipe can begin after the user has manually scrolled the rail off centre.
    private var originIndex: CGFloat = 0
    private var originBias: CGFloat = 0
    var onSelect: ((String) -> Void)?

    init() {
        super.init(frame: .zero)
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.scrollsToTop = false
        scroll.accessibilityIdentifier = "home.categoryRail"
        addSubview(scroll)
        indicator.backgroundColor = UIColor(DSColor.textPrimary)
        indicator.layer.cornerRadius = 1
        indicator.isUserInteractionEnabled = false
        scroll.addSubview(indicator)
    }

    required init?(coder: NSCoder) { nil }

    func configure(tabs: [HubTab], selected: String, size: CGFloat, locale: Locale,
                   rightToLeft: Bool, progress: HomeRailProgress?) {
        if self.progress !== progress {
            if self.progress?.rail === self { self.progress?.rail = nil }
            self.progress = progress
            sample = progress?.sample
        }
        progress?.rail = self
        let changed = items.count != tabs.count || !zip(items, tabs).allSatisfy {
            $0.0.id == $0.1.id && $0.0.title == $0.1.title && $0.0.glyph == $0.1.glyph
        }
        if changed || self.size != size || self.locale != locale {
            stopJump()
            self.size = size
            self.locale = locale
            items = tabs
            buttons.forEach { $0.removeFromSuperview() }
            let language = Bundle.preferredLocalizations(from: Bundle.main.localizations,
                                                         forPreferences: [locale.identifier]).first
            let bundle = language.flatMap { Bundle.main.url(forResource: $0, withExtension: "lproj") }
                .flatMap { Bundle(url: $0) } ?? Bundle.main
            buttons = tabs.map { tab in
                let title = bundle.localizedString(forKey: tab.title, value: tab.title, table: nil)
                let button = CategoryButton(tab: tab, title: title, size: size)
                button.addAction(UIAction { [weak self] _ in self?.select(tab.id) }, for: .touchUpInside)
                scroll.insertSubview(button, belowSubview: indicator)
                return button
            }
            needsCenter = true
        }
        if rtl != rightToLeft { rtl = rightToLeft; needsCenter = true }
        if selectedID != selected {
            selectedID = selected
            if progress == nil { needsCenter = true }
        }
        scroll.accessibilityValue = "icon \(selected) visible"
        for button in buttons {
            button.accessibilityTraits = button.id == selected ? [.button, .selected] : [.button]
        }
        setNeedsLayout()
    }

    private func select(_ id: String) {
        if let index = buttons.firstIndex(where: { $0.id == id }),
           jump?.target != id, (jump != nil || abs(CGFloat(index) - displayPosition) > 1),
           window != nil, !UIAccessibility.isReduceMotionEnabled {
            jump = Jump(target: id, weights: buttons.map { max(0, $0.weight) },
                        indicator: indicator.frame, offset: scroll.contentOffset.x)
            if jumpLink == nil {
                jumpLink = UIUpdateLink(view: self) { [weak self] _, _ in
                    guard let self else { return }
                    if self.jump?.start == nil { self.jump?.start = CACurrentMediaTime() }
                    self.render(center: true)
                }
                jumpLink?.requiresContinuousUpdates = true
            }
            jumpLink?.isEnabled = true
        }
        onSelect?(id)
    }

    func stopJump() {
        jumpLink?.isEnabled = false
        jump = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopJump() }
    }

    func track(_ next: HomeRailProgress.Sample) {
        if next.moving && sample?.moving != true {
            originIndex = displayPosition
            originBias = scroll.contentOffset.x - centeredOffset(for: indicator.frame)
        }
        let wasMoving = sample?.moving == true
        let changedPage = sample?.lower != next.lower
        sample = next
        render(center: next.moving || wasMoving || changedPage, finishing: wasMoving && !next.moving)
    }

    private var endpoints: (first: Int, second: Int, fraction: CGFloat) {
        if let sample, let first = buttons.firstIndex(where: { $0.id == sample.lower }),
           let second = buttons.firstIndex(where: { $0.id == sample.upper }) {
            return (first, second, sample.fraction)
        }
        let current = buttons.firstIndex(where: { $0.id == selectedID }) ?? 0
        return (current, current, 0)
    }

    private var displayPosition: CGFloat {
        let pair = endpoints
        return CGFloat(pair.first) + CGFloat(pair.second - pair.first) * pair.fraction
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        render(center: needsCenter || viewport != bounds.size)
        viewport = bounds.size
        needsCenter = false
    }

    private func centeredOffset(for rect: CGRect) -> CGFloat {
        min(max(0, scroll.contentSize.width - bounds.width), max(0, rect.midX - bounds.width / 2))
    }

    private func render(center: Bool, finishing: Bool = false) {
        guard bounds.width > 0, !buttons.isEmpty else {
            indicator.isHidden = true
            return
        }
        indicator.isHidden = false
        let gap: CGFloat = 22
        let naturalWidth = buttons.reduce(2 * DSLayout.margin + 25) { $0 + $1.titleWidth }
            + gap * CGFloat(buttons.count - 1)
        let width = max(bounds.width, naturalWidth)
        let contentSize = CGSize(width: width, height: bounds.height)
        if scroll.contentSize != contentSize { scroll.contentSize = contentSize }
        let pair = endpoints
        // A distant selection commits its page immediately. Animate only the rail's two ends.
        let transition = jump
        let elapsed = transition?.start.map { (CACurrentMediaTime() - $0) / CategoryIconRevealState.labelDuration } ?? 0
        let t = CGFloat(min(1, max(0, elapsed)))
        let blend = t * t * (3 - 2 * t)
        let destination = transition.flatMap { j in buttons.firstIndex { $0.id == j.target } }
        var leading = DSLayout.margin
        for (index, button) in buttons.enumerated() {
            let weight: CGFloat
            if let transition, let destination {
                weight = transition.weights[index] * (1 - blend) + (index == destination ? blend : 0)
            } else {
                weight = (index == pair.first ? 1 - pair.fraction : 0) + (index == pair.second ? pair.fraction : 0)
            }
            let buttonWidth = button.titleWidth + 25 * weight
            button.frame = CGRect(x: rtl ? width - leading - buttonWidth : leading, y: 0,
                                  width: buttonWidth, height: bounds.height)
            button.apply(weight: weight, rtl: rtl)
            leading += buttonWidth + gap
        }
        let a = transition?.indicator ?? buttons[pair.first].frame
        let b = buttons[destination ?? pair.second].frame
        let fraction = transition == nil ? pair.fraction : blend
        indicator.frame = CGRect(x: a.minX + (b.minX - a.minX) * fraction, y: bounds.height - 2,
                                 width: a.width + (b.width - a.width) * fraction, height: 2)
        if transition != nil, t >= 1 { stopJump() }
        if center, !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating {
            let x: CGFloat
            if let transition {
                x = transition.offset + (centeredOffset(for: b) - transition.offset) * blend
            } else {
                let bias = (sample?.moving == true || finishing) ? originBias * max(0, 1 - abs(displayPosition - originIndex)) : 0
                x = min(width - bounds.width, max(0, centeredOffset(for: indicator.frame) + bias))
            }
            scroll.setContentOffset(CGPoint(x: x, y: 0), animated: false)
        }
    }
}

private final class CategoryScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        if view is CategoryButton { return true }
        return super.touchesShouldCancel(in: view)
    }
}

private final class CategoryButton: UIControl {
    let id: String
    let titleWidth: CGFloat
    private let text = UILabel()
    private let icon = UIImageView()
    private let size: CGFloat
    private(set) var weight: CGFloat = -1

    init(tab: HubTab, title: String, size: CGFloat) {
        self.id = tab.id
        self.size = size
        titleWidth = ceil((title as NSString).size(withAttributes: [.font: UIFont.boldSystemFont(ofSize: size)]).width)
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityIdentifier = "home.category.\(tab.id)"
        accessibilityLabel = title
        text.text = title
        text.textAlignment = .center
        addSubview(text)
        let image = nativeIconName(tab.id).flatMap { name in
            ShellNativeArt.image(catalogName: "CategoryIcons/" + name.catalog, fileName: name.file,
                                 folder: "ShellAssets", size: CGSize(width: 20, height: 20))
        } ?? UIImage(systemName: tab.glyph ?? TopicSymbol.name(for: tab.id))
        icon.image = image?.withRenderingMode(.alwaysTemplate)
        icon.tintColor = UIColor(DSColor.textPrimary)
        icon.contentMode = .scaleAspectFit
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    func apply(weight: CGFloat, rtl: Bool) {
        if self.weight != weight {
            self.weight = weight
            let w = UIFont.Weight.medium.rawValue + (UIFont.Weight.bold.rawValue - UIFont.Weight.medium.rawValue) * weight
            text.font = .systemFont(ofSize: size, weight: UIFont.Weight(rawValue: w))
            text.textColor = UIColor(DSColor.textSecondary.mix(with: DSColor.textPrimary, by: Double(weight)))
            let activeProgress = min(1, max(0, weight))
            let scale = CGFloat(CategoryIconRevealState.iconScale(activeProgress: Double(activeProgress)))
            icon.alpha = activeProgress
            icon.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        let iconSize = CGFloat(CategoryIconRevealState.iconSize)
        icon.bounds = CGRect(x: 0, y: 0, width: iconSize, height: iconSize)
        icon.center = CGPoint(x: rtl ? bounds.width - iconSize / 2 : iconSize / 2,
                              y: bounds.midY)
        text.frame = CGRect(x: rtl ? 0 : 25 * weight, y: 0, width: titleWidth, height: bounds.height)
    }

    private func nativeIconName(_ id: String) -> (catalog: String, file: String)? {
        switch id {
        case "all": return ("CategoryAll", "CategoryAll")
        case "politics", "elections", "elections-2026": return ("Politics", "Politics")
        case "world-cup": return ("Soccer", "Soccer")
        case "crypto": return ("Crypto", "Crypto")
        case "esports": return ("Esports", "Esports")
        case "economy": return ("Economy", "Economy")
        case "tech", "technology": return ("Technology", "Technology")
        case "culture", "pop-culture": return ("Culture", "Culture")
        case "weather": return ("Weather", "Weather")
        case "combos": return ("Multiple Categories", "MultipleCategories")
        default: return nil
        }
    }
}
