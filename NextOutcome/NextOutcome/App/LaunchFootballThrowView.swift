import SwiftUI
import UIKit
import SharedDomain

struct LaunchFootballThrowView: UIViewRepresentable {
    let isActive: Bool
    let onCompletion: () -> Void

    func makeUIView(context: Context) -> FootballThrowCanvas { FootballThrowCanvas() }

    func updateUIView(_ view: FootballThrowCanvas, context: Context) {
        view.onCompletion = onCompletion
        view.setActive(isActive)
    }

    static func dismantleUIView(_ view: FootballThrowCanvas, coordinator: ()) {
        view.setActive(false)
        view.onCompletion = nil
    }
}

@MainActor
final class FootballThrowCanvas: UIView {
    var onCompletion: (() -> Void)?
    private var clock = LaunchActiveClock()
    private var display: CADisplayLink?
    private var active = false
    private var finished = false
    private let duration = 1.12
    private let ball: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -39, y: 0))
        path.addCurve(to: CGPoint(x: 39, y: 0),
                      control1: CGPoint(x: -22, y: -29), control2: CGPoint(x: 22, y: -29))
        path.addCurve(to: CGPoint(x: -39, y: 0),
                      control1: CGPoint(x: 22, y: 29), control2: CGPoint(x: -22, y: 29))
        path.closeSubpath()
        return path
    }()
    private let leather = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        UIColor(red: 0.87, green: 0.54, blue: 0.30, alpha: 1).cgColor,
        UIColor(red: 0.58, green: 0.28, blue: 0.13, alpha: 1).cgColor,
        UIColor(red: 0.28, green: 0.12, blue: 0.08, alpha: 1).cgColor
    ] as CFArray, locations: [0, 0.48, 1])

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { return nil }

    func setActive(_ value: Bool) {
        active = value
        updateClock()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateClock()
    }

    private func updateClock() {
        let playing = active && window != nil && !finished
        clock.sample(at: CACurrentMediaTime(), isActive: playing)
        if playing, display == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFramesPerSecond = 60
            link.add(to: .main, forMode: .common)
            display = link
        } else if !playing {
            display?.invalidate()
            display = nil
        }
    }

    @objc private func step() {
        clock.sample(at: CACurrentMediaTime(), isActive: true)
        setNeedsDisplay()
        if clock.seconds >= duration {
            finished = true
            updateClock()
            onCompletion?()
        }
    }

    private func center(at t: CGFloat) -> CGPoint {
        CGPoint(x: -42 + 384 * t, y: 226 - 54 * t - 310 * t * (1 - t))
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext(), let leather else { return }
        let p = CGFloat(min(clock.seconds / duration, 1))
        cg.scaleBy(x: bounds.width / 300, y: bounds.height / 320)
        cg.setLineCap(.round)
        for i in 0..<3 {
            let start = max(0, p - 0.18 - CGFloat(i) * 0.025)
            let end = max(0, p - 0.075 - CGFloat(i) * 0.02)
            let a = center(at: start), b = center(at: end)
            let dy = CGFloat(i - 1) * 7
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.35 - CGFloat(i) * 0.08).cgColor)
            cg.setLineWidth(2 - CGFloat(i) * 0.35)
            cg.move(to: CGPoint(x: a.x, y: a.y + dy))
            cg.addQuadCurve(to: CGPoint(x: b.x, y: b.y + dy),
                            control: CGPoint(x: (a.x + b.x) / 2, y: a.y + dy + (end - start) * (-364 + 620 * start) / 2))
            cg.strokePath()
        }
        let point = center(at: p)
        cg.translateBy(x: point.x, y: point.y)
        cg.rotate(by: atan2(-364 + 620 * p, 384))
        let depth = 0.75 + 0.38 * sin(.pi * p)
        cg.scaleBy(x: depth, y: depth)
        cg.addPath(ball)
        cg.clip()
        cg.drawLinearGradient(leather, start: CGPoint(x: -3, y: -21), end: CGPoint(x: 6, y: 21),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        cg.setFillColor(UIColor(white: 0.96, alpha: 0.92).cgColor)
        for x in [-26, 22] { cg.fill(CGRect(x: x, y: -24, width: 4, height: 48)) }
        let spin = p * .pi * 4 - 0.7
        let seamY = 17 * sin(spin)
        cg.setStrokeColor(UIColor(white: 0.11, alpha: 0.48).cgColor)
        cg.setLineWidth(1.2)
        cg.move(to: CGPoint(x: -39, y: 0))
        cg.addQuadCurve(to: CGPoint(x: 39, y: 0), control: CGPoint(x: 0, y: 2 * seamY))
        cg.strokePath()
        let facing = max(0, cos(spin))
        cg.setStrokeColor(UIColor(white: 0.99, alpha: facing).cgColor)
        cg.setLineWidth(2.1)
        for x in stride(from: -12, through: 12, by: 4) {
            let xx = CGFloat(x), y = seamY * (1 - xx * xx / (39 * 39))
            cg.move(to: CGPoint(x: xx - 0.8, y: y - 3 * facing))
            cg.addLine(to: CGPoint(x: xx + 0.8, y: y + 3 * facing))
        }
        cg.strokePath()
    }
}
