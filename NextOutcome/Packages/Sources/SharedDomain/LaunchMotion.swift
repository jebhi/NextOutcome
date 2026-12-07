import Foundation

/// Authored samples from nba_ball_motion.json. Channel meanings were recovered from
/// USViews.SplashBallSceneView's transform player (2.8.24, 0x1037bec28), not inferred
/// from the asset name. Helmet motion is intentionally not synthesized.
public struct LaunchMotion: Decodable, Sendable {
    public struct Camera: Decodable, Sendable {
        public let m: [Float]
        public let fovHorizontalDeg: Double
    }
    public struct Rig: Decodable, Sendable {
        public let tiltDeg: [Float]
        public let spinBaseEulerDeg: [Float]
    }
    public struct Frame: Decodable, Sendable { public let ch: [Float] }
    public struct Sample: Equatable, Sendable {
        public let verticalZ: Float
        public let scaleXY: Float
        public let scaleZ: Float
        public let revealScale: Float
        public let spinRadians: Float
        public let glyphAlpha: Double
    }

    public let fps: Double
    public let floorZ: Float
    public let camera: Camera
    public let glyphAlpha: [String: Double]
    public let intro: [Frame]
    public let replay: [Frame]
    public let rig: Rig
    public var duration: Double { Double(intro.count - 1) / fps }

    private enum CodingKeys: String, CodingKey { case fps, floorZ, camera, glyphAlpha, intro, replay, rig }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fps = try c.decode(Double.self, forKey: .fps)
        floorZ = try c.decode(Float.self, forKey: .floorZ)
        camera = try c.decode(Camera.self, forKey: .camera)
        glyphAlpha = try c.decode([String: Double].self, forKey: .glyphAlpha)
        intro = try c.decode([Frame].self, forKey: .intro)
        replay = try c.decode([Frame].self, forKey: .replay)
        rig = try c.decode(Rig.self, forKey: .rig)
        let m = camera.m
        guard fps.isFinite, fps > 0, fps <= 240,
              floorZ.isFinite, abs(floorZ + 1) > 0.00001,
              camera.fovHorizontalDeg.isFinite, (0..<180).contains(camera.fovHorizontalDeg), camera.fovHorizontalDeg > 0,
              m.count == 16, m.allSatisfy(\.isFinite),
              rig.tiltDeg.count == 3, rig.spinBaseEulerDeg.count == 2,
              rig.tiltDeg.allSatisfy(\.isFinite), rig.spinBaseEulerDeg.allSatisfy(\.isFinite),
              !intro.isEmpty, intro.count <= 10_000, replay.count <= 10_000,
              (intro + replay).allSatisfy({ $0.ch.count == 5 && $0.ch.allSatisfy(\.isFinite) }),
              glyphAlpha.values.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid launch motion metadata or channel count"))
        }
        let determinant = m[0] * (m[5] * m[10] - m[9] * m[6])
            - m[4] * (m[1] * m[10] - m[9] * m[2])
            + m[8] * (m[1] * m[6] - m[5] * m[2])
        guard abs(determinant) > 0.00001 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Singular launch camera"))
        }
    }

    /// Native playback interpolates channels and the 1-based glyph-alpha keys.
    /// Missing glyph keys mean zero; reveal is a scale, not an opacity.
    public func sample(at position: Double) -> Sample {
        let p = position.isFinite ? min(max(position, 0), Double(intro.count - 1)) : 0
        let lower = Int(p), upper = min(lower + 1, intro.count - 1)
        let f = Float(p - Double(lower))
        func channel(_ i: Int) -> Float { intro[lower].ch[i] + (intro[upper].ch[i] - intro[lower].ch[i]) * f }
        let a = glyphAlpha[String(lower + 1)] ?? 0
        let b = glyphAlpha[String(upper + 1)] ?? 0
        return Sample(verticalZ: channel(0), scaleXY: channel(1), scaleZ: channel(2),
                      revealScale: channel(3), spinRadians: channel(4), glyphAlpha: a + (b - a) * Double(f))
    }

    public func shadowHeight(for sample: Sample) -> Float {
        min(max((sample.verticalZ - (floorZ + 1)) / -(floorZ + 1), 0), 1)
    }
}

/// Renderer handshake: advancing the display-link clock does not complete the
/// intro. Its final submitted sample must actually be rendered. All calls are
/// serialized by the UIKit owner; this value is also independently testable.
public struct LaunchIntroPlayback: Equatable, Sendable {
    public private(set) var position: Double = 0
    public private(set) var activeSeconds: Double = 0
    public private(set) var isActive = false
    public private(set) var isComplete = false
    public private(set) var awaitingRender = false
    private var lastTimestamp: Double?
    private let fps: Double
    private let lastFrame: Double

    public init(fps: Double, frameCount: Int) {
        self.fps = fps.isFinite && fps > 0 ? fps : 60
        lastFrame = Double(max(frameCount - 1, 0))
    }
    public mutating func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        awaitingRender = false // A paused/off-window renderer may drop its pending callback.
        lastTimestamp = nil // Resume from this sample, never catch up background time.
    }
    public mutating func submitFrame(at timestamp: Double) -> Double? {
        guard isActive, !isComplete, timestamp.isFinite else { return nil }
        let delta = lastTimestamp.map { min(max(timestamp - $0, 0), 1.0 / 30.0) } ?? 0
        lastTimestamp = timestamp
        guard !awaitingRender else { return nil }
        activeSeconds += delta
        position = min(lastFrame, position + delta * fps)
        awaitingRender = true
        return position
    }
    /// Returns true exactly once, after the final frame's renderer callback.
    public mutating func didRender() -> Bool {
        guard isActive, awaitingRender, !isComplete else { return false }
        awaitingRender = false
        guard position >= lastFrame else { return false }
        isComplete = true
        return true
    }
}

/// A monotonic, active-time-only patience clock. Retry resets data patience but
/// does not reset the independent intro playback. No wall-clock sleeps gate it.
public struct LaunchActiveClock: Equatable, Sendable {
    public private(set) var seconds: Double = 0
    private var lastTimestamp: Double?
    public init() {}
    public mutating func sample(at timestamp: Double, isActive: Bool) {
        guard timestamp.isFinite else { return }
        if let lastTimestamp { seconds += max(timestamp - lastTimestamp, 0) }
        lastTimestamp = isActive ? timestamp : nil
    }
    public mutating func reset(at timestamp: Double, isActive: Bool) {
        seconds = 0
        lastTimestamp = timestamp.isFinite && isActive ? timestamp : nil
    }
}
