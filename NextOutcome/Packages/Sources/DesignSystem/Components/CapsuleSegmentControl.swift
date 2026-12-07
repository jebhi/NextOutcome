import SwiftUI
#if canImport(UIKit)
import UIKit

/// A single moving capsule shared by detail navigation and compact segmented controls.
public struct CapsuleSegmentControl: UIViewRepresentable {
    public struct Item: Equatable {
        public var title: String
        public var badge: String?
        public var showsLiveDot: Bool
        public init(_ title: String, badge: String? = nil, showsLiveDot: Bool = false) {
            self.title = title
            self.badge = badge
            self.showsLiveDot = showsLiveDot
        }
    }

    let items: [Item]
    private let pageProgress: NativePageProgress?
    @Binding var selection: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var isActive

    public init(items: [Item], selection: Binding<Int>, pageProgress: NativePageProgress? = nil) {
        self.items = items
        self._selection = selection
        self.pageProgress = pageProgress
    }

    public func makeUIView(context: Context) -> Control { Control() }
    public func updateUIView(_ view: Control, context: Context) {
        view.onSelect = { selection = $0 }
        view.update(items: items, selection: selection, reduceMotion: reduceMotion,
                    active: isActive && scenePhase == .active)
        view.connect(pageProgress)
    }
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? {
        let size = uiView.intrinsicContentSize
        return CGSize(width: min(proposal.width ?? size.width, size.width), height: 40)
    }
    public static func dismantleUIView(_ uiView: Control, coordinator: ()) { uiView.stop() }

    @MainActor public final class Control: UIView {
        var onSelect: ((Int) -> Void)?
        private let indicator = UIView()
        private var buttons: [UIButton] = []
        private var items: [Item] = []
        private var selected = 0
        private var motion = CapsuleSegmentMotion()
        private var origin = CGRect.zero
        private var destination = CGRect.zero
        private var moving = false
        private var reduced = false
        private var active = true
        private var updateLink: UIUpdateLink?
        private weak var pageProgress: NativePageProgress?
        private var wasPaging = false

        func connect(_ progress: NativePageProgress?) {
            if pageProgress !== progress { pageProgress?.control = nil }
            pageProgress = progress
            progress?.control = self
            if let progress { trackPage(position: progress.position, isMoving: progress.isMoving) }
        }

        func trackPage(position: CGFloat, isMoving: Bool) {
            guard !buttons.isEmpty, position.isFinite else { return }
            moving = false
            updateLink?.isEnabled = false
            if isMoving { indicator.layer.removeAnimation(forKey: "landingPop") }
            let clamped = min(CGFloat(buttons.count - 1), max(0, position))
            let lower = Int(clamped.rounded(.down))
            let upper = min(buttons.count - 1, lower + 1)
            let fraction = clamped - CGFloat(lower)
            let start = buttons[lower].frame
            let end = buttons[upper].frame
            indicator.frame = CGRect(x: start.minX + (end.minX - start.minX) * fraction,
                                     y: start.minY, width: start.width + (end.width - start.width) * fraction,
                                     height: start.height)
            if wasPaging && !isMoving && active && !reduced && window != nil { landingPop() }
            wasPaging = isMoving
        }

        public init() {
            super.init(frame: .zero)
            backgroundColor = UIColor(DSColor.surface)
            layer.borderColor = UIColor(DSColor.separator).cgColor
            layer.borderWidth = 0.75
            layer.cornerRadius = 20
            indicator.backgroundColor = UIColor(DSColor.surfaceElevated)
            indicator.layer.cornerRadius = 18
            indicator.isUserInteractionEnabled = false
            addSubview(indicator)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        public override var intrinsicContentSize: CGSize {
            CGSize(width: buttons.reduce(CGFloat(4)) { $0 + max(60, $1.sizeThatFits(.init(width: 1000, height: 36)).width) }, height: 40)
        }

        func update(items: [Item], selection: Int, reduceMotion: Bool, active: Bool) {
            backgroundColor = UIColor(DSColor.surface)
            indicator.backgroundColor = UIColor(DSColor.surfaceElevated)
            layer.borderColor = UIColor(DSColor.separator).cgColor
            reduced = reduceMotion
            self.active = active
            let next = min(max(0, selection), max(0, items.count - 1))
            let changed = selected != next
            selected = next
            if self.items != items {
                self.items = items
                buttons.forEach { $0.removeFromSuperview() }
                buttons = items.enumerated().map { index, item in
                    let button = UIButton(type: .system)
                    var configuration = UIButton.Configuration.plain()
                    configuration.contentInsets = .init(top: 0, leading: 14, bottom: 0, trailing: 14)
                    configuration.title = item.title
                    if item.showsLiveDot { configuration.image = UIImage(systemName: "circle.fill") }
                    configuration.imagePadding = 5
                    configuration.preferredSymbolConfigurationForImage = .init(pointSize: 6)
                    button.configuration = configuration
                    button.accessibilityLabel = [item.title, item.badge].compactMap { $0 }.joined(separator: ", ")
                    if let badge = item.badge {
                        let label = UILabel()
                        label.text = badge
                        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .heavy)
                        label.textColor = .white
                        label.backgroundColor = UIColor(DSColor.negative)
                        label.textAlignment = .center
                        label.layer.cornerRadius = 7
                        label.clipsToBounds = true
                        label.tag = 100
                        button.addSubview(label)
                        button.configuration?.contentInsets.trailing += max(18, label.intrinsicContentSize.width + 8)
                    }
                    button.addAction(UIAction { [weak self] _ in self?.onSelect?(index) }, for: .touchUpInside)
                    addSubview(button)
                    return button
                }
                invalidateIntrinsicContentSize()
                setNeedsLayout()
            }
            for (index, button) in buttons.enumerated() {
                button.configuration?.baseForegroundColor = UIColor(index == selected ? DSColor.textPrimary : DSColor.textSecondary)
                button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                    var attributes = incoming
                    attributes.font = UIFont.systemFont(ofSize: 14, weight: index == next ? .heavy : .semibold)
                    return attributes
                }
                button.accessibilityTraits = index == selected ? [.button, .selected] : .button
            }
            if changed, pageProgress == nil, !indicator.frame.isEmpty, !reduced, active, window != nil {
                origin = indicator.frame
                indicator.layer.removeAnimation(forKey: "landingPop")
                motion.restart()
                moving = true
            }
            if changed { invalidateIntrinsicContentSize() }
            if reduced || !active { stop() }
            setNeedsLayout()
            layoutIfNeeded()
            reconcileDriver()
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            let preferred = max(1, intrinsicContentSize.width - 4)
            var x: CGFloat = 2
            for (index, button) in buttons.enumerated() {
                let width = max(60, button.sizeThatFits(.init(width: 1000, height: 36)).width) * max(0, bounds.width - 4) / preferred
                button.frame = .init(x: x, y: 2, width: width, height: max(0, bounds.height - 4))
                if let badge = button.viewWithTag(100) as? UILabel {
                    let badgeWidth = max(18, badge.intrinsicContentSize.width + 8)
                    badge.frame = .init(x: max(0, width - badgeWidth - 8), y: (button.bounds.height - 16) / 2, width: badgeWidth, height: 16)
                }
                if index == selected { destination = button.frame }
                x += width
            }
            indicator.isHidden = buttons.isEmpty
            if let pageProgress { trackPage(position: pageProgress.position, isMoving: pageProgress.isMoving) }
            else if !moving { indicator.frame = destination }
        }

        public override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stop() }
            reconcileDriver()
        }

        private func reconcileDriver() {
            guard moving, active, !reduced, window != nil else {
                updateLink?.isEnabled = false
                return
            }
            if updateLink == nil {
                updateLink = UIUpdateLink(view: self) { [weak self] _, _ in self?.step() }
                updateLink?.preferredFrameRateRange = .init(minimum: 80, maximum: 120, preferred: 120)
                updateLink?.requiresContinuousUpdates = true
            }
            updateLink?.isEnabled = true
        }

        private func step() {
            let landed = motion.advance()
            let progress = CGFloat(motion.progress)
            indicator.frame = .init(x: origin.minX + (destination.minX - origin.minX) * progress,
                                    y: destination.minY,
                                    width: origin.width + (destination.width - origin.width) * progress,
                                    height: destination.height)
            if landed {
                moving = false
                updateLink?.isEnabled = false
                landingPop()
            }
        }

        private func landingPop() {
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [1, 1.03, 1]
            pop.keyTimes = [0, 0.45, 1]
            pop.duration = 0.25
            pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
            indicator.layer.add(pop, forKey: "landingPop")
        }

        func stop() {
            moving = false
            wasPaging = false
            updateLink?.isEnabled = false
            indicator.layer.removeAnimation(forKey: "landingPop")
            indicator.frame = destination
        }
    }
}
#endif
