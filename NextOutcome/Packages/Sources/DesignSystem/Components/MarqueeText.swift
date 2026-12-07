import SwiftUI
#if canImport(UIKit)
import UIKit

/// A single-line name that reveals overflow while its owning feed is visible.
/// Core Animation moves the label without publishing per-frame SwiftUI state.
public struct MarqueeText: View {
    private let text: String
    private let font: Font
    private let color: Color
    private let alignment: Alignment
    private let textAlignment: TextAlignment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isHomeFeedActive) private var feedActive
    @Environment(\.fontResolutionContext) private var fontResolutionContext
    @State private var isVisible = true

    public init(_ text: String, pointSize: CGFloat, bold: Bool = false,
                color: Color = DSColor.textPrimary) {
        self.init(text, font: .system(size: pointSize, weight: bold ? .bold : .regular), color: color)
    }

    public init(_ text: String, font: Font, color: Color = DSColor.textPrimary,
                alignment: Alignment = .leading, textAlignment: TextAlignment = .leading) {
        self.text = text
        self.font = font
        self.color = color
        self.alignment = alignment
        self.textAlignment = textAlignment
    }

    public var body: some View {
        let resolvedFont = font.resolve(in: fontResolutionContext)
        let labelAlignment: NSTextAlignment = switch textAlignment {
        case .leading: .natural
        case .center: .center
        case .trailing: .right
        }
        MarqueeLabelBridge(
            text: text.components(separatedBy: .newlines).joined(separator: " "),
            font: resolvedFont.ctFont as UIFont,
            color: UIColor(color),
            alignment: labelAlignment,
            active: isVisible && feedActive && scenePhase == .active && !reduceMotion && !voiceOverEnabled
        )
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onDisappear { isVisible = true }
        .frame(maxWidth: .infinity, alignment: alignment)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}

private struct MarqueeLabelBridge: UIViewRepresentable {
    let text: String
    let font: UIFont
    let color: UIColor
    let alignment: NSTextAlignment
    let active: Bool

    func makeUIView(context: Context) -> MarqueeLabelView { MarqueeLabelView() }

    func updateUIView(_ view: MarqueeLabelView, context: Context) {
        view.configure(text: text, font: font, color: color, alignment: alignment, active: active)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarqueeLabelView, context: Context) -> CGSize? {
        let measured = uiView.measuredSize
        let proposedWidth = proposal.width ?? measured.width
        return CGSize(width: min(proposedWidth, measured.width), height: measured.height)
    }

    static func dismantleUIView(_ uiView: MarqueeLabelView, coordinator: ()) { uiView.stop() }
}

private final class MarqueeLabelView: UIView {
    private let label = UILabel()
    private var active = false
    private var alignment: NSTextAlignment = .natural
    private var motion: MarqueeMotion?
    private(set) var measuredSize = CGSize.zero
    private let animationKey = "overflow.translation"

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        label.numberOfLines = 1
        label.lineBreakMode = .byClipping
        addSubview(label)
    }

    required init?(coder: NSCoder) { return nil }

    func configure(text: String, font: UIFont, color: UIColor, alignment: NSTextAlignment, active: Bool) {
        let metricsChanged = label.text != text || label.font != font
        if metricsChanged {
            stop()
            label.text = text
            label.font = font
            let size = label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                height: CGFloat.greatestFiniteMagnitude))
            measuredSize = CGSize(width: ceil(size.width), height: ceil(font.lineHeight))
            invalidateIntrinsicContentSize()
        }
        label.textColor = color
        self.alignment = alignment
        self.active = active
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize { measuredSize }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let overflows = measuredSize.width > bounds.width
        label.textAlignment = overflows ? .natural : alignment
        let next = active && window != nil
            ? MarqueeMotion(contentWidth: measuredSize.width, viewportWidth: bounds.width) : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        label.bounds = CGRect(x: 0, y: 0, width: next == nil ? bounds.width : measuredSize.width,
                              height: measuredSize.height)
        label.center = CGPoint(x: label.bounds.width / 2, y: bounds.height / 2)
        CATransaction.commit()
        guard let next else { stop(); return }
        guard next != motion || label.layer.animation(forKey: animationKey) == nil else { return }
        stop()
        motion = next
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = next.offsets
        animation.keyTimes = next.keyTimes.map { NSNumber(value: $0) }
        animation.duration = next.duration
        animation.calculationMode = .linear
        animation.repeatCount = .infinity
        animation.beginTime = label.layer.convertTime(CACurrentMediaTime(), from: nil)
        label.layer.add(animation, forKey: animationKey)
    }

    func stop() {
        label.layer.removeAnimation(forKey: animationKey)
        motion = nil
    }
}
#else
public struct MarqueeText: View {
    private let text: String
    private let font: Font
    private let color: Color
    private let alignment: Alignment
    private let textAlignment: TextAlignment

    public init(_ text: String, pointSize: CGFloat, bold: Bool = false,
                color: Color = DSColor.textPrimary) {
        self.init(text, font: .system(size: pointSize, weight: bold ? .bold : .regular), color: color)
    }

    public init(_ text: String, font: Font, color: Color = DSColor.textPrimary,
                alignment: Alignment = .leading, textAlignment: TextAlignment = .leading) {
        self.text = text
        self.font = font
        self.color = color
        self.alignment = alignment
        self.textAlignment = textAlignment
    }

    public var body: some View {
        Text(verbatim: text).font(font).foregroundStyle(color).lineLimit(1)
            .multilineTextAlignment(textAlignment)
            .frame(maxWidth: .infinity, alignment: alignment).clipped()
    }
}
#endif
