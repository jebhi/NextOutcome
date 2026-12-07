import SwiftUI

private struct SubSectionPillBoundsKey: PreferenceKey {
    static let defaultValue: [AnyHashable: CGRect] = [:]
    static func reduce(value: inout [AnyHashable: CGRect], nextValue: () -> [AnyHashable: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct SubSectionPillTrackSpaceKey: EnvironmentKey {
    static let defaultValue: AnyHashable? = nil
}

private extension EnvironmentValues {
    var subSectionPillTrackSpace: AnyHashable? {
        get { self[SubSectionPillTrackSpaceKey.self] }
        set { self[SubSectionPillTrackSpaceKey.self] = newValue }
    }
}

public extension View {
    /// Attaches an elastic liquid-stretching double-ring capsule track to a row or grid of
    /// `SubSectionPillButton`s. Each pill inside the track must provide a matching `pillID`.
    func subSectionPillTrack<ID: Hashable>(selectedID: ID?) -> some View {
        modifier(SubSectionPillTrackModifier(selectedID: selectedID.map { AnyHashable($0) }))
    }
}

private struct SubSectionPillTrackModifier: ViewModifier {
    let selectedID: AnyHashable?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var spaceID = UUID()
    @State private var bounds: [AnyHashable: CGRect] = [:]
    @State private var fromRect: CGRect = .zero
    @State private var toRect: CGRect = .zero
    @State private var hasInitialized = false
    @State private var baseStep: CGFloat = 0
    @State private var targetStep: CGFloat = 0
    @State private var animStep: CGFloat = 0

    private var unselectedFill: Color {
        colorScheme == .dark
            ? DSColor.surface
            : Color(red: 0.945, green: 0.949, blue: 0.957)
    }

    private var selectedFill: Color {
        colorScheme == .dark ? DSColor.surfaceElevated : Color.white
    }

    private var innerStrokeColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.24) : Color.black.opacity(0.11)
    }

    private var outerStrokeColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.075)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.subSectionPillTrackSpace, AnyHashable(spaceID))
            .coordinateSpace(name: spaceID)
            .background {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(bounds.keys), id: \.self) { key in
                        if let rect = bounds[key], rect.width > 7, rect.height > 7 {
                            Capsule()
                                .fill(unselectedFill)
                                .frame(width: rect.width - 7, height: rect.height - 7)
                                .position(x: rect.midX, y: rect.midY)
                        }
                    }
                    if hasInitialized, selectedID != nil, toRect.width > 7, toRect.height > 7 {
                        ElasticDoubleRingCapsule(
                            from: fromRect,
                            to: toRect,
                            step: animStep,
                            baseStep: baseStep,
                            targetStep: targetStep,
                            selectedFill: selectedFill,
                            innerStrokeColor: innerStrokeColor,
                            outerStrokeColor: outerStrokeColor
                        )
                    }
                }
                .allowsHitTesting(false)
            }
            .onPreferenceChange(SubSectionPillBoundsKey.self) { updated in
                bounds = updated
                syncSelectionRect(animated: false)
            }
            .onChange(of: selectedID) { _, _ in
                syncSelectionRect(animated: true)
            }
    }

    private func syncSelectionRect(animated: Bool) {
        guard let selectedID, let target = bounds[selectedID], target.width > 0, target.height > 0 else {
            return
        }
        if !hasInitialized || reduceMotion {
            fromRect = target
            toRect = target
            baseStep = targetStep
            animStep = targetStep
            hasInitialized = true
            return
        }
        if !animated {
            // Keep target aligned with layout updates (e.g. font/rotation) without canceling an in-flight stretch.
            toRect = target
            if animStep == targetStep {
                fromRect = target
            }
            return
        }
        guard target != toRect else { return }
        fromRect = toRect
        toRect = target
        baseStep = targetStep
        targetStep += 1
        withAnimation(.linear(duration: 0.36)) {
            animStep = targetStep
        }
    }
}

/// Renders the active concentric double-ring capsule with asymmetric leading/trailing
/// edge timing so the leading edge shoots ahead first and stretches the capsule across
/// neighboring tabs before the trailing edge snaps smoothly into place.
private struct ElasticDoubleRingCapsule: View, Animatable {
    let from: CGRect
    let to: CGRect
    var step: CGFloat
    let baseStep: CGFloat
    let targetStep: CGFloat
    let selectedFill: Color
    let innerStrokeColor: Color
    let outerStrokeColor: Color

    var animatableData: CGFloat {
        get { step }
        set { step = newValue }
    }

    private var progress: CGFloat {
        let span = targetStep - baseStep
        guard span > 0.0001 else { return 1 }
        return max(0, min(1, (step - baseStep) / span))
    }

    private static func easeOutCubic(_ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, x))
        let inv = 1 - t
        return 1 - inv * inv * inv
    }

    private static func easeInOutCubic(_ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, x))
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private var interpolatedRect: CGRect {
        let p = progress
        if p >= 1 || from == to { return to }
        if p <= 0 { return from }

        // Leading edge shoots ahead quickly (~56% of duration); trailing edge holds
        // briefly (~14%) then glides across, creating the liquid stretching capsule effect.
        let leadT = Self.easeOutCubic(p / 0.56)
        let trailT = Self.easeInOutCubic((p - 0.14) / 0.86)

        let movingRight = to.midX >= from.midX
        let curMinX = Self.lerp(from.minX, to.minX, movingRight ? trailT : leadT)
        let curMaxX = Self.lerp(from.maxX, to.maxX, movingRight ? leadT : trailT)

        let movingDown = to.midY >= from.midY
        let curMinY = Self.lerp(from.minY, to.minY, movingDown ? trailT : leadT)
        let curMaxY = Self.lerp(from.maxY, to.maxY, movingDown ? leadT : trailT)

        return CGRect(
            x: min(curMinX, curMaxX),
            y: min(curMinY, curMaxY),
            width: max(0, abs(curMaxX - curMinX)),
            height: max(0, abs(curMaxY - curMinY))
        )
    }

    var body: some View {
        let rect = interpolatedRect
        ZStack {
            Capsule()
                .fill(selectedFill)
                .overlay {
                    Capsule()
                        .strokeBorder(innerStrokeColor, lineWidth: 1)
                }
                .padding(3.5)
            Capsule()
                .strokeBorder(outerStrokeColor, lineWidth: 1)
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }
}

/// Double-ring capsule switcher button used for sub-section tabs under major categories
/// (e.g. Sports Games/Futures & leagues, Esports games, Breaking/Home/Crypto sub-tabs).
///
/// - Unselected: soft solid capsule fill, no border, muted secondary label.
/// - Selected: clean elevated/white fill, concentric double hairline capsule border,
///   and bold primary label.
public struct SubSectionPillButton<LabelContent: View>: View {
    private let isSelected: Bool
    private let minHeight: CGFloat
    private let horizontalPadding: CGFloat
    private let pillID: AnyHashable?
    private let namespace: Namespace.ID?
    private let selectionID: String
    private let onPress: (() -> Void)?
    private let action: () -> Void
    private let label: () -> LabelContent

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.subSectionPillTrackSpace) private var trackSpace

    public init(
        isSelected: Bool,
        minHeight: CGFloat = 36,
        horizontalPadding: CGFloat = 15,
        pillID: AnyHashable? = nil,
        namespace: Namespace.ID? = nil,
        selectionID: String = "subSectionPillSelection",
        onPress: (() -> Void)? = nil,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping () -> LabelContent
    ) {
        self.isSelected = isSelected
        self.minHeight = minHeight
        self.horizontalPadding = horizontalPadding
        self.pillID = pillID
        self.namespace = namespace
        self.selectionID = selectionID
        self.onPress = onPress
        self.action = action
        self.label = label
    }

    private var unselectedFill: Color {
        colorScheme == .dark
            ? DSColor.surface
            : Color(red: 0.945, green: 0.949, blue: 0.957)
    }

    private var selectedFill: Color {
        colorScheme == .dark ? DSColor.surfaceElevated : Color.white
    }

    private var innerStrokeColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.24) : Color.black.opacity(0.11)
    }

    private var outerStrokeColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.075)
    }

    @ViewBuilder
    private var standaloneBackground: some View {
        ZStack {
            Capsule()
                .fill(unselectedFill)
                .padding(3.5)
            if isSelected {
                let indicator = ZStack {
                    Capsule()
                        .fill(selectedFill)
                        .overlay {
                            Capsule()
                                .strokeBorder(innerStrokeColor, lineWidth: 1)
                        }
                        .padding(3.5)
                    Capsule()
                        .strokeBorder(outerStrokeColor, lineWidth: 1)
                }
                if let namespace {
                    indicator.matchedGeometryEffect(id: selectionID, in: namespace)
                } else {
                    indicator
                }
            }
        }
    }

    public var body: some View {
        let usesTrack = trackSpace != nil && pillID != nil
        Button {
            if usesTrack || reduceMotion {
                action()
            } else {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                    action()
                }
            }
        } label: {
            ZStack {
                label()
                    .font(.subheadline.weight(.bold))
                    .hidden()
                label()
                    .font(.subheadline.weight(isSelected ? .bold : .semibold))
                    .foregroundStyle(isSelected ? DSColor.textPrimary : DSColor.textSecondary)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: isSelected)
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, horizontalPadding)
                .frame(minHeight: minHeight)
                .padding(3.5)
                .background {
                    if usesTrack, let trackSpace, let pillID {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: SubSectionPillBoundsKey.self,
                                value: [pillID: proxy.frame(in: .named(trackSpace))]
                            )
                        }
                    } else {
                        standaloneBackground
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(SubSectionPillPressStyle(onPress: onPress))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

public extension SubSectionPillButton where LabelContent == Text {
    init(
        _ title: String,
        isSelected: Bool,
        minHeight: CGFloat = 36,
        horizontalPadding: CGFloat = 15,
        pillID: AnyHashable? = nil,
        namespace: Namespace.ID? = nil,
        selectionID: String = "subSectionPillSelection",
        onPress: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        self.init(
            isSelected: isSelected,
            minHeight: minHeight,
            horizontalPadding: horizontalPadding,
            pillID: pillID,
            namespace: namespace,
            selectionID: selectionID,
            onPress: onPress,
            action: action
        ) {
            Text(LocalizedStringKey(title))
        }
    }
}

private struct SubSectionPillPressStyle: ButtonStyle {
    let onPress: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.82), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { onPress?() }
            }
    }
}
