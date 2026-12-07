import Foundation

/// Rendering policy shared by the native surface and Foundation regression tests.
/// Forced means bypass frame-rate throttling, never bypass real viewport visibility.
enum RealtimeChartRenderPolicy {
    static func shouldPaint(force: Bool, visible: Bool, hasLayout: Bool) -> Bool { visible && hasLayout }
    static func driverMode(for modelMode: RealtimeChartDriverMode,
                           needsAdditionalFrames: Bool) -> RealtimeChartDriverMode {
        guard modelMode != .stopped, modelMode != .transition else { return modelMode }
        return needsAdditionalFrames ? .active : modelMode
    }
    static func isEventDrivenPreview(_ configuration: RealtimeChartConfiguration) -> Bool {
        !configuration.isLive && !configuration.showsAxes && !configuration.showsTimeLabels
            && !configuration.showsLegend && !configuration.showsInspectionReadout
            && !configuration.showsEndpointLabels && !configuration.allowsInspection
    }
}

private struct ChartScrubSelectionFeedback {
    private var previousTimestamp: TimeInterval?
    private var lastFeedbackX: CGFloat?

    init(timestamp: TimeInterval?, chartX: CGFloat) {
        previousTimestamp = timestamp
        lastFeedbackX = timestamp == nil ? nil : chartX
    }

    mutating func shouldEmitOnMove(timestamp: TimeInterval, chartX: CGFloat) -> Bool {
        let previous = previousTimestamp
        previousTimestamp = timestamp
        guard let previous, timestamp != previous else { return false }
        if let lastFeedbackX, abs(chartX - lastFeedbackX) < 3 { return false }
        lastFeedbackX = chartX
        return true
    }
}

#if canImport(UIKit) && canImport(SwiftUI)
import SwiftUI
import UIKit
import QuartzCore

/// Thin native rendering boundary. Colors follow the caller's stable series IDs; text/grid
/// use DesignSystem tokens. The single visual tail lives in RealtimeLineChartModel.
public struct RealtimeLineChart: View {
    private let series: [RealtimeChartSeries]
    private let configuration: RealtimeChartConfiguration
    private let contextID: String
    private let time: TimeInterval
    private let isActive: Bool
    private let colors: [String: Color]
    private let identifier: String?
    private let axisFormatter: (Double, Int) -> String
    private let tooltipFormatter: (Double) -> String
    private let inspectionNumberFormat: GlyphNumberFormat?
    private let callback: ((RealtimeChartInspection?) -> Void)?
    private let reduceMotionOverride: Bool?
    private let playsInspectionHaptics: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var inspection: RealtimeChartInspection?
    @State private var showsData = false

    public init(series: [RealtimeChartSeries], configuration: RealtimeChartConfiguration,
                contextID: String, time: TimeInterval, isActive: Bool = true, colors: [String: Color],
                accessibilityIdentifier: String? = nil,
                axisValueFormatter: @escaping (Double, Int) -> String,
                tooltipValueFormatter: @escaping (Double) -> String,
                onInspectionChanged: ((RealtimeChartInspection?) -> Void)? = nil,
                inspectionNumberFormat: GlyphNumberFormat? = nil,
                reduceMotionOverride: Bool? = nil,
                playsInspectionHaptics: Bool = true) {
        self.series = series; self.configuration = configuration; self.contextID = contextID
        self.time = time; self.isActive = isActive; self.colors = colors; identifier = accessibilityIdentifier
        axisFormatter = axisValueFormatter; tooltipFormatter = tooltipValueFormatter
        callback = onInspectionChanged; self.reduceMotionOverride = reduceMotionOverride
        self.inspectionNumberFormat = inspectionNumberFormat
        self.playsInspectionHaptics = playsInspectionHaptics
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if configuration.showsLegend && series.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(series) { item in
                            HStack(spacing: 5) {
                                Capsule().fill(colors[item.id] ?? DSColor.chartPrimary).frame(width: 14, height: 2)
                                Text(item.name).font(.caption).foregroundStyle(DSColor.textSecondary)
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            RealtimeChartNativeSurface(series: series, configuration: configuration, contextID: contextID,
                time: time, isActive: isActive && scenePhase == .active,
                reduceMotion: reduceMotionOverride ?? reduceMotion, colors: colors, identifier: identifier,
                axisFormatter: axisFormatter, tooltipFormatter: tooltipFormatter, inspectionNumberFormat: inspectionNumberFormat,
                playsInspectionHaptics: playsInspectionHaptics, callback: { value in
                    if configuration.presentation != .marketDetail { inspection = value }
                    callback?(value)
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contextMenu {
                    if configuration.presentation == .marketDetail {
                        Button("Chart data", systemImage: "tablecells") { showsData = true }
                    }
                }
            if configuration.showsInspectionReadout && configuration.presentation != .marketDetail {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        if let inspection {
                            Text(Date(timeIntervalSince1970: inspection.timestamp), style: .time)
                                .font(.caption2).foregroundStyle(DSColor.textSecondary)
                        }
                        if inspectionNumberFormat == nil {
                            ForEach(readout) { row in
                                HStack(spacing: 5) {
                                    if series.count > 1 {
                                        Capsule().fill(colors[row.id] ?? DSColor.chartPrimary).frame(width: 12, height: 2)
                                        Text(row.name).foregroundStyle(DSColor.textSecondary)
                                    }
                                    Text(row.sample.map { tooltipFormatter($0.value) } ?? "Unavailable")
                                        .foregroundStyle(DSColor.textPrimary)
                                }.font(.caption).accessibilityElement(children: .combine)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button { showsData = true } label: {
                        Image(systemName: "tablecells").font(.caption).padding(8)
                    }
                    .foregroundStyle(DSColor.textSecondary)
                    .accessibilityLabel("Chart data")
                    .accessibilityHint("Read the original observations without touching the chart")
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $showsData) { dataTable }
        .onChange(of: contextID) { _, _ in inspection = nil; showsData = false }
        .onChange(of: isActive) { _, active in if !active { inspection = nil } }
    }

    private var readout: [RealtimeChartInspectionValue] {
        inspection?.values ?? series.map { item in
            .init(id: item.id, name: item.name, sample: item.samples.last(where: { $0.value.isFinite && $0.timestamp.isFinite }))
        }
    }

    private var dataTable: some View {
        NavigationStack {
            List {
                if let baseline = configuration.baseline, baseline.isFinite {
                    Section(configuration.baselineLabel) { Text(tooltipFormatter(baseline)).foregroundStyle(DSColor.textPrimary) }
                }
                ForEach(series) { item in
                    Section(item.name) {
                        ForEach(Array(item.samples.enumerated()), id: \.offset) { _, sample in
                            if sample.timestamp.isFinite && sample.value.isFinite {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(tooltipFormatter(sample.value)).foregroundStyle(DSColor.textPrimary)
                                    Text(Date(timeIntervalSince1970: sample.timestamp), format: .dateTime.month().day().hour().minute().second())
                                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                                    if sample.startsNewSegment { Text("New data segment").font(.caption2).foregroundStyle(DSColor.textSecondary) }
                                }.accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Chart data")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsData = false } } }
        }
    }
}

private struct ChartInspectionNumber: View, Equatable {
    let row: RealtimeChartInspectionValue
    let color: Color
    let format: GlyphNumberFormat
    let reduced: Bool
    let fixedHistory: Bool
    let locale: Locale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.name).font(.caption.weight(.medium)).lineLimit(1).foregroundStyle(color).zIndex(1)
            GlyphMotionNumber(number: row.sample?.value, pointSize: fixedHistory ? 38 : 30, weight: .heavy,
                              role: .odds, format: format, alignment: .leading)
                .foregroundStyle(fixedHistory ? DSColor.textPrimary : color)
                .environment(\.glyphNumberAllowsOverflow, fixedHistory)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.glyphNumberReduceMotionOverride, reduced)
        .environment(\.locale, locale)
    }
}

private struct ChartDetailInspectionBadge: View, Equatable {
    let name: String
    let value: Double
    let color: Color
    let reduced: Bool
    let numberWidth: CGFloat
    let locale: Locale

    var body: some View {
        HStack(spacing: 3) {
            Text(name + ":")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .trailing)
            GlyphMotionNumber(number: value, pointSize: 12, weight: .semibold,
                              role: .odds, format: .probability, width: numberWidth, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color, in: RoundedRectangle(cornerRadius: 5))
        .environment(\.glyphNumberReduceMotionOverride, reduced)
        .environment(\.locale, locale)
    }
}

private struct RealtimeChartNativeSurface: UIViewRepresentable {
    let series: [RealtimeChartSeries]
    let configuration: RealtimeChartConfiguration
    let contextID: String
    let time: TimeInterval
    let isActive: Bool
    let reduceMotion: Bool
    let colors: [String: Color]
    let identifier: String?
    let axisFormatter: (Double, Int) -> String
    let tooltipFormatter: (Double) -> String
    let inspectionNumberFormat: GlyphNumberFormat?
    let playsInspectionHaptics: Bool
    let callback: (RealtimeChartInspection?) -> Void

    func makeUIView(context: Context) -> RealtimeChartRenderView {
        RealtimeChartRenderView(configuration: configuration)
    }
    func updateUIView(_ view: RealtimeChartRenderView, context: Context) {
        view.update(series: series, configuration: configuration, contextID: contextID, time: time,
                    isActive: isActive, reduceMotion: reduceMotion, colors: colors,
                    identifier: identifier, axisFormatter: axisFormatter,
                    tooltipFormatter: tooltipFormatter, inspectionNumberFormat: inspectionNumberFormat,
                    playsInspectionHaptics: playsInspectionHaptics,
                    locale: context.environment.locale, callback: callback)
    }
    static func dismantleUIView(_ view: RealtimeChartRenderView, coordinator: ()) { view.tearDown() }
}

@MainActor
enum ChartIntroStroke {
    static func add(to line: CAShapeLayer) {
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = RealtimeChartIntroState.duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        line.strokeEnd = 0
        line.add(animation, forKey: RealtimeChartIntroState.animationKey)
        // Keep the final model value when Core Animation removes the completed animation.
        line.strokeEnd = 1
    }
}

@MainActor
final class ChartLayerCache {
    let traceContainer = CALayer()
    let inspectionFade = CAGradientLayer()
    let body = CAShapeLayer()
    let head = CAShapeLayer()
    let bodyArea = CAShapeLayer()
    let headArea = CAShapeLayer()
    let marker = CAShapeLayer()
    let inspectionMarker = CAShapeLayer()
    let currentLine = CAShapeLayer()
    let endpointHalo = CAShapeLayer()
    let endpointParticles = CAShapeLayer()
    let endpointContainer = CALayer()
    var lastEndpoint: RealtimeChartSample?
    var endpointEffectStarted: Double?
    var endpointUpdateCount = 0
    /// Rolling spot endpoint: the halo runs on its own clock; bursts follow caller-chosen quotes.
    var haloOrigin: Double?
    var burstStarted: Double?
    var burstSeed: UInt64 = 0
    var burstDirection: CGFloat = 1
    let previewArea = CAGradientLayer()
    let previewAreaMask = CAShapeLayer()
    var path = CGMutablePath()
    var version: UInt64?
    var areaVersion: UInt64?
    var areaIsPreview = false
    var reference: RealtimeChartMapping?
    private var introLine: CAShapeLayer?
    private var switchingLine: CAShapeLayer?

    init(in parent: CALayer, endpointParent: CALayer) {
        traceContainer.anchorPoint = .zero; traceContainer.position = .zero
        parent.addSublayer(traceContainer)
        inspectionFade.startPoint = CGPoint(x: 0, y: 0.5)
        inspectionFade.endPoint = CGPoint(x: 1, y: 0.5)
        previewArea.isHidden = true
        previewAreaMask.anchorPoint = .zero; previewAreaMask.position = .zero
        previewAreaMask.fillColor = UIColor.black.cgColor
        previewArea.mask = previewAreaMask
        previewArea.startPoint = CGPoint(x: 0.5, y: 0)
        previewArea.endPoint = CGPoint(x: 0.5, y: 1)
        traceContainer.addSublayer(previewArea)
        for layer in [bodyArea, headArea, body, head] {
            layer.anchorPoint = .zero; layer.position = .zero
            traceContainer.addSublayer(layer)
        }
        endpointContainer.anchorPoint = .zero; endpointContainer.position = .zero
        endpointParent.addSublayer(endpointContainer)
        for layer in [endpointHalo, endpointParticles, marker, inspectionMarker, currentLine] {
            layer.anchorPoint = .zero; layer.position = .zero
            endpointContainer.addSublayer(layer)
        }
        for layer in [body, head] { layer.fillColor = nil; layer.lineCap = .round; layer.lineJoin = .round }
    }
    func remove() {
        finishLineAnimations()
        traceContainer.removeFromSuperlayer()
        previewArea.removeFromSuperlayer()
        endpointContainer.removeFromSuperlayer()
        for layer in [body, head, bodyArea, headArea, endpointHalo, endpointParticles, marker, inspectionMarker, currentLine] { layer.removeFromSuperlayer() }
    }

    func startIntro() {
        finishLineAnimations()
        let line = CAShapeLayer()
        line.fillColor = nil
        line.lineWidth = body.lineWidth
        line.lineCap = body.lineCap
        line.lineJoin = body.lineJoin
        traceContainer.addSublayer(line)
        introLine = line
        updateIntroPath()
        body.isHidden = true
        head.isHidden = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak line] in
            MainActor.assumeIsolated {
                guard let self, let line, self.introLine === line else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.finishIntro()
                CATransaction.commit()
            }
        }
        ChartIntroStroke.add(to: line)
        CATransaction.commit()
    }

    func updateIntroPath() {
        guard let line = introLine else { return }
        line.path = fullPath()
        line.strokeColor = body.strokeColor
    }

    private func fullPath() -> CGPath {
        let fullPath = CGMutablePath()
        if let path = body.path { fullPath.addPath(path, transform: body.affineTransform()) }
        if let path = head.path { fullPath.addPath(path) }
        return fullPath
    }

    func visiblePath() -> CGPath {
        switchingLine?.presentation()?.path ?? switchingLine?.path ?? fullPath()
    }

    func animateCommit(from previous: CGPath, duration: TimeInterval) {
        finishLineAnimations()
        let target = fullPath()
        guard !previous.isEmpty, !target.isEmpty else { return }
        let line = CAShapeLayer()
        line.fillColor = nil
        line.lineWidth = body.lineWidth
        line.strokeColor = body.strokeColor
        line.lineJoin = body.lineJoin
        line.lineCap = body.lineCap
        traceContainer.addSublayer(line)
        switchingLine = line
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak line] in
            MainActor.assumeIsolated {
                guard let self, let line, self.switchingLine === line else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.finishLineAnimations()
                CATransaction.commit()
            }
        }
        let animation: CABasicAnimation
        if let (from, to) = ChartStrokeTransition.compatiblePaths(from: previous, to: target) {
            line.path = to
            body.isHidden = true
            head.isHidden = true
            animation = CABasicAnimation(keyPath: "path")
            animation.fromValue = from
            animation.toValue = to
        } else {
            // Keep genuine gaps when the old and new traces have different subpaths.
            line.path = previous
            line.opacity = 0
            animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 1
            animation.toValue = 0
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            appear.duration = duration
            appear.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for shape in [body, head] { shape.add(appear, forKey: "committedDataFade") }
        }
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        line.add(animation, forKey: "committedDataTransition")
        CATransaction.commit()
    }

    func finishIntro() {
        guard let line = introLine else { return }
        introLine = nil
        line.removeAnimation(forKey: RealtimeChartIntroState.animationKey)
        line.removeFromSuperlayer()
        body.isHidden = false
        head.isHidden = false
    }

    func finishLineAnimations() {
        finishIntro()
        switchingLine?.removeFromSuperlayer()
        switchingLine = nil
        for shape in [body, head] {
            shape.removeAnimation(forKey: "committedDataFade")
            shape.isHidden = false
        }
    }

    func updateInspectionFade(fraction: Double?, size: CGSize, leadingFade: CGFloat? = nil) {
        traceContainer.bounds = CGRect(origin: .zero, size: size)
        if let leadingFade, leadingFade > 0, size.width > 0 {
            let leadingEnd = min(1, max(0, Double(leadingFade / size.width)))
            guard let fraction else {
                guard leadingEnd > 0 else { traceContainer.mask = nil; return }
                inspectionFade.frame = traceContainer.bounds
                inspectionFade.colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.cgColor]
                inspectionFade.locations = [0, NSNumber(value: leadingEnd)]
                traceContainer.mask = inspectionFade
                return
            }
            let clamped = min(1, max(0, fraction))
            let dimAlpha: CGFloat = 0.28
            inspectionFade.frame = traceContainer.bounds
            if clamped > leadingEnd {
                let stop = NSNumber(value: clamped)
                inspectionFade.colors = [
                    UIColor.white.withAlphaComponent(0).cgColor,
                    UIColor.white.cgColor,
                    UIColor.white.cgColor,
                    UIColor.white.withAlphaComponent(dimAlpha).cgColor
                ]
                inspectionFade.locations = [0, NSNumber(value: leadingEnd), stop, stop]
            } else {
                let splitAlpha = leadingEnd > 0 ? CGFloat(clamped / leadingEnd) : 1
                let stop = NSNumber(value: clamped)
                inspectionFade.colors = [
                    UIColor.white.withAlphaComponent(0).cgColor,
                    UIColor.white.withAlphaComponent(splitAlpha).cgColor,
                    UIColor.white.withAlphaComponent(splitAlpha * dimAlpha).cgColor,
                    UIColor.white.withAlphaComponent(dimAlpha).cgColor
                ]
                inspectionFade.locations = [0, stop, stop, NSNumber(value: leadingEnd)]
            }
            traceContainer.mask = inspectionFade
            return
        }
        guard let fraction else { traceContainer.mask = nil; return }
        let position = NSNumber(value: min(1, max(0, fraction)))
        inspectionFade.frame = traceContainer.bounds
        inspectionFade.colors = [UIColor.white.cgColor, UIColor.white.cgColor,
                                 UIColor.white.withAlphaComponent(0.18).cgColor,
                                 UIColor.white.withAlphaComponent(0.18).cgColor]
        inspectionFade.locations = [0, position, position, 1]
        traceContainer.mask = inspectionFade
    }

    func resetEndpointEffect() {
        lastEndpoint = nil
        endpointEffectStarted = nil
        haloOrigin = nil
        burstStarted = nil
        endpointHalo.path = nil
        endpointParticles.path = nil
    }

    func updateEndpointEffect(sample: RealtimeChartSample?, point: RealtimeChartPoint?,
                              color: UIColor, time: Double, enabled: Bool, periodic: Bool = false,
                              spot: Bool = false) -> Bool {
        defer { lastEndpoint = sample }
        if spot { return updateSpotEndpointEffect(sample: sample, point: point, color: color, time: time, enabled: enabled) }
        guard enabled, let sample, let point else {
            endpointEffectStarted = nil
            endpointHalo.path = nil
            endpointParticles.path = nil
            return false
        }
        if let lastEndpoint, sample.timestamp > lastEndpoint.timestamp, sample.value != lastEndpoint.value {
            endpointEffectStarted = time
            endpointUpdateCount += 1
        }
        if periodic { endpointEffectStarted = time - time.truncatingRemainder(dividingBy: 1.4) }
        guard let started = endpointEffectStarted else { return false }
        let progress = min(1, max(0, (time - started) / (periodic ? 1.4 : 0.5)))
        guard progress < 1 else {
            endpointEffectStarted = nil
            endpointHalo.path = nil
            endpointParticles.path = nil
            return false
        }
        let radius = 5 + 13 * progress
        endpointHalo.fillColor = periodic ? nil : color.withAlphaComponent(0.16 * (1 - progress)).cgColor
        endpointHalo.strokeColor = periodic ? color.withAlphaComponent(0.5 * (1 - progress)).cgColor : nil
        endpointHalo.lineWidth = 1.5
        endpointHalo.path = CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                   width: radius * 2, height: radius * 2), transform: nil)
        let particles = CGMutablePath()
        if !periodic && endpointUpdateCount % 3 == 0 {
            for index in 0..<5 {
                let angle = Double(index) * 2 * .pi / 5 + Double(endpointUpdateCount % 7) * 0.3
                let distance = 5 + 19 * progress
                let size = 1.4 * (1 - progress)
                particles.addEllipse(in: CGRect(x: point.x + cos(angle) * distance - size,
                                                y: point.y + sin(angle) * distance - size,
                                                width: size * 2, height: size * 2))
            }
        }
        endpointParticles.fillColor = color.withAlphaComponent(0.6 * (1 - progress)).cgColor
        endpointParticles.path = particles
        return true
    }

    /// Reads `lastEndpoint` before the caller's deferred update replaces it.
    private func updateSpotEndpointEffect(sample: RealtimeChartSample?, point: RealtimeChartPoint?,
                                          color: UIColor, time: Double, enabled: Bool) -> Bool {
        guard enabled, let sample, let point else {
            haloOrigin = nil; burstStarted = nil
            endpointHalo.path = nil; endpointParticles.path = nil
            return false
        }
        let center = CGPoint(x: point.x, y: point.y)
        let origin = haloOrigin ?? time
        haloOrigin = origin
        if let halo = SpotChartEndpointEffect.halo(at: SpotChartEndpointEffect.pulsePhase(time: time, origin: origin)) {
            endpointHalo.strokeColor = nil
            endpointHalo.lineWidth = 0
            endpointHalo.fillColor = color.withAlphaComponent(halo.alpha).cgColor
            endpointHalo.path = CGPath(ellipseIn: CGRect(x: center.x - halo.radius, y: center.y - halo.radius,
                                                         width: halo.radius * 2, height: halo.radius * 2), transform: nil)
        } else { endpointHalo.path = nil }
        if let lastEndpoint, sample.timestamp > lastEndpoint.timestamp,
           time - (burstStarted ?? -.infinity) >= SpotChartEndpointEffect.burstCooldown,
           SpotChartEndpointEffect.triggersBurst(previous: lastEndpoint.value, latest: sample.value) {
            burstStarted = time; burstSeed &+= 1
            burstDirection = SpotChartEndpointEffect.direction(previous: lastEndpoint.value, latest: sample.value)
        }
        if let started = burstStarted,
           let burst = SpotChartEndpointEffect.particles(center: center, elapsed: time - started,
                                                         seed: burstSeed, direction: burstDirection) {
            endpointParticles.fillColor = color.withAlphaComponent(burst.alpha).cgColor
            endpointParticles.path = burst.path
        } else { endpointParticles.path = nil }
        // The halo cycles continuously, so the driver keeps supplying frames.
        return true
    }
}

/// Converts supplied vertices to path commands. Cubic control points never enter the data series.
/// The causal slope limiter uses recovered dx/3 geometry without claiming the unknown
/// original tangent helper. Causal slopes keep committed segments stable during appends.
private enum ChartNativePath {
    static func append(to path: CGMutablePath, points: [RealtimeChartPoint], from: Int,
                       style: RealtimeChartLineStyle) {
        guard !points.isEmpty else { return }
        if from == 0 { path.move(to: cg(points[0])) }
        for index in max(1, from)..<points.count {
            let a = points[index - 1], b = points[index]
            if b.startsNewSegment { path.move(to: cg(b)); continue }
            if a.x == b.x && a.y == b.y { continue }
            let dx = b.x - a.x
            switch style {
            case .stepEnd:
                path.addLine(to: CGPoint(x: b.x, y: a.y)); path.addLine(to: cg(b))
            case .roundedStepEnd:
                let radius = min(3, max(0, dx) * 0.25, abs(b.y - a.y) * 0.25)
                let direction = b.y >= a.y ? 1.0 : -1.0
                path.addLine(to: CGPoint(x: b.x - radius, y: a.y))
                path.addQuadCurve(to: CGPoint(x: b.x, y: a.y + direction * radius),
                                  control: CGPoint(x: b.x, y: a.y))
                path.addLine(to: cg(b))
            case .linear:
                path.addLine(to: cg(b))
            case .spotPriceSpline:
                if let (c1, c2) = SpotPriceSpline.controls(in: points, endingAt: index) {
                    path.addCurve(to: cg(b), control1: cg(c1), control2: cg(c2))
                } else {
                    path.addLine(to: cg(b))
                }
            case .smooth:
                guard dx >= 2 else { path.addLine(to: cg(b)); continue }
                let slope = (b.y - a.y) / dx
                let previous = index > 1 && !a.startsNewSegment ? secant(points[index - 2], a) : slope
                let before = index > 2 && !points[index - 2].startsNewSegment ? secant(points[index - 3], points[index - 2]) : previous
                let m0 = limited(harmonic(before, previous), against: slope)
                let m1 = limited(harmonic(previous, slope), against: slope)
                path.addCurve(to: cg(b), control1: CGPoint(x: a.x + dx / 3, y: a.y + m0 * dx / 3),
                              control2: CGPoint(x: b.x - dx / 3, y: b.y - m1 * dx / 3))
            }
        }
    }
    static func make(_ points: [RealtimeChartPoint], style: RealtimeChartLineStyle) -> CGMutablePath {
        let path = CGMutablePath(); append(to: path, points: points, from: 0, style: style); return path
    }
    static func area(_ points: [RealtimeChartPoint], style: RealtimeChartLineStyle, bottom: Double) -> CGMutablePath {
        let result = CGMutablePath()
        var segment: [RealtimeChartPoint] = []
        func flush() {
            guard let first = segment.first, let last = segment.last else { return }
            let path = make(segment, style: style)
            path.addLine(to: CGPoint(x: last.x, y: bottom)); path.addLine(to: CGPoint(x: first.x, y: bottom)); path.closeSubpath()
            result.addPath(path); segment.removeAll(keepingCapacity: true)
        }
        for point in points { if point.startsNewSegment { flush() }; segment.append(point) }
        flush(); return result
    }
    private static func cg(_ point: RealtimeChartPoint) -> CGPoint { .init(x: point.x, y: point.y) }
    private static func secant(_ a: RealtimeChartPoint, _ b: RealtimeChartPoint) -> Double { (b.y - a.y) / max(0.000001, b.x - a.x) }
    private static func harmonic(_ a: Double, _ b: Double) -> Double { a * b <= 0 ? 0 : 2 * a * b / (a + b) }
    private static func limited(_ value: Double, against slope: Double) -> Double {
        value * slope <= 0 ? 0 : (slope < 0 ? -1 : 1) * min(abs(value), 3 * abs(slope))
    }
}

private final class RealtimeChartRenderView: UIView, UIGestureRecognizerDelegate, NativePageGesturePriority {
    private let model: RealtimeLineChartModel
    private var series: [RealtimeChartSeries] = []
    private var configuration: RealtimeChartConfiguration
    private var contextID = ""
    private var intro = RealtimeChartIntroState()
    private var renderedUpdateRevision: UInt64?
    private var outgoingPaths: [String: CGPath] = [:]
    private var sourceTime: TimeInterval = 0
    private var sourceTimeReceipt: Double = 0
    private var suppliedActive = false
    private var recordedActive = false
    private var scrollObservations: [NSKeyValueObservation] = []
    private var reduced = false
    private var colors: [String: Color] = [:]
    private var axisFormatter: (Double, Int) -> String = { value, precision in String(format: "%.*f", precision, value) }
    private var tooltipFormatter: (Double) -> String = { String($0) }
    private var inspectionNumberFormat: GlyphNumberFormat?
    private var inspectionHosts: [String: UIHostingController<ChartInspectionNumber>] = [:]
    private var detailInspectionHosts: [String: UIHostingController<ChartDetailInspectionBadge>] = [:]
    private var callback: ((RealtimeChartInspection?) -> Void)?
    private var link: UIUpdateLink?
    private var driverMode: RealtimeChartDriverMode = .stopped
    private var lastFrameTime: Double?
    private var plotRect = CGRect.zero
    private let plot = CALayer()
    /// Holds the per-tick rules so the rolling spot chart can fade them in from the leading edge.
    private let gridContainer = CALayer()
    private let gridFade = CAGradientLayer()
    private let baseline = CAShapeLayer()
    private let crosshair = CAShapeLayer()
    private var caches: [String: ChartLayerCache] = [:]
    private var labels: [String: UILabel] = [:]
    private var axisGridLayers: [Double: CAShapeLayer] = [:]
    private var axisTicks: [Double: (tick: RealtimeChartTick, entered: Double, exited: Double?)] = [:]
    private var axisLabelsAnimating = false
    private let timeFormatter = DateFormatter()
    private var locale = Locale.autoupdatingCurrent
    private let timeLabelContainer = UIView()
    private let timeSeparator = CAShapeLayer()
    private let axisFont = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private let endpointFont = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
    private var observers: [NSObjectProtocol] = []
    private let gestureLease = RealtimeChartGestureLease()
    private var lastInspection: RealtimeChartInspection?
    private var playsInspectionHaptics = false
    private var scrubSelectionFeedback: ChartScrubSelectionFeedback?
    private var isTornDown = false
    private var needsPainting = true
    private var isUpdating = false
    private var isPreview: Bool { RealtimeChartRenderPolicy.isEventDrivenPreview(configuration) }
    private var isMarketDetail: Bool { configuration.presentation == .marketDetail }
    private var renderedLineStyle: RealtimeChartLineStyle { isMarketDetail ? .stepEnd : configuration.lineStyle }
    private lazy var scrub = ChartScrubRecognizer(target: self, action: #selector(scrubChanged(_:)))

    init(configuration: RealtimeChartConfiguration) {
        self.configuration = configuration; model = .init(configuration: configuration)
        super.init(frame: .zero)
        backgroundColor = .clear
        timeLabelContainer.clipsToBounds = true
        timeLabelContainer.isUserInteractionEnabled = false
        addSubview(timeLabelContainer)
        timeSeparator.fillColor = nil; timeSeparator.lineWidth = 0.5
        clipsToBounds = true
        plot.masksToBounds = true; layer.addSublayer(plot)
        gridContainer.anchorPoint = .zero; gridContainer.position = .zero; plot.addSublayer(gridContainer)
        gridFade.startPoint = CGPoint(x: 0, y: 0.5); gridFade.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(timeSeparator)
        for item in [baseline, crosshair] { item.fillColor = nil; item.lineWidth = 1; plot.addSublayer(item) }
        baseline.lineDashPattern = [4, 4]
        scrub.delegate = self
        scrub.onReset = { [weak self] in self?.finishInspection(cancelled: true) }
        addGestureRecognizer(scrub)
        isAccessibilityElement = true; accessibilityLabel = "Chart"; accessibilityTraits = [.adjustable]
        for notification in [UIApplication.willResignActiveNotification, UIApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateLifecycle() }
            })
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }

    private var effectiveActive: Bool {
        guard suppliedActive, !isTornDown, UIApplication.shared.applicationState == .active,
              let window, !window.isHidden, window.alpha > 0.01 else { return false }
        var visible = convert(bounds, to: window).intersection(window.bounds)
        var ancestor: UIView? = self
        while let view = ancestor {
            if view.isHidden || view.alpha <= 0.01 { return false }
            if view.clipsToBounds { visible = visible.intersection(view.convert(view.bounds, to: window)) }
            ancestor = view.superview
        }
        return !visible.isNull && visible.width > 0 && visible.height > 0
    }
    private var now: Double { CACurrentMediaTime() }
    private var anchoredTime: Double { sourceTime + (configuration.isLive ? max(0, now - sourceTimeReceipt) : 0) }

    func update(series: [RealtimeChartSeries], configuration: RealtimeChartConfiguration, contextID: String,
                time: TimeInterval, isActive: Bool, reduceMotion: Bool, colors: [String: Color], identifier: String?,
                axisFormatter: @escaping (Double, Int) -> String, tooltipFormatter: @escaping (Double) -> String,
                inspectionNumberFormat: GlyphNumberFormat?, playsInspectionHaptics: Bool,
                locale: Locale,
                callback: @escaping (RealtimeChartInspection?) -> Void) {
        isUpdating = true
        defer { isUpdating = false }
        let unchangedPreview = isPreview && RealtimeChartRenderPolicy.isEventDrivenPreview(configuration)
            && self.series == series && self.configuration == configuration && self.contextID == contextID
            && sourceTime == time && reduced == reduceMotion && self.colors == colors && self.locale == locale
        if let update = configuration.dataUpdateAnimation, update.revision != renderedUpdateRevision,
           update.duration > 0, isActive, recordedActive, !reduceMotion, !caches.isEmpty {
            outgoingPaths = caches.mapValues { $0.visiblePath() }
        } else if self.contextID != contextID || !isActive || reduceMotion {
            outgoingPaths.removeAll()
        }
        if self.contextID != contextID {
            finishInspection(cancelled: true); scrub.cancelTracking()
            for cache in caches.values { cache.remove() }; caches.removeAll(); lastFrameTime = nil
            for label in labels.values { label.removeFromSuperview() }; labels.removeAll()
            for host in inspectionHosts.values { host.view.removeFromSuperview() }; inspectionHosts.removeAll()
            for host in detailInspectionHosts.values { host.view.removeFromSuperview() }; detailInspectionHosts.removeAll()
            for shape in axisGridLayers.values { shape.removeFromSuperlayer() }; axisGridLayers.removeAll()
            axisTicks.removeAll()
        }
        if !self.configuration.window.preservesInspection(with: configuration.window) || self.configuration.axis != configuration.axis
            || self.configuration.presentation != configuration.presentation || !configuration.allowsInspection {
            finishInspection(cancelled: true); scrub.cancelTracking()
        }
        if self.contextID != contextID || sourceTime != time { sourceTimeReceipt = now }
        self.series = series; self.configuration = configuration; self.contextID = contextID; sourceTime = time
        suppliedActive = isActive; reduced = reduceMotion; self.colors = colors
        self.axisFormatter = axisFormatter; self.tooltipFormatter = tooltipFormatter; self.callback = callback
        self.inspectionNumberFormat = inspectionNumberFormat
        self.playsInspectionHaptics = playsInspectionHaptics
        if !playsInspectionHaptics { scrubSelectionFeedback = nil }
        if self.locale != locale {
            self.locale = locale
            timeFormatter.locale = locale
            for key in labels.keys.filter({ $0.hasPrefix("time.tick:") }) {
                labels.removeValue(forKey: key)?.removeFromSuperview()
            }
        }
        accessibilityIdentifier = identifier; scrub.isEnabled = configuration.allowsInspection && isActive
        if unchangedPreview {
            // Parent/search/scroll environment changes need no preview projection,
            // text measurement or forced path rebuild when this instrument is unchanged.
            updateLifecycle()
            return
        }
        let wasActive = recordedActive
        recordedActive = effectiveActive
        model.update(series: series, configuration: configuration, contextID: contextID, time: time,
                     monotonicTime: now, isActive: recordedActive, reduceMotion: reduceMotion)
        if model.inspection == nil && lastInspection != nil { finishInspection(cancelled: true) }
        if !recordedActive {
            if wasActive { for cache in caches.values { cache.finishLineAnimations() } }
            finishInspection(cancelled: true); setDriver(.stopped)
        }
        needsPainting = true
        setNeedsLayout()
        if recordedActive {
            layoutIfNeeded()
            if needsPainting { render(force: true) }
        }
    }

    override func didMoveToWindow() { super.didMoveToWindow(); observeScrollVisibility(); updateLifecycle() }
    override func didMoveToSuperview() { super.didMoveToSuperview(); observeScrollVisibility() }

    private func observeScrollVisibility() {
        scrollObservations.removeAll()
        guard window != nil else { return }
        var ancestor = superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                scrollObservations.append(scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.updateLifecycle() }
                })
            }
            ancestor = current.superview
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        guard effectiveActive else { needsPainting = true; return }
        let next: CGRect
        if isMarketDetail {
            let top = min(CGFloat(24), max(0, bounds.height - 1))
            next = CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
        } else if isPreview {
            // No preliminary frame/ticks/formatter/gutter allocation for a bare preview.
            next = CGRect(origin: .zero, size: bounds.size)
        } else {
            let preliminary = model.frame(at: now)
            let font = axisFont
            var texts = configuration.showsAxes ? preliminary.ticks.map { axisFormatter($0.value, $0.precision) } : []
            if configuration.showsEndpointLabels {
                texts.append(contentsOf: preliminary.series.compactMap { item in
                    item.rawLatest.map { (series.count > 1 ? item.name + " " : "") + tooltipFormatter($0.value) }
                })
            }
            let rollingSpot = configuration.axis == .spotPriceUSD && configuration.spotTargetAtPlotEdge
            if configuration.showsAxes, !rollingSpot, let value = configuration.baseline, value.isFinite {
                texts.append(tooltipFormatter(value))
            }
            var measured = texts.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            if configuration.presentation == .perpetualLive && configuration.showsEndpointLabels {
                let capsuleWidth = preliminary.series.compactMap { item -> CGFloat? in
                    guard let sample = item.rawLatest else { return nil }
                    let text = (series.count > 1 ? item.name + " " : "") + tooltipFormatter(sample.value)
                    return (text as NSString).size(withAttributes: [.font: endpointFont]).width + 8
                }.max() ?? 0
                measured = max(measured, capsuleWidth)
            }
            // Complete inline labels must fit; readout/data table retain the full values.
            var gutter = configuration.plotWidthFraction.map { bounds.width * CGFloat(1 - $0) }
                ?? (texts.isEmpty ? CGFloat(0) : min(max(0, bounds.width * 0.45), measured + 10))
            if configuration.presentation == .perpetualLive {
                gutter = min(max(gutter, measured + 10), max(0, bounds.width - 1))
            }
            let bottom = configuration.showsTimeLabels ? CGFloat(20) : 0
            next = CGRect(x: 0, y: 0, width: max(1, bounds.width - gutter), height: max(1, bounds.height - bottom))
        }
        if next != plotRect {
            if lastInspection != nil { finishInspection(cancelled: true); scrub.cancelTracking() }
            plotRect = next; model.layout(width: Double(next.width), height: Double(next.height))
            needsPainting = true
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        plot.frame = plotRect
        CATransaction.commit()
        if needsPainting { render(force: true) }
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        needsPainting = true; setNeedsLayout()
        if effectiveActive { layoutIfNeeded(); if needsPainting { render(force: true) } }
    }

    private func updateLifecycle() {
        if refreshVisibility() && recordedActive {
            needsPainting = true
            setNeedsLayout(); layoutIfNeeded()
            // Returning from offscreen paints the latest pending projection exactly once.
            if needsPainting { render(force: true) }
        }
    }

    @discardableResult private func refreshVisibility() -> Bool {
        guard !isTornDown else { return false }
        let active = effectiveActive
        guard active != recordedActive else { return false }
        recordedActive = active
        if !active {
            finishInspection(cancelled: true); scrub.cancelTracking(); model.pause(at: now)
            for cache in caches.values {
                cache.resetEndpointEffect()
                cache.finishLineAnimations()
            }
            link?.isEnabled = false; driverMode = .stopped
        }
        model.update(series: series, configuration: configuration, contextID: contextID, time: anchoredTime,
                     monotonicTime: now, isActive: active, reduceMotion: reduced)
        lastFrameTime = nil
        return true
    }

    private func setDriver(_ mode: RealtimeChartDriverMode) {
        let mode = effectiveActive && !reduced && !isPreview ? mode : .stopped
        if mode == .stopped { link?.isEnabled = false; driverMode = .stopped; return }
        if link == nil {
            link = UIUpdateLink(view: self, actionHandler: { [weak self] _, info in self?.render(at: info.modelTime) })
            link?.requiresContinuousUpdates = true
        }
        if driverMode != mode {
            switch mode {
            case .transition: link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            case .active: link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
            case .resting: link?.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 10)
            case .stopped: break
            }
        }
        driverMode = mode; link?.isEnabled = true
    }

    private func render(at time: Double? = nil, force: Bool = false) {
        guard !isTornDown else { return }
        refreshVisibility()
        guard RealtimeChartRenderPolicy.shouldPaint(force: force, visible: recordedActive,
                                                     hasLayout: plotRect.width > 0 && plotRect.height > 0) else {
            if force { needsPainting = true }
            setDriver(.stopped)
            return
        }
        let timestamp = time ?? now
        let interval: Double = driverMode == .resting ? 0.1 : 1 / 60
        if !force, driverMode != .transition, let previous = lastFrameTime, timestamp - previous < interval - 0.004 { return }
        lastFrameTime = timestamp
        let frame = model.frame(at: timestamp)
        intro.updateReplayRevision(configuration.introReplayRevision)
        var introSeries = Set<String>()
        if configuration.playsIntroAnimation && !intro.hasPlayedIntro {
            introSeries = Set(frame.series.filter(\.hasDrawableStroke).map(\.id))
        }
        let startIntro = intro.beginIfEligible(enabled: configuration.playsIntroAnimation,
            hasBounds: bounds.width > 0 && bounds.height > 0, hasPreparedPath: !introSeries.isEmpty,
            reduceMotion: reduced)
        let update = configuration.dataUpdateAnimation
        let startUpdate = update != nil && update?.revision != renderedUpdateRevision
        renderedUpdateRevision = update?.revision
        defer { outgoingPaths.removeAll(keepingCapacity: true) }
        let showsArea = configuration.showsArea && !isMarketDetail
        needsPainting = false
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let ink = ui(DSColor.textPrimary), muted = ui(DSColor.textSecondary), surface = ui(DSColor.background)
        let rollingSpot = configuration.axis == .spotPriceUSD && configuration.spotTargetAtPlotEdge
        baseline.strokeColor = muted.cgColor
        baseline.lineCap = rollingSpot ? .round : .butt
        crosshair.strokeColor = isMarketDetail ? UIColor.systemGray3.cgColor
            : ui(configuration.presentation == .probabilityHistory ? Color(white: 0.35) : DSColor.textSecondary).cgColor
        crosshair.lineDashPattern = isMarketDetail ? [4, 5] : nil
        let visibleIDs = Set(frame.series.map(\.id))
        var endpointEffectsRunning = false
        for id in Array(caches.keys) where !visibleIDs.contains(id) { caches.removeValue(forKey: id)?.remove() }
        for item in frame.series {
            let cache = caches[item.id] ?? ChartLayerCache(in: plot,
                endpointParent: configuration.showsEndpointEffects || isMarketDetail ? layer : plot)
            caches[item.id] = cache
            let fadeFraction = (isMarketDetail || rollingSpot) ? frame.inspection.map {
                ($0.timestamp - frame.mapping.time.lower) / frame.mapping.time.span
            } : nil
            cache.updateInspectionFade(fraction: fadeFraction, size: plotRect.size,
                                       leadingFade: rollingSpot ? SpotChartGuideStyle.traceFadeWidth : nil)
            cache.endpointContainer.position = configuration.showsEndpointEffects || isMarketDetail ? plotRect.origin : .zero
            let color = ui(colors[item.id] ?? DSColor.chartPrimary)
            for shape in [cache.body, cache.head] {
                shape.strokeColor = color.cgColor; shape.lineWidth = configuration.lineWidth
                shape.lineJoin = isMarketDetail ? .miter : .round
            }
            cache.inspectionMarker.fillColor = color.cgColor
            cache.inspectionMarker.strokeColor = surface.cgColor; cache.inspectionMarker.lineWidth = 2
            cache.inspectionMarker.path = nil
            cache.marker.fillColor = color.cgColor; cache.marker.strokeColor = surface.cgColor; cache.marker.lineWidth = 2
            if rollingSpot {
                // The reference dot is a solid, deeper orange than the soft trace and has no ring.
                cache.marker.fillColor = ui(DSColor.cryptoPriceEndpoint).cgColor
                cache.marker.strokeColor = nil; cache.marker.lineWidth = 0
            }
            if cache.version != item.bodyVersion {
                if item.bodyUpdate == .fold,
                   cache.version == item.bodyBaseVersion, cache.reference == item.bodyReference {
                    ChartNativePath.append(to: cache.path, points: item.body, from: item.appendFromIndex, style: renderedLineStyle)
                } else if item.bodyUpdate == .bake, cache.version == item.bodyBaseVersion, let reference = cache.reference {
                    var transform = cg(item.bodyReference.transform(from: reference))
                    cache.path = (cache.path.copy(using: &transform)?.mutableCopy()) ?? ChartNativePath.make(item.body, style: renderedLineStyle)
                } else { cache.path = ChartNativePath.make(item.body, style: renderedLineStyle) }
                cache.body.path = cache.path; cache.version = item.bodyVersion; cache.reference = item.bodyReference
            }
            if showsArea, cache.areaVersion != item.bodyVersion || cache.areaIsPreview != isPreview {
                let area = ChartNativePath.area(item.body, style: configuration.lineStyle,
                                                bottom: max(1, item.bodyReference.height) * 1024)
                if isPreview || configuration.presentation == .perpetualLive { cache.previewAreaMask.path = area }
                else { cache.bodyArea.path = area }
                cache.areaVersion = item.bodyVersion; cache.areaIsPreview = isPreview
            }
            let gradientArea = isPreview || configuration.presentation == .perpetualLive
            let transform = cg(item.bodyTransform)
            cache.body.setAffineTransform(transform); cache.bodyArea.setAffineTransform(transform)
            cache.head.path = isPreview ? nil : ChartNativePath.make(item.head, style: renderedLineStyle)
            if reduced || !configuration.playsIntroAnimation || startUpdate {
                cache.finishIntro()
            }
            if startIntro && introSeries.contains(item.id) {
                cache.startIntro()
            } else {
                cache.updateIntroPath()
                if let update, startUpdate, !startIntro, !reduced, item.hasDrawableStroke,
                   let previous = outgoingPaths[item.id] {
                    cache.animateCommit(from: previous, duration: update.duration)
                }
            }
            if reduced { cache.finishLineAnimations() }
            cache.bodyArea.isHidden = !showsArea || gradientArea
            cache.headArea.isHidden = !showsArea || isPreview
            cache.previewArea.isHidden = !showsArea || !gradientArea
            if gradientArea && showsArea {
                cache.previewArea.frame = CGRect(origin: .zero, size: plotRect.size)
                cache.previewAreaMask.bounds = CGRect(origin: .zero, size: plotRect.size)
                cache.previewAreaMask.setAffineTransform(transform)
                cache.previewArea.colors = [color.withAlphaComponent(configuration.presentation == .perpetualLive ? (traitCollection.userInterfaceStyle == .dark ? 0.30 : 0.18) : 0.14).cgColor, color.withAlphaComponent(0).cgColor]
                cache.previewArea.locations = [0, 1]
                if !isPreview {
                    cache.headArea.fillColor = color.withAlphaComponent(0.14).cgColor
                    cache.headArea.path = ChartNativePath.area(item.head, style: configuration.lineStyle, bottom: Double(plotRect.height) * 1024)
                }
            } else {
                cache.bodyArea.fillColor = color.withAlphaComponent(0.10).cgColor
                cache.headArea.fillColor = color.withAlphaComponent(0.10).cgColor
                if showsArea { cache.headArea.path = ChartNativePath.area(item.head, style: configuration.lineStyle, bottom: Double(plotRect.height) * 1024) }
            }
            if isPreview {
                cache.marker.isHidden = true; cache.marker.path = nil
            } else {
                let point = item.head.last ?? item.visualTail.map(frame.mapping.project) ?? item.rawLatest.map(frame.mapping.project)
                let radius = rollingSpot ? SpotChartGuideStyle.endpointDiameter / 2 : 4
                cache.marker.path = point.map { CGPath(ellipseIn: CGRect(x: $0.x - radius, y: $0.y - radius,
                                                                         width: radius * 2, height: radius * 2), transform: nil) }
                cache.marker.isHidden = isMarketDetail ? false
                    : !configuration.showsEndpointLabels && !configuration.showsAxes
                cache.marker.opacity = isMarketDetail && frame.inspection.map({
                    (item.rawLatest?.timestamp ?? -.infinity) > $0.timestamp
                }) == true ? 0.18 : 1
                if let inspection = frame.inspection {
                    if let selected = inspection.values.first(where: { $0.id == item.id })?.sample {
                        var point = frame.mapping.project(selected)
                        if isMarketDetail {
                            point.x = frame.mapping.width * (inspection.timestamp - frame.mapping.time.lower) / frame.mapping.time.span
                        }
                        cache.inspectionMarker.path = CGPath(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8), transform: nil)
                        if configuration.presentation != .probabilityHistory && !isMarketDetail { cache.marker.isHidden = true }
                    } else if configuration.presentation != .probabilityHistory && !isMarketDetail { cache.marker.isHidden = true }
                }
            }
            let endpoint = item.head.last ?? item.visualTail.map(frame.mapping.project) ?? item.rawLatest.map(frame.mapping.project)
            cache.currentLine.path = nil
            if configuration.presentation == .perpetualLive, let endpoint {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: endpoint.y)); path.addLine(to: CGPoint(x: plotRect.width, y: endpoint.y))
                cache.currentLine.path = path; cache.currentLine.fillColor = nil
                cache.currentLine.strokeColor = color.withAlphaComponent(0.7).cgColor
                cache.currentLine.lineWidth = 1; cache.currentLine.lineDashPattern = [3, 4]
            }
            endpointEffectsRunning = cache.updateEndpointEffect(sample: item.rawLatest, point: endpoint,
                color: rollingSpot ? ui(DSColor.cryptoPriceEndpoint) : color,
                time: timestamp, enabled: configuration.showsEndpointEffects && !isMarketDetail && configuration.isLive && !reduced
                    && frame.driverMode != .stopped && !frame.isStale && frame.inspection == nil,
                periodic: configuration.presentation == .perpetualLive, spot: rollingSpot) || endpointEffectsRunning
        }

        // Keep inspection and baseline above data without rebuilding historical layers.
        reorderLayers(for: frame.series)
        renderLabels(frame, ink: ink, muted: muted, at: timestamp)
        if rollingSpot, frame.inspection == nil {
            for item in frame.series {
                if let cache = caches[item.id] { layer.addSublayer(cache.endpointContainer) }
            }
        }
        let accessibleRows: [RealtimeChartInspectionValue] = frame.inspection?.values ?? frame.series.map {
            .init(id: $0.id, name: $0.name, sample: $0.rawLatest)
        }
        accessibilityValue = accessibleRows.map { row in
            let value = row.sample.map { tooltipFormatter($0.value) } ?? "Unavailable"
            return row.name + " " + value
        }.joined(separator: ", ")
        CATransaction.commit()
        let labelsMoving = axisLabelsAnimating && configuration.isLive && !frame.isStale && !reduced
        let scrollingContinuously = configuration.continuousLiveUpdates && frame.driverMode == .resting
        setDriver(RealtimeChartRenderPolicy.driverMode(for: frame.driverMode,
            needsAdditionalFrames: endpointEffectsRunning || labelsMoving || scrollingContinuously))
    }

    private func reorderLayers(for series: [RealtimeChartSeriesProjection]) {
        let endpointInRoot = configuration.showsEndpointEffects || isMarketDetail
        plot.insertSublayer(gridContainer, at: 0)
        for item in series {
            guard let cache = caches[item.id] else { continue }
            plot.addSublayer(cache.traceContainer)
        }
        plot.addSublayer(baseline)
        for item in series {
            guard let cache = caches[item.id] else { continue }
            if endpointInRoot {
                layer.addSublayer(cache.endpointContainer)
            } else {
                plot.addSublayer(cache.endpointContainer)
            }
        }
        plot.addSublayer(crosshair)
    }

    private func renderLabels(_ frame: RealtimeChartFrame, ink: UIColor, muted: UIColor, at time: Double) {
        var used = Set<String>()
        var usedGridValues = Set<Double>()
        axisLabelsAnimating = false
        if !isMarketDetail {
            for host in detailInspectionHosts.values {
                host.view.isHidden = true
                host.view.layer.removeAllAnimations()
            }
        }
        defer {
            for key in Array(labels.keys) where !used.contains(key) {
                labels.removeValue(forKey: key)?.removeFromSuperview()
            }
            for value in Array(axisGridLayers.keys) where !usedGridValues.contains(value) {
                axisGridLayers.removeValue(forKey: value)?.removeFromSuperlayer()
            }
        }
        if isMarketDetail {
            renderMarketDetailInspection(frame, muted: muted, used: &used)
            return
        }
        if isPreview {
            crosshair.path = nil
            if let y = frame.mapping.baselineY(for: configuration) {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: plotRect.width, y: y))
                baseline.path = path
            } else { baseline.path = nil }
            return
        }
        let basePath = CGMutablePath(), crossPath = CGMutablePath()
        var occupied: [CGRect] = []
        let font = axisFont
        let rollingSpot = configuration.axis == .spotPriceUSD && configuration.spotTargetAtPlotEdge
        baseline.lineWidth = rollingSpot ? SpotChartGuideStyle.targetLineWidth : 1
        baseline.lineCap = rollingSpot ? .round : .butt
        baseline.lineDashPattern = rollingSpot ? SpotChartGuideStyle.targetDash : [4, 4]
        if rollingSpot { baseline.strokeColor = ui(DSColor.cryptoChartTarget).cgColor }
        gridContainer.frame = CGRect(origin: .zero, size: plotRect.size)
        if rollingSpot, plotRect.width > 0 {
            let clearStop = min(0.6, max(0, Double(SpotChartGuideStyle.gridFadeClearWidth / plotRect.width)))
            let fullStop = min(1, max(clearStop + 0.05, Double(SpotChartGuideStyle.gridFadeFullWidth / plotRect.width)))
            gridFade.frame = gridContainer.bounds
            gridFade.colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.cgColor]
            gridFade.locations = [NSNumber(value: clearStop), NSNumber(value: fullStop)]
            gridContainer.mask = gridFade
        } else { gridContainer.mask = nil }
        func label(_ text: String, key: String, y: Double, color: UIColor,
                   allowWrap: Bool = false, opacity: Double = 1) -> Bool {
            let width = max(0, bounds.width - plotRect.maxX - 6)
            guard width > 0 else { return false }
            let capsule = configuration.presentation == .perpetualLive && key.hasPrefix("endpoint:")
            let spotTick = rollingSpot && key.hasPrefix("tick:")
            let labelFont = capsule ? endpointFont : (spotTick ? SpotChartGuideStyle.tickFont : font)
            let padding: CGFloat = capsule ? 4 : 0
            let natural = (text as NSString).size(withAttributes: [.font: labelFont])
            guard allowWrap || natural.width + padding * 2 <= width else { return false }
            let item = labels[key] ?? UILabel()
            item.font = labelFont; item.textColor = color; item.text = text; item.alpha = CGFloat(opacity)
            item.numberOfLines = allowWrap ? 0 : 1
            let contentSize = item.sizeThatFits(CGSize(width: max(0, width - padding * 2), height: plotRect.height))
            let size = CGSize(width: contentSize.width + padding * 2, height: contentSize.height + padding * 2)
            let naturalTop = CGFloat(y) - size.height / 2
            let top = spotTick ? naturalTop
                : min(max(0, naturalTop), max(0, plotRect.height - size.height))
            // Spot ticks share a trailing edge, so narrower digits keep the column aligned.
            let x = spotTick ? max(plotRect.maxX + 6, bounds.width - SpotChartGuideStyle.tickTrailingInset - size.width)
                : plotRect.maxX + 6
            let rect = CGRect(x: x, y: top,
                              width: min(width, size.width), height: size.height)
            guard rect.height <= plotRect.height, !occupied.contains(where: { $0.insetBy(dx: 0, dy: -3).intersects(rect) }) else { return false }
            item.frame = rect; item.isAccessibilityElement = false
            if labels[key] == nil { addSubview(item); labels[key] = item }
            used.insert(key); occupied.append(rect)
            return true
        }
        func renderSpotTargetLabel(at y: Double, chevronDirectionAbove: Bool?) {
            let key = "spot.target.direction"
            let item = labels[key] ?? UILabel()
            let rawTitle = configuration.baselineLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (rawTitle.isEmpty ? "TARGET" : rawTitle).uppercased()
            let text = NSMutableAttributedString(
                string: chevronDirectionAbove == nil ? title : title + " ",
                attributes: [
                    .font: SpotChartGuideStyle.targetFont,
                    .foregroundColor: ui(DSColor.cryptoChartTargetLabel)
                ]
            )
            if let above = chevronDirectionAbove,
               let chevron = UIImage(systemName: above ? "chevron.up.2" : "chevron.down.2",
                                     withConfiguration: SpotChartGuideStyle.targetChevron)?
                .withTintColor(ui(DSColor.cryptoChartTargetChevron), renderingMode: .alwaysOriginal) {
                let attachment = NSTextAttachment(image: chevron)
                // Centre the glyph on the capital height rather than resting it on the baseline.
                let capHeight = SpotChartGuideStyle.targetFont.capHeight
                attachment.bounds = CGRect(x: 0, y: (capHeight - chevron.size.height) / 2,
                                           width: chevron.size.width, height: chevron.size.height)
                text.append(NSAttributedString(attachment: attachment))
            }
            item.attributedText = text
            item.isAccessibilityElement = false
            item.sizeToFit()
            let offset = Double(SpotChartGuideStyle.targetLabelOffset)
            let centerY: Double
            if let above = chevronDirectionAbove {
                centerY = above ? y + offset : y - offset
            } else {
                let halfHeight = Double(item.bounds.height) / 2
                centerY = y + offset + halfHeight <= Double(plotRect.height) ? y + offset : max(halfHeight, y - offset)
            }
            item.center = CGPoint(x: plotRect.midX, y: plotRect.minY + CGFloat(centerY))
            if labels[key] == nil { addSubview(item); labels[key] = item }
            used.insert(key)
        }
        if rollingSpot {
            if let value = configuration.baseline, value.isFinite, !frame.series.allSatisfy({ $0.rawLatest == nil }) {
                if let y = frame.mapping.baselineY(for: configuration) {
                    basePath.move(to: CGPoint(x: 0, y: y))
                    basePath.addLine(to: CGPoint(x: plotRect.width, y: y))
                    renderSpotTargetLabel(at: y, chevronDirectionAbove: nil)
                } else {
                    let above = value > frame.mapping.axis.upper
                    let inset = Double(min(SpotChartGuideStyle.targetInset, plotRect.height / 4))
                    let y = above ? inset : Double(plotRect.height) - inset
                    basePath.move(to: CGPoint(x: 0, y: y))
                    basePath.addLine(to: CGPoint(x: plotRect.width, y: y))
                    renderSpotTargetLabel(at: y, chevronDirectionAbove: above)
                }
            }
        } else if let value = configuration.baseline, let y = frame.mapping.baselineY(for: configuration) {
            basePath.move(to: CGPoint(x: 0, y: y)); basePath.addLine(to: CGPoint(x: plotRect.width, y: y))
            if configuration.showsAxes { _ = label(tooltipFormatter(value), key: "baseline", y: y, color: ink, allowWrap: true) }
        }
        if configuration.showsEndpointLabels && frame.series.count <= 4 {
            for item in frame.series {
                guard let raw = item.rawLatest else { continue }
                let y = frame.mapping.project(item.visualTail ?? raw).y
                let text = (frame.series.count > 1 ? item.name + " " : "") + tooltipFormatter(raw.value)
                _ = label(text, key: "endpoint:\(item.id)", y: y, color: configuration.presentation == .perpetualLive ? .white : ink)
                if let itemLabel = labels["endpoint:\(item.id)"], configuration.presentation == .perpetualLive {
                    itemLabel.backgroundColor = ui(colors[item.id] ?? DSColor.chartPrimary)
                    itemLabel.layer.cornerRadius = 6; itemLabel.clipsToBounds = true
                    itemLabel.textAlignment = .center
                }
            }
        }
        if configuration.showsAxes {
            let fadeDuration = configuration.presentation == .perpetualLive ? 0.15 : 0.18
            let values = Set(frame.ticks.map(\.value))
            let firstTicks = axisTicks.isEmpty
            let fadesChangedTicks = !rollingSpot || configuration.spotPriceAxis.tracksVisibleExtrema
            let fading = fadesChangedTicks && configuration.isLive && !reduced && frame.inspection == nil && frame.driverMode != .stopped
            for value in Array(axisTicks.keys) where !values.contains(value) {
                if fading {
                    if axisTicks[value]?.exited == nil { axisTicks[value]?.exited = time }
                } else { axisTicks.removeValue(forKey: value) }
            }
            for tick in frame.ticks {
                if axisTicks[tick.value] == nil {
                    axisTicks[tick.value] = (tick, fading && !firstTicks ? time : time - fadeDuration, nil)
                } else {
                    axisTicks[tick.value]?.tick = tick
                    axisTicks[tick.value]?.exited = nil
                }
            }
            let orderedValues = axisTicks.keys.sorted { lhs, rhs in
                let left = axisTicks[lhs]?.tick.opacity ?? 0, right = axisTicks[rhs]?.tick.opacity ?? 0
                return left == right ? lhs < rhs : left > right
            }
            for value in orderedValues {
                guard let state = axisTicks[value] else { continue }
                let opacity = state.exited.map { max(0, 1 - (time - $0) / fadeDuration) }
                    ?? (fading ? min(1, max(0, (time - state.entered) / fadeDuration)) : 1)
                if opacity <= 0, state.exited != nil { axisTicks.removeValue(forKey: value); continue }
                axisLabelsAnimating = axisLabelsAnimating || opacity < 1
                let tick = state.tick
                let mapping = frame.mapping
                let y = mapping.tickY(for: tick.value)
                let edgeFade = rollingSpot ? Double(SpotChartGuideStyle.tickEdgeFade) : Double(font.lineHeight)
                let edgeAlpha = rollingSpot ? min(1, max(0, min(y, mapping.height - y) / edgeFade)) : 1
                let alpha = opacity * tick.opacity * edgeAlpha
                guard alpha > 0 else { continue }
                if label(axisFormatter(tick.value, tick.precision), key: "tick:\(tick.value)", y: y,
                         color: rollingSpot ? ui(DSColor.cryptoChartAxisLabel) : muted, opacity: alpha) {
                    let shape = axisGridLayers[value] ?? CAShapeLayer()
                    if axisGridLayers[value] == nil {
                        shape.fillColor = nil
                        gridContainer.addSublayer(shape); axisGridLayers[value] = shape
                    }
                    shape.lineWidth = rollingSpot ? SpotChartGuideStyle.gridLineWidth : 0.5
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: plotRect.width, y: y))
                    shape.path = configuration.presentation == .perpetualLive ? nil : path
                    shape.strokeColor = ui(rollingSpot ? DSColor.cryptoChartGrid : DSColor.separator).cgColor
                    shape.opacity = Float(alpha); usedGridValues.insert(value)
                }
            }
        }
        if configuration.showsTimeLabels && configuration.presentation != .perpetualLive {
            let timeFormat = frame.mapping.time.span > 86400 ? "MMM d" : "HH:mm"
            if timeFormatter.dateFormat != timeFormat { timeFormatter.dateFormat = timeFormat }
            for (timestamp, right) in [(frame.mapping.time.lower, false), (frame.mapping.time.upper, true)] {
                let text = timeFormatter.string(from: Date(timeIntervalSince1970: timestamp))
                let key = right ? "time.upper" : "time.lower"
                let item = labels[key] ?? UILabel(); item.font = font; item.text = text; item.textColor = muted
                let size = item.sizeThatFits(bounds.size)
                if size.width <= plotRect.width / 2 {
                    item.frame = CGRect(x: right ? max(0, plotRect.maxX - size.width) : 0, y: plotRect.maxY + 4, width: size.width, height: size.height)
                    item.isAccessibilityElement = false
                    if labels[key] == nil { addSubview(item); labels[key] = item }
                    used.insert(key)
                }
            }
        }
        timeLabelContainer.isHidden = !configuration.showsTimeLabels || configuration.presentation != .perpetualLive
        timeSeparator.path = nil
        if configuration.showsTimeLabels && configuration.presentation == .perpetualLive {
            timeLabelContainer.frame = CGRect(x: plotRect.minX, y: plotRect.maxY + 4, width: plotRect.width, height: 20)
            let separatorPath = CGMutablePath()
            separatorPath.move(to: CGPoint(x: plotRect.minX, y: plotRect.maxY))
            separatorPath.addLine(to: CGPoint(x: plotRect.maxX, y: plotRect.maxY))
            timeSeparator.path = separatorPath
            timeSeparator.strokeColor = ui(DSColor.separator).cgColor
            if timeFormatter.dateFormat != "HH:mm:ss" { timeFormatter.dateFormat = "HH:mm:ss" }
            let spacing = max(1, ceil(frame.mapping.time.span / 4 / 5) * 5)
            let first = ceil(frame.mapping.time.lower / spacing) * spacing
            for index in 0..<5 {
                let timestamp = first + Double(index) * spacing
                guard timestamp <= frame.mapping.time.upper else { continue }
                let key = "time.tick:\(timestamp)"
                let item = labels[key] ?? UILabel()
                item.font = font; item.textColor = muted
                if labels[key] == nil {
                    item.text = timeFormatter.string(from: Date(timeIntervalSince1970: timestamp))
                    item.isAccessibilityElement = false; timeLabelContainer.addSubview(item); labels[key] = item
                }
                let size = item.sizeThatFits(bounds.size)
                let x = CGFloat(frame.mapping.project(.init(timestamp: timestamp, value: frame.mapping.axis.lower)).x)
                item.frame = CGRect(x: x - size.width / 2, y: 0, width: size.width, height: size.height)
                used.insert(key)
            }
        }
        if let inspection = frame.inspection {
            let x = frame.mapping.project(.init(timestamp: inspection.timestamp, value: frame.mapping.axis.lower)).x
            crossPath.move(to: CGPoint(x: x, y: 0)); crossPath.addLine(to: CGPoint(x: x, y: plotRect.height))
            if configuration.presentation == .probabilityHistory {
                let key = "inspection.time"
                let item = labels[key] ?? UILabel()
                item.font = font; item.textColor = muted
                item.text = Date(timeIntervalSince1970: inspection.timestamp)
                    .formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(locale))
                let size = item.sizeThatFits(bounds.size)
                item.frame = CGRect(x: plotRect.minX, y: max(0, bounds.height - size.height), width: min(size.width, plotRect.width), height: size.height)
                if labels[key] == nil { addSubview(item); labels[key] = item }
                used.insert(key)
            }
            if let format = inspectionNumberFormat {
                var occupied: [CGRect] = []
                let width = min(CGFloat(170), plotRect.width)
                let visibleCount = max(1, inspection.values.filter { $0.sample != nil }.count)
                let height = min(CGFloat(54), max(1, (plotRect.height - CGFloat(visibleCount - 1) * 4) / CGFloat(visibleCount)))
                let rows = configuration.presentation == .probabilityHistory ? inspection.values : inspection.values.sorted { left, right in
                    (left.sample?.value ?? 0) > (right.sample?.value ?? 0)
                }
                for row in rows {
                    let content = ChartInspectionNumber(row: row, color: colors[row.id] ?? DSColor.chartPrimary,
                                                        format: format, reduced: reduced,
                                                        fixedHistory: configuration.presentation == .probabilityHistory, locale: locale)
                    let host: UIHostingController<ChartInspectionNumber>
                    if let existing = inspectionHosts[row.id] {
                        host = existing
                        if host.rootView != content { host.rootView = content }
                    } else {
                        host = UIHostingController(rootView: content)
                        host.view.backgroundColor = .clear
                        host.view.clipsToBounds = false
                        host.view.isUserInteractionEnabled = false
                        inspectionHosts[row.id] = host
                        addSubview(host.view)
                    }
                    if configuration.presentation == .probabilityHistory {
                        let index = inspection.values.firstIndex(where: { $0.id == row.id }) ?? 0
                        let stackHeight: CGFloat = 240
                        let rect = CGRect(x: plotRect.minX + 16,
                                          y: plotRect.minY + max(0, (plotRect.height - stackHeight) / 2) + CGFloat(index) * 60,
                                          width: width, height: 60)
                        if host.view.frame != rect { host.view.frame = rect }
                        host.view.isHidden = false
                        bringSubviewToFront(host.view)
                        continue
                    }
                    guard let sample = row.sample else { host.view.isHidden = true; continue }
                    let marker = frame.mapping.project(sample)
                    let right = plotRect.minX + CGFloat(marker.x) + 12
                    let originX = min(max(plotRect.minX, right), plotRect.maxX - width)
                    var originY = min(max(plotRect.minY, plotRect.minY + CGFloat(marker.y) - height / 2), plotRect.maxY - height)
                    for previous in occupied where originY < previous.maxY + 4 {
                        originY = previous.maxY + 4
                    }
                    occupied.append(CGRect(x: originX, y: originY, width: width, height: height))
                    host.view.isHidden = false
                }
                // Shift overflowing groups upward together, then compact from the bottom.
                var bottom = plotRect.maxY
                for (row, rect) in zip(rows.filter { $0.sample != nil }, occupied).reversed() {
                    let y = max(plotRect.minY, min(rect.minY, bottom - height))
                    let resolved = CGRect(x: rect.minX, y: y, width: width, height: height)
                    if let host = inspectionHosts[row.id] {
                        if host.view.frame != resolved { host.view.frame = resolved }
                        bringSubviewToFront(host.view)
                    }
                    bottom = y - 4
                }
                let visibleIDs = Set(inspection.values.map(\.id))
                for (id, host) in inspectionHosts where !visibleIDs.contains(id) { host.view.isHidden = true }
            }
        }
        if frame.inspection == nil || inspectionNumberFormat == nil {
            for host in inspectionHosts.values { host.view.isHidden = true }
        }
        baseline.path = basePath; crosshair.path = crossPath
    }

    private func renderMarketDetailInspection(_ frame: RealtimeChartFrame, muted: UIColor, used: inout Set<String>) {
        baseline.path = nil; crosshair.path = nil
        timeSeparator.path = nil; timeLabelContainer.isHidden = true
        for host in inspectionHosts.values { host.view.isHidden = true }
        guard let inspection = frame.inspection else {
            for host in detailInspectionHosts.values {
                host.view.isHidden = true
                host.view.layer.removeAllAnimations()
            }
            return
        }

        let cursorX = CGFloat(frame.mapping.width * (inspection.timestamp - frame.mapping.time.lower) / frame.mapping.time.span)
        let crossPath = CGMutablePath()
        crossPath.move(to: CGPoint(x: cursorX, y: 0))
        crossPath.addLine(to: CGPoint(x: cursorX, y: plotRect.height))
        crosshair.path = crossPath

        let timeKey = "inspection.time"
        let timeLabel = labels[timeKey] ?? UILabel()
        timeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        timeLabel.textColor = muted
        let dateStyle: Date.FormatStyle = frame.mapping.time.span > 86400
            ? .dateTime.month().day() : .dateTime.month().day().hour().minute()
        timeLabel.text = Date(timeIntervalSince1970: inspection.timestamp).formatted(dateStyle.locale(locale))
        timeLabel.textAlignment = .center
        timeLabel.isAccessibilityElement = false
        let timeSize = timeLabel.sizeThatFits(bounds.size)
        let timeWidth = min(timeSize.width, plotRect.width)
        timeLabel.frame = CGRect(x: min(max(plotRect.minX, plotRect.minX + cursorX - timeWidth / 2), plotRect.maxX - timeWidth),
                                 y: max(0, plotRect.minY - timeSize.height - 4), width: timeWidth, height: timeSize.height)
        if labels[timeKey] == nil { addSubview(timeLabel); labels[timeKey] = timeLabel }
        used.insert(timeKey)

        let rows = inspection.values.filter { $0.sample != nil }.sorted {
            ($0.sample?.value ?? 0) > ($1.sample?.value ?? 0)
        }
        let height: CGFloat = 24
        let font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        let numberFont = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let numberWidth = ("100%" as NSString).size(withAttributes: [.font: numberFont]).width
        var placements: [(id: String, host: UIHostingController<ChartDetailInspectionBadge>, rect: CGRect)] = []
        for row in rows {
            guard let sample = row.sample else { continue }
            let content = ChartDetailInspectionBadge(name: row.name, value: sample.value,
                color: colors[row.id] ?? DSColor.chartPrimary, reduced: reduced, numberWidth: numberWidth, locale: locale)
            let host: UIHostingController<ChartDetailInspectionBadge>
            if let existing = detailInspectionHosts[row.id] {
                host = existing
                if host.rootView != content { host.rootView = content }
            } else {
                host = UIHostingController(rootView: content)
                host.view.backgroundColor = .clear
                host.view.isUserInteractionEnabled = false
                host.view.isAccessibilityElement = false
                host.view.isHidden = true
                detailInspectionHosts[row.id] = host
                addSubview(host.view)
            }
            let nameWidth = ((row.name + ":") as NSString).size(withAttributes: [.font: font]).width
            let width = min(max(1, plotRect.width / 2 - 10), nameWidth + numberWidth + 17)
            let point = frame.mapping.project(sample)
            let rect = CGRect(x: 0, y: plotRect.minY + CGFloat(point.y) - height / 2, width: width, height: height)
            placements.append((row.id, host, rect))
        }
        let resolved = RealtimeChartInspectionLabelLayout.resolve(placements.map(\.rect), in: plotRect,
            cursorX: plotRect.minX + cursorX, gap: 6)
        for (placement, rect) in zip(placements, resolved) {
            let view = placement.host.view!
            let entering = view.isHidden
            let previousY = view.layer.presentation()?.position.y ?? view.layer.position.y
            let previousTargetY = view.layer.position.y
            view.frame = rect
            view.isHidden = false
            if reduced { view.layer.removeAllAnimations() }
            if !entering && !reduced && abs(previousTargetY - view.layer.position.y) > 0.5 {
                let movement = CABasicAnimation(keyPath: "position.y")
                movement.fromValue = previousY
                movement.toValue = view.layer.position.y
                movement.duration = 0.12
                movement.timingFunction = CAMediaTimingFunction(name: .easeOut)
                view.layer.add(movement, forKey: "inspection.positionY")
            }
            if entering && !reduced {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = 0.10
                view.layer.add(fade, forKey: "inspection.entry")
            }
            bringSubviewToFront(view)
        }
        let visible = Set(placements.map(\.id))
        for (id, host) in detailInspectionHosts where !visible.contains(id) { host.view.isHidden = true }
        bringSubviewToFront(timeLabel)
    }

    private func ui(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: traitCollection) }
    private func cg(_ transform: RealtimeChartTransform) -> CGAffineTransform {
        .init(a: transform.scaleX, b: 0, c: 0, d: transform.scaleY, tx: transform.translateX, ty: transform.translateY)
    }

    @objc private func scrubChanged(_ recognizer: ChartScrubRecognizer) {
        switch recognizer.state {
        case .began:
            guard let position = recognizer.inspectionPosition(in: plotRect) else { return }
            lastInspection = model.beginInspection(fraction: position.fraction, at: now)
            guard lastInspection != nil else { recognizer.cancelTracking(); return }
            leaseParentGestures()
            guard recognizer.state == .began || recognizer.state == .changed,
                  lastInspection != nil else { return }
            if playsInspectionHaptics,
               hasSelectableInspectionPoint,
               let timestamp = inspectionFeedbackTimestamp {
                scrubSelectionFeedback = .init(timestamp: timestamp, chartX: position.chartX)
                AppHaptics.emit(.selection)
            }
            callback?(lastInspection); render(force: true)
        case .changed:
            guard let position = recognizer.inspectionPosition(in: plotRect) else { return }
            lastInspection = model.inspect(fraction: position.fraction)
            if scrubSelectionFeedback != nil, hasSelectableInspectionPoint,
               let timestamp = inspectionFeedbackTimestamp,
               scrubSelectionFeedback?.shouldEmitOnMove(timestamp: timestamp, chartX: position.chartX) == true {
                AppHaptics.emit(.selection)
            }
            callback?(lastInspection); render(force: true)
        case .ended:
            finishInspection(cancelled: false)
        case .cancelled, .failed:
            finishInspection(cancelled: true)
        default: break
        }
    }
    private var inspectionFeedbackTimestamp: TimeInterval? {
        guard let inspection = lastInspection, inspection.timestamp.isFinite else { return nil }
        return inspection.timestamp
    }
    private var hasSelectableInspectionPoint: Bool {
        series.contains { item in
            item.samples.contains { $0.timestamp.isFinite && $0.value.isFinite }
        }
    }
    private func leaseParentGestures() {
        guard !gestureLease.isAcquired else { return }
        var flags: [RealtimeChartGestureLease.Flag] = []
        var view = superview
        while let current = view {
            if let scroll = current as? UIScrollView {
                flags.append(.init(read: { [weak scroll] in scroll?.isScrollEnabled ?? false },
                                   write: { [weak scroll] in scroll?.isScrollEnabled = $0 }))
                let pan = scroll.panGestureRecognizer
                flags.append(.init(read: { [weak pan] in pan?.isEnabled ?? false },
                                   write: { [weak pan] in pan?.isEnabled = $0 }))
            }
            view = current.superview
        }
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController, let pop = controller.navigationController?.interactivePopGestureRecognizer {
                flags.append(.init(read: { [weak pop] in pop?.isEnabled ?? false },
                                   write: { [weak pop] in pop?.isEnabled = $0 }))
                break
            }
            responder = current.next
        }
        gestureLease.acquire(flags)
    }
    private func restoreParentGestures() { gestureLease.restore() }
    private func finishInspection(cancelled: Bool) {
        scrubSelectionFeedback = nil
        restoreParentGestures()
        guard lastInspection != nil || model.inspection != nil else { return }
        if cancelled { model.cancelInspection() } else { model.endInspection(at: now) }
        lastInspection = nil; callback?(nil)
        if recordedActive && !isUpdating { render(force: true) }
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    override func accessibilityIncrement() { accessibilityStep(direction: 1) }
    override func accessibilityDecrement() { accessibilityStep(direction: -1) }
    private func accessibilityStep(direction: Int) {
        guard configuration.allowsInspection else { return }
        let times = Array(Set(series.flatMap { $0.samples.filter { $0.timestamp.isFinite && $0.value.isFinite }.map(\.timestamp) })).sorted()
        guard !times.isEmpty else { return }
        let frame = model.frame(at: now)
        let current = lastInspection?.timestamp ?? (direction > 0 ? frame.mapping.time.lower : frame.mapping.time.upper)
        let target = direction > 0 ? (times.first(where: { $0 > current }) ?? times.last!) : (times.last(where: { $0 < current }) ?? times.first!)
        lastInspection = model.beginInspection(fraction: (target - frame.mapping.time.lower) / frame.mapping.time.span, at: now)
        callback?(lastInspection); render(force: true)
    }
    override func accessibilityPerformEscape() -> Bool { finishInspection(cancelled: false); return true }

    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        finishInspection(cancelled: true); scrub.cancelTracking(); restoreParentGestures()
        model.pause(at: now); link?.isEnabled = false; link = nil; scrollObservations.removeAll()
        for cache in caches.values { cache.remove() }
        caches.removeAll()
        for host in detailInspectionHosts.values { host.view.removeFromSuperview() }; detailInspectionHosts.removeAll()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }; observers.removeAll()
        callback = nil
    }
}

/// A stationary press or horizontal drag inspects. Vertical movement yields to the page.
private final class ChartScrubRecognizer: UIGestureRecognizer {
    private var initial = CGPoint.zero
    private var current = CGPoint.zero
    private weak var coordinateView: UIView?
    private var trackedTouch: UITouch?
    private var pending: Timer?
    private var intent = RealtimeChartScrubIntent(at: 0)
    var onReset: (() -> Void)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard trackedTouch == nil, touches.count == 1, let touch = touches.first else {
            cancelTracking()
            return
        }
        trackedTouch = touch
        // The chart moves with its scroll view. Measure intent in the stable window.
        coordinateView = view?.window ?? view
        initial = touch.location(in: coordinateView)
        current = initial
        intent = .init(at: CACurrentMediaTime())
        pending?.invalidate()
        let timer = Timer(fire: Date(timeIntervalSinceNow: RealtimeChartScrubIntent.holdDuration),
                          interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .possible else { return }
                self.pending = nil
                self.resolveIntent()
            }
        }
        pending = timer; RunLoop.main.add(timer, forMode: .common)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        current = touch.location(in: coordinateView)
        if state == .possible {
            resolveIntent()
        } else if state == .began || state == .changed { state = .changed }
    }
    private func resolveIntent() {
        let phase = intent.update(horizontal: Double(current.x - initial.x),
                                  vertical: Double(current.y - initial.y),
                                  at: CACurrentMediaTime(), parentIsScrolling: parentIsScrollingVertically)
        guard phase != .pending else { return }
        pending?.invalidate()
        pending = nil
        state = phase == .inspecting ? .began : .failed
    }
    private var parentIsScrollingVertically: Bool {
        var ancestor = view?.superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                let pan = scroll.panGestureRecognizer
                if pan.state == .began || pan.state == .changed {
                    let translation = pan.translation(in: coordinateView)
                    if abs(translation.y) > abs(translation.x) { return true }
                }
            }
            ancestor = current.superview
        }
        return false
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        pending?.invalidate(); pending = nil
        if state == .began || state == .changed { state = .ended }
        else if state == .possible { state = .failed }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { cancelTracking() }
    override func location(in view: UIView?) -> CGPoint { coordinateView?.convert(current, to: view) ?? current }
    func inspectionPosition(in plot: CGRect) -> (fraction: Double, chartX: CGFloat)? {
        let location = location(in: view)
        guard let fraction = intent.inspectionFraction(at: location, in: plot) else { return nil }
        let chartX = min(plot.width, max(0, location.x - plot.minX))
        return (fraction, chartX)
    }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        if state == .began || state == .changed { return false }
        return super.canBePrevented(by: preventingGestureRecognizer)
    }
    override func reset() {
        pending?.invalidate()
        pending = nil
        trackedTouch = nil
        coordinateView = nil
        super.reset()
        onReset?()
    }
    func cancelTracking() {
        pending?.invalidate(); pending = nil
        if state == .began || state == .changed { state = .cancelled }
        else if state == .possible { state = .failed }
    }
}
#endif
