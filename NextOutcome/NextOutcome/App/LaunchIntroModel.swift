import SwiftUI
import SceneKit
import UIKit
import simd
import SharedDomain

/// One selected model per launch. The persistent brand layer owns the fallback.
struct LaunchIntroModel: UIViewRepresentable {
    let intro: LaunchIntro
    let isActive: Bool
    let onCompletion: () -> Void

    func makeUIView(context: Context) -> LaunchSceneView {
        LaunchSceneView(intro: intro, onCompletion: onCompletion)
    }
    func updateUIView(_ view: LaunchSceneView, context: Context) {
        view.onCompletion = onCompletion
        view.update(isActive: isActive)
    }
    static func dismantleUIView(_ view: LaunchSceneView, coordinator: ()) { view.dispose() }
}

@MainActor
enum LaunchAsset {
    private static var images: [String: UIImage] = [:]
    static func url(_ name: String, ext: String, folder: String) -> URL? {
        for directory in ["LaunchAssets/" + folder, "Resources/LaunchAssets/" + folder] {
            if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: directory) { return url }
        }
        return Bundle.main.url(forResource: name, withExtension: ext)
    }
    static func image(_ name: String) -> UIImage? {
        if let cached = images[name] { return cached }
        // Ship the original PDF vectors, avoiding a build-time rasterization dependency.
        if let url = url(name, ext: "pdf", folder: "Brand"),
           let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) {
            let box = page.getBoxRect(.mediaBox)
            let size = name == "LaunchWordmark" ? CGSize(width: 146, height: 26) : CGSize(width: 40, height: 38)
            guard box.width > 0, box.height > 0 else { return nil }
            let scale = min(size.width / box.width, size.height / box.height)
            let renderer = UIGraphicsImageRenderer(size: size)
            let image = renderer.image { context in
                let cg = context.cgContext
                cg.translateBy(x: (size.width - box.width * scale) / 2,
                               y: (size.height + box.height * scale) / 2)
                cg.scaleBy(x: scale, y: -scale)
                cg.translateBy(x: -box.minX, y: -box.minY)
                cg.drawPDFPage(page)
            }
            images[name] = image
            return image
        }
        // Retain the existing static system launch PNGs; no generated tile is claimed.
        let scale = Int(UIScreen.main.scale)
        for suffix in [scale > 1 ? "@\(scale)x" : "", "@3x", "@2x", ""] {
            if let url = url(name + suffix, ext: "png", folder: "Brand"), let image = UIImage(contentsOfFile: url.path) {
                images[name] = image
                return image
            }
        }
        return nil
    }
}

/// SceneKit callbacks arrive off the UI thread. A rendered submission token is
/// transferred to the main actor; stale callbacks cannot finish a resumed intro.
nonisolated private final class LaunchRenderObserver: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var submitted: UInt64 = 0
    private var rendering: UInt64 = 0
    let onRender: @MainActor @Sendable (UInt64) -> Void
    init(onRender: @escaping @MainActor @Sendable (UInt64) -> Void) { self.onRender = onRender }
    func submit(_ token: UInt64) { lock.lock(); submitted = token; lock.unlock() }
    func renderer(_ renderer: any SCNSceneRenderer, willRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.lock(); rendering = submitted; lock.unlock()
    }
    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.lock(); let token = rendering; lock.unlock()
        Task { @MainActor [onRender] in onRender(token) }
    }
}

@MainActor
final class LaunchSceneView: UIView {
    var onCompletion: () -> Void
    private let sceneView = SCNView()
    private let intro: LaunchIntro
    private lazy var shadowView = LaunchContactShadowView()
    private let ballNode = SCNNode()
    private let worldNode = SCNNode()
    private let cameraNode = SCNNode()
    private var motion: LaunchMotion?
    private var playback: LaunchIntroPlayback?
    private var displayLink: CADisplayLink?
    private var renderObserver: LaunchRenderObserver?
    private var wantsActive = false
    private var modelLoad: Task<Void, Never>?
    private var loadFailed = false
    private var completionDelivered = false
    private var disposed = false
    private var submission: UInt64 = 0

    // Recovered basis (0x1037baffc): authored X→Z, Y→X, Z→Y.
    private static let basis = simd_float4x4(columns: (
        SIMD4(0, 0, 1, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 0, 1)
    ))

    init(intro: LaunchIntro, onCompletion: @escaping () -> Void) {
        self.intro = intro
        self.onCompletion = onCompletion
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        if intro == .basketball { addSubview(shadowView) }
        sceneView.backgroundColor = .clear
        sceneView.isOpaque = false
        sceneView.allowsCameraControl = false
        sceneView.autoenablesDefaultLighting = false
        sceneView.isUserInteractionEnabled = false
        sceneView.preferredFramesPerSecond = 60
        sceneView.antialiasingMode = .multisampling2X
        sceneView.rendersContinuously = false
        addSubview(sceneView)
    }
    required init?(coder: NSCoder) { return nil }

    private func loadModel() {
        let url = intro == .helmet
            ? LaunchAsset.url("polymarket_helmet", ext: "usdz", folder: "Helmet")
            : LaunchAsset.url("nba_ball", ext: "usdz", folder: "Basketball")
        guard let url else { loadFailed = true; return }
        let convertsToYUp = intro == .helmet
        let loader = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil as SCNScene? }
            return try? SCNScene(url: url, options: convertsToYUp ? [.convertToYUp: true] : nil)
        }
        modelLoad = Task { @MainActor [weak self] in
            let model = await withTaskCancellationHandler { await loader.value } onCancel: { loader.cancel() }
            guard let self, !self.disposed, !Task.isCancelled else { return }
            if let model, !model.rootNode.childNodes.isEmpty {
                if self.intro == .helmet { self.prepareHelmet(model) }
                else { self.prepareBasketball(model) }
            }
            self.loadFailed = self.playback == nil
            self.setNeedsLayout()
            self.reconcilePlayback()
        }
    }

    private func prepareBasketball(_ model: SCNScene) {
        guard let motionURL = LaunchAsset.url("nba_ball_motion", ext: "json", folder: "Basketball"),
              let data = try? Data(contentsOf: motionURL),
              let decoded = try? JSONDecoder().decode(LaunchMotion.self, from: data),
              let grade = LaunchAsset.url("nba_ball_grade", ext: "png", folder: "Basketball"),
              let probe = LaunchAsset.url("nba_ball_probe", ext: "hdr", folder: "Basketball") else { return }
        motion = decoded
        playback = LaunchIntroPlayback(fps: decoded.fps, frameCount: decoded.intro.count)
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        scene.lightingEnvironment.contents = probe
        scene.lightingEnvironment.intensity = 1
        // Native world-node quaternion (0x1037bb92c); retain the USDZ's authored geometry.
        worldNode.simdOrientation = simd_quatf(vector: SIMD4(0, 0.70710677, 0, 0.70710683))
        scene.rootNode.addChildNode(worldNode)
        for child in model.rootNode.childNodes { ballNode.addChildNode(child.clone()) }
        worldNode.addChildNode(ballNode)
        let camera = SCNCamera()
        camera.projectionDirection = .horizontal
        camera.fieldOfView = CGFloat(decoded.camera.fovHorizontalDeg)
        camera.zNear = 0.1
        camera.zFar = 100
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = 0
        camera.bloomIntensity = 0
        camera.colorGrading.contents = grade
        cameraNode.camera = camera
        cameraNode.simdTransform = Self.basis * Self.matrix(decoded.camera.m)
        worldNode.addChildNode(cameraNode)
        install(scene)
        apply(decoded.sample(at: 0))
    }

    private func prepareHelmet(_ model: SCNScene) {
        let mesh = SCNNode()
        for child in model.rootNode.childNodes { mesh.addChildNode(child) }
        let (lo, hi) = mesh.boundingBox
        let size = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        guard size.isFinite, size > 0 else { return }
        let scale = 2 / size
        mesh.scale = SCNVector3(scale, scale, scale)
        mesh.position = SCNVector3(-(hi.x + lo.x) * scale / 2, -(hi.y + lo.y) * scale / 2,
                                   -(hi.z + lo.z) * scale / 2)
        let scene = SCNScene()
        scene.rootNode.addChildNode(worldNode)
        worldNode.addChildNode(mesh)
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.orthographicScale = 1.85
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0, 5)
        scene.rootNode.addChildNode(cameraNode)
        sceneView.autoenablesDefaultLighting = true
        if let probe = LaunchAsset.url("nba_ball_probe", ext: "hdr", folder: "Basketball") {
            scene.lightingEnvironment.contents = probe
        }
        playback = LaunchIntroPlayback(fps: 60, frameCount: 73)
        applyHelmet(progress: 0)
        install(scene)
    }

    private func applyHelmet(progress: Float) {
        let eased = 1 - pow(1 - progress, 3)
        worldNode.eulerAngles = SCNVector3(-0.13, -0.95 + 1.5 * eased, 0.16 * (1 - eased))
        worldNode.position.y = -0.23 * (1 - eased)
        worldNode.opacity = CGFloat(min(1, progress / 0.12, (1 - progress) / 0.16))
    }

    private func install(_ scene: SCNScene) {
        sceneView.scene = scene
        sceneView.pointOfView = cameraNode
        let observer = LaunchRenderObserver { [weak self] token in self?.didRender(token: token) }
        renderObserver = observer
        sceneView.delegate = observer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        sceneView.frame = bounds
        if let motion {
            shadowView.frame = bounds
            projectFloor(motion)
        }
    }
    override func didMoveToWindow() { super.didMoveToWindow(); reconcilePlayback() }

    func update(isActive: Bool) {
        wantsActive = isActive
        reconcilePlayback()
    }
    private func reconcilePlayback() {
        guard !disposed else { return }
        let active = wantsActive && window != nil
        if active && !loadFailed && modelLoad == nil { loadModel() }
        let animate = active && playback != nil && playback?.isComplete == false && !completionDelivered
        if playback?.isActive != animate {
            submission &+= 1
            renderObserver?.submit(submission)
            playback?.setActive(animate)
        }
        sceneView.isPlaying = animate
        sceneView.rendersContinuously = animate
        if animate {
            if displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(step(_:)))
                link.preferredFramesPerSecond = 60
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        } else {
            displayLink?.invalidate()
            displayLink = nil
        }
        if active && (loadFailed || playback?.isComplete == true) { completeOnce() }
    }
    @objc private func step(_ link: CADisplayLink) {
        guard let position = playback?.submitFrame(at: link.timestamp) else { return }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        if let motion { apply(motion.sample(at: position)) }
        else { applyHelmet(progress: Float(position / 72)) }
        SCNTransaction.commit()
        submission &+= 1
        renderObserver?.submit(submission)
    }
    private func didRender(token: UInt64) {
        guard !disposed, token == submission, wantsActive, window != nil else { return }
        if playback?.didRender() == true {
            displayLink?.invalidate()
            displayLink = nil
            sceneView.isPlaying = false
            sceneView.rendersContinuously = false
            completeOnce()
        }
    }
    private func completeOnce() {
        guard !completionDelivered, !disposed else { return }
        completionDelivered = true
        // Never mutate the SwiftUI binding from updateUIView/didMoveToWindow.
        Task { @MainActor [weak self] in
            guard let self, !self.disposed else { return }
            guard self.wantsActive, self.window != nil else { self.completionDelivered = false; return }
            self.onCompletion()
        }
    }
    private func apply(_ sample: LaunchMotion.Sample) {
        guard let motion else { return }
        let tilt = motion.rig.tiltDeg.map { $0 * .pi / 180 }
        let spin = motion.rig.spinBaseEulerDeg.map { $0 * .pi / 180 }
        var transform = matrix_identity_float4x4
        transform.columns.3.z = sample.verticalZ
        transform = transform * Self.scale(sample.scaleXY, sample.scaleXY, sample.scaleZ)
            * Self.rotation(tilt[2], SIMD3(0, 0, 1))
            * Self.rotation(tilt[1], SIMD3(0, 1, 0))
            * Self.rotation(tilt[0], SIMD3(1, 0, 0))
            * Self.scale(max(sample.revealScale, 0.001), max(sample.revealScale, 0.001), max(sample.revealScale, 0.001))
            * Self.rotation(sample.spinRadians, SIMD3(0, 0, 1))
            * Self.rotation(spin[1], SIMD3(0, 1, 0))
            * Self.rotation(spin[0], SIMD3(1, 0, 0))
        ballNode.simdTransform = Self.basis * transform
        shadowView.update(height: motion.shadowHeight(for: sample), reveal: sample.revealScale)
    }
    private func projectFloor(_ motion: LaunchMotion) {
        func project(_ x: Float, _ y: Float) -> CGPoint {
            let authored = Self.basis * SIMD4(x, y, motion.floorZ, 1)
            let world = worldNode.simdWorldTransform * authored
            let p = sceneView.projectPoint(SCNVector3(world.x, world.y, world.z))
            return CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
        }
        let origin = project(0, 0), near = project(1, 0), far = project(-1, 0), side = project(0, 1)
        let centre = CGPoint(x: origin.x, y: (near.y + far.y) / 2)
        shadowView.setFloor(centre: centre, pointsPerUnitX: abs(side.x - centre.x),
                            pointsPerUnitY: abs(near.y - far.y) / 2)
    }
    private static func matrix(_ values: [Float]) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(values[0], values[1], values[2], values[3]),
                               SIMD4(values[4], values[5], values[6], values[7]),
                               SIMD4(values[8], values[9], values[10], values[11]),
                               SIMD4(values[12], values[13], values[14], values[15])))
    }
    private static func scale(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 {
        simd_float4x4(diagonal: SIMD4(x, y, z, 1))
    }
    private static func rotation(_ radians: Float, _ axis: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: radians, axis: axis))
    }
    func dispose() {
        disposed = true
        modelLoad?.cancel()
        modelLoad = nil
        displayLink?.invalidate()
        displayLink = nil
        playback?.setActive(false)
        sceneView.isPlaying = false
        sceneView.rendersContinuously = false
        sceneView.delegate = nil
        renderObserver = nil
        sceneView.scene = nil
    }
}

/// Native contact-shadow equations and shared 256² radial texture recovered from
/// 0x1037be6d4 / 0x1037bfdec. Projected floor geometry replaces guessed screen offsets.
@MainActor
private final class LaunchContactShadowView: UIView {
    private let penumbra = CALayer()
    private let core = CALayer()
    private var centre = CGPoint.zero
    private var units = CGSize.zero
    private var height: Float = 1
    private var reveal: Float = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        let texture = Self.makeTexture()
        for shadow in [penumbra, core] {
            shadow.contents = texture
            shadow.opacity = 0
            layer.addSublayer(shadow)
        }
    }
    required init?(coder: NSCoder) { return nil }
    func setFloor(centre: CGPoint, pointsPerUnitX: CGFloat, pointsPerUnitY: CGFloat) {
        guard centre.x.isFinite, centre.y.isFinite, pointsPerUnitX.isFinite, pointsPerUnitY.isFinite else { return }
        self.centre = centre
        units = CGSize(width: pointsPerUnitX, height: pointsPerUnitY)
        setNeedsLayout()
    }
    func update(height: Float, reveal: Float) { self.height = height; self.reveal = reveal; setNeedsLayout() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let h = min(max(height, 0), 1), r2 = reveal * reveal
        let penumbraRadius = CGFloat(1.1 + 0.3 * pow(h, 0.6))
        let coreRadius = CGFloat(0.62 + 0.25 * h)
        func frame(_ radius: CGFloat) -> CGRect {
            CGRect(x: centre.x - radius * units.width, y: centre.y - radius * units.height,
                   width: 2 * radius * units.width, height: 2 * radius * units.height)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        penumbra.frame = frame(penumbraRadius)
        penumbra.opacity = r2 * (0.3 - 0.2 * pow(h, 0.7))
        core.frame = frame(coreRadius)
        let contact = max(1 - h / 0.35, 0)
        core.opacity = r2 * 0.4 * contact * contact
        CATransaction.commit()
    }
    private static func makeTexture() -> CGImage? {
        let side = 256
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side { for x in 0..<side {
            let dx = (Float(x) + 0.5) / 256 * 2 - 1
            let dy = (Float(y) + 0.5) / 256 * 2 - 1
            let radius = sqrt(dx * dx + dy * dy)
            let t = min(max((radius - 0.8) / 0.2, 0), 1)
            let edge = 1 - t * t * (3 - 2 * t)
            let alpha = exp(-0.5 * pow(radius / 0.4, 2)) * edge
            bytes[(y * side + x) * 4 + 3] = UInt8(min(max((alpha * 255).rounded(), 0), 255))
        } }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
