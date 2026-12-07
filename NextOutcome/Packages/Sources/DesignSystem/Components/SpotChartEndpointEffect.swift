import CoreGraphics
import Foundation

/// Live endpoint of the five-minute spot chart, measured from the 2026-12-01 light reference
/// recording (59 fps, 3x). The halo cycles on its own clock; quote arrival never restarts it.
/// A particle burst starts at a caller-chosen time and follows the moving endpoint.
enum SpotChartEndpointEffect {
    // The dot itself is DSColor.cryptoPriceEndpoint at SpotChartGuideStyle.endpointDiameter;
    // halo and particles reuse that colour.

    // MARK: Halo

    /// 15 pulse starts over 35 s fall on a 2.30 s grid within 0.03 s.
    static let haloPeriod: Double = 2.3
    static let haloDuration: Double = 1.2
    static let haloStartRadius: CGFloat = 5
    static let haloEndRadius: CGFloat = 12
    static let haloStartAlpha: CGFloat = 0.44
    static let haloEndAlpha: CGFloat = 0.06

    /// Seconds since the latest pulse began, on a fixed clock anchored at `origin`.
    static func pulsePhase(time: Double, origin: Double = 0) -> Double {
        let phase = (time - origin).truncatingRemainder(dividingBy: haloPeriod)
        return phase < 0 ? phase + haloPeriod : phase
    }

    /// A filled disc that grows and fades linearly, then disappears without a tail.
    static func halo(at elapsedSincePulse: Double) -> (radius: CGFloat, alpha: CGFloat)? {
        guard elapsedSincePulse >= 0, elapsedSincePulse < haloDuration else { return nil }
        let u = CGFloat(elapsedSincePulse / haloDuration)
        return (haloStartRadius + (haloEndRadius - haloStartRadius) * u,
                haloStartAlpha + (haloEndAlpha - haloStartAlpha) * u)
    }

    // MARK: Particles

    static let burstDuration: Double = 0.7
    static let burstCooldown: Double = 3.0
    static let particleCount = 20
    /// Common drift along the price move, in points (UIKit y grows downward).
    static let burstDrift: CGFloat = 12

    /// Project heuristic, not a recovered rule: a single quote step of at least 0.0048 % of
    /// price (about USD 2.9 at USD 60,400). It hit 3 of the 4 reference bursts with 2 misses.
    static let burstRelativeStep = 0.000048

    static func triggersBurst(previous: Double, latest: Double) -> Bool {
        guard previous.isFinite, latest.isFinite, previous > 0 else { return false }
        return abs(latest - previous) / previous >= burstRelativeStep
    }

    /// +1 when the price falls (the endpoint moves down), -1 when it rises.
    static func direction(previous: Double, latest: Double) -> CGFloat { latest < previous ? 1 : -1 }

    /// Every particle shares one alpha, so a single filled path renders the burst.
    /// The same seed yields the same particles on every frame.
    static func particles(center: CGPoint, elapsed: Double, seed: UInt64,
                          direction: CGFloat = 1) -> (path: CGPath, alpha: CGFloat)? {
        guard elapsed >= 0, elapsed < burstDuration else { return nil }
        let u = CGFloat(elapsed / burstDuration)
        let spread = 1 - (1 - u) * (1 - u)
        let path = CGMutablePath()
        var random = SplitMix64(seed: seed)
        for _ in 0..<particleCount {
            let angle = random.unit() * 2 * .pi
            let distance = 10 + 30 * random.unit()
            let diameter = (1.5 + 3 * random.unit()) * (1 - 0.5 * u)
            let reach = 4 + (distance - 4) * spread
            let x = center.x + cos(angle) * reach
            let y = center.y + sin(angle) * reach + direction * burstDrift * spread
            path.addEllipse(in: CGRect(x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter))
        }
        return (path, 0.85 - 0.6 * u)
    }
}

private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func unit() -> CGFloat {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return CGFloat(z >> 11) / CGFloat(1 << 53)
    }
}
