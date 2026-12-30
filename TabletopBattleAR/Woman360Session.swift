import ARKit
import AVFoundation
import Combine
import RealityKit
import UIKit
import simd

enum Woman360ViewMode: String {
    case orbit
    case auto

    var hudTitle: String {
        switch self {
        case .orbit: return "绕圈视角"
        case .auto: return "自动环绕"
        }
    }

    mutating func toggle() {
        self = self == .orbit ? .auto : .orbit
    }
}

@MainActor
final class Woman360Session: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isLocked = false
    @Published var hasPlaneHit = false
    @Published var framesReady = false
    @Published var framesFailed = false
    @Published var loadedFrameCount = 0
    @Published var statusText = "正在准备360°视角..."
    @Published var cameraDenied = false
    @Published var viewMode: Woman360ViewMode = .orbit
    @Published var reverseDirection = false
    @Published var displayedAngle: Int = 0

    private weak var arView: ARView?
    private var stageAnchor: AnchorEntity?
    private var reticle: ModelEntity?
    private var characterRoot: Entity?
    private var cutout: ModelEntity?
    private var shadow: ModelEntity?
    private var lastHitTransform: simd_float4x4?
    private var updateSubscription: (any Cancellable)?
    private var sessionStarted = false
    private var sessionElapsed: Float = 0
    private var loadTask: Task<Void, Never>?
    private let frameCache = Woman360FrameCache()
    private var materials: [UnlitMaterial] = []
    private var currentFrameIndex = -1
    private var forwardXZ = SIMD2<Float>(0, 1)
    private var smoothSin: Float = 0
    private var smoothCos: Float = 1
    private var autoAngle: Float = 0
    private var lastPublishedAngle = -1

    func attach(arView: ARView) {
        self.arView = arView
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
        arView.renderOptions.insert(.disableMotionBlur)
        arView.environment.background = .cameraFeed()
        arView.debugOptions = []

        let reticleEntity = ModelEntity(
            mesh: MeshFactory.annulus(innerRadius: 0.016, outerRadius: 0.024),
            materials: [MaterialFactory.transparentUnlit(UIColor(red: 0.78, green: 0.28, blue: 0.42, alpha: 1), opacity: 0.74)]
        )
        reticleEntity.name = "reticle"
        reticleEntity.isEnabled = false
        let reticleAnchor = AnchorEntity(world: .zero)
        reticleAnchor.name = "reticleAnchor"
        reticleAnchor.addChild(reticleEntity)
        arView.scene.addAnchor(reticleAnchor)
        reticle = reticleEntity

        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(deltaTime: Float(event.deltaTime))
        }
    }

    func startAfterInterfaceAppears() {
        preloadFramesIfNeeded()
        startSessionIfNeeded()
    }

    func startSessionIfNeeded() {
        guard arView != nil, !sessionStarted else { return }
        guard ARWorldTrackingConfiguration.isSupported else {
            statusText = "当前设备不支持 ARKit"
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            cameraDenied = true
            statusText = "需要相机权限以识别桌面"
            return
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    if granted {
                        self?.runConfiguration()
                    } else {
                        self?.cameraDenied = true
                        self?.statusText = "需要相机权限以识别桌面"
                    }
                }
            }
        default:
            runConfiguration()
        }
    }

    func lockIfPossible() {
        guard !isLocked, let transform = lastHitTransform, let arView else { return }
        clearStage()

        let anchor = AnchorEntity(world: transform)
        anchor.name = "woman360Anchor"
        arView.scene.addAnchor(anchor)
        stageAnchor = anchor
        spawnCharacter(on: anchor)
        captureForwardFromCamera()
        isLocked = true
        attachCutoutIfNeeded()
        hasPlaneHit = false
        reticle?.isEnabled = false
        refreshStatus()
    }

    func relock() {
        clearStage()
        isLocked = false
        lastHitTransform = nil
        hasPlaneHit = false
        displayedAngle = 0
        lastPublishedAngle = -1
        refreshStatus()
    }

    func toggleMode() {
        viewMode.toggle()
        if viewMode == .auto {
            autoAngle = Float(displayedAngle)
        }
        refreshStatus()
    }

    func toggleDirection() {
        reverseDirection.toggle()
        refreshStatus()
    }

    func resetHeading() {
        guard isLocked else { return }
        captureForwardFromCamera()
        smoothSin = 0
        smoothCos = 1
        autoAngle = 0
        applyFrame(for: 0)
        displayedAngle = 0
        lastPublishedAngle = 0
        refreshStatus()
    }

    func shutdown() {
        loadTask?.cancel()
        loadTask = nil
        updateSubscription?.cancel()
        updateSubscription = nil
        clearStage()
        releaseFrames()
        if let arView {
            arView.scene.anchors.removeAll()
            arView.session.pause()
        }
        reticle = nil
        arView = nil
        sessionStarted = false
        isLocked = false
        framesReady = false
        displayedAngle = 0
        lastPublishedAngle = -1
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.statusText = "AR 会话失败，请重新打开"
        }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in
            self.statusText = "AR 会话中断"
        }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in
            self.runConfiguration()
            self.refreshStatus()
        }
    }

    private func runConfiguration() {
        guard let arView else { return }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        config.isLightEstimationEnabled = true
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        sessionStarted = true
        refreshStatus()
    }

    private func tick(deltaTime: Float) {
        guard let arView else { return }
        let dt = min(max(deltaTime, 0), 0.05)
        sessionElapsed += dt

        if !isLocked {
            if sessionElapsed >= 0.20 {
                updateReticle(in: arView)
            }
            return
        }

        faceCamera()
        updateAzimuth(dt: dt, in: arView)
        refreshStatus()
    }

    private func updateReticle(in arView: ARView) {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        guard arView.bounds.width > 1, arView.bounds.height > 1 else { return }
        let hits = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
        if let hit = hits.first {
            lastHitTransform = hit.worldTransform
            hasPlaneHit = true
            if let reticle {
                reticle.isEnabled = true
                reticle.setTransformMatrix(hit.worldTransform, relativeTo: nil)
                reticle.position.y += 0.0015
            }
        } else {
            lastHitTransform = nil
            hasPlaneHit = false
            reticle?.isEnabled = false
        }
        refreshStatus()
    }

    private func spawnCharacter(on anchor: AnchorEntity) {
        let root = Entity()
        root.name = "woman360Root"
        root.position = .zero
        anchor.addChild(root)
        characterRoot = root

        let disc = SoldierFactory.makeShadowDisc(name: "woman360Shadow", width: 0.11, depth: 0.11)
        disc.position = SIMD3<Float>(0, 0.0015, 0)
        anchor.addChild(disc)
        shadow = disc

        attachCutoutIfNeeded()
        faceCamera()
    }

    private func attachCutoutIfNeeded() {
        guard let characterRoot, frameCache.hasFirstFrame else { return }
        rebuildMaterialsIfNeeded()
        guard let material = materials.first else { return }
        if let cutout {
            if cutout.parent == nil {
                characterRoot.addChild(cutout)
            }
            applyFrame(for: Float(displayedAngle))
            return
        }
        let plane = ModelEntity(mesh: Woman360Mesh.uprightCutout(), materials: [material])
        plane.name = "woman360Cutout"
        plane.position = SIMD3<Float>(0, Woman360Mesh.planeHeight * 0.5, 0)
        characterRoot.addChild(plane)
        cutout = plane
        currentFrameIndex = -1
        applyFrame(for: 0)
    }

    private func rebuildMaterialsIfNeeded() {
        guard materials.count != frameCache.textures.count else { return }
        materials = frameCache.textures.map { Woman360Mesh.cutoutMaterial(texture: $0) }
    }

    private func faceCamera() {
        guard let arView, let characterRoot else { return }
        let camera = arView.cameraTransform.translation
        let pos = characterRoot.position(relativeTo: nil)
        let dx = camera.x - pos.x
        let dz = camera.z - pos.z
        if dx * dx + dz * dz > 0.0001 {
            characterRoot.orientation = simd_quatf(angle: atan2(dx, dz), axis: SIMD3<Float>(0, 1, 0))
        }
    }

    private func captureForwardFromCamera() {
        guard let arView, let characterRoot else { return }
        let camera = arView.cameraTransform.translation
        let pos = characterRoot.position(relativeTo: nil)
        var fx = camera.x - pos.x
        var fz = camera.z - pos.z
        let len = hypot(fx, fz)
        if len < 0.02 {
            let look = arView.cameraTransform.matrix.columns.2
            fx = -look.x
            fz = -look.z
        }
        let safe = max(hypot(fx, fz), 0.0001)
        forwardXZ = SIMD2<Float>(fx / safe, fz / safe)
        smoothSin = 0
        smoothCos = 1
    }

    private func updateAzimuth(dt: Float, in arView: ARView) {
        let raw: Float
        switch viewMode {
        case .orbit:
            raw = currentOrbitAngle(in: arView)
        case .auto:
            autoAngle = Woman360ChromaKey.wrapDegrees(autoAngle + dt * 36)
            raw = autoAngle
        }

        let directed = reverseDirection ? Woman360ChromaKey.wrapDegrees(360 - raw) : raw
        let radians = directed * Float.pi / 180
        let targetSin = sin(radians)
        let targetCos = cos(radians)
        let blend = 1 - exp(-dt * 10)
        smoothSin += (targetSin - smoothSin) * blend
        smoothCos += (targetCos - smoothCos) * blend
        let smoothed = Woman360ChromaKey.wrapDegrees(atan2(smoothSin, smoothCos) * 180 / Float.pi)
        applyFrame(for: smoothed)

        let rounded = Int(smoothed.rounded()) % 360
        if rounded != lastPublishedAngle {
            displayedAngle = rounded
            lastPublishedAngle = rounded
        }
    }

    private func currentOrbitAngle(in arView: ARView) -> Float {
        guard let characterRoot else { return 0 }
        let camera = arView.cameraTransform.translation
        let pos = characterRoot.position(relativeTo: nil)
        let toCam = SIMD2<Float>(camera.x - pos.x, camera.z - pos.z)
        return Woman360ChromaKey.azimuthDegrees(forwardXZ: forwardXZ, toCameraXZ: toCam)
    }

    private func applyFrame(for degrees: Float) {
        guard let cutout, !materials.isEmpty else { return }
        let mapped = Woman360ChromaKey.frameIndex(forDegrees: degrees, frameCount: Woman360FrameCache.frameCount)
        let index = min(mapped, materials.count - 1)
        guard index != currentFrameIndex else { return }
        currentFrameIndex = index
        cutout.model?.materials = [materials[index]]
    }

    private func preloadFramesIfNeeded() {
        guard loadTask == nil, !frameCache.isReady else { return }
        statusText = "正在准备360°视角..."
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.frameCache.load { [weak self] count in
                    guard let self else { return }
                    self.loadedFrameCount = count
                    self.rebuildMaterialsIfNeeded()
                    if self.isLocked {
                        self.attachCutoutIfNeeded()
                    }
                    self.refreshStatus()
                }
                guard !Task.isCancelled else {
                    self.frameCache.release()
                    return
                }
                self.rebuildMaterialsIfNeeded()
                self.frameCache.dropPreviewImages()
                self.framesReady = true
                self.framesFailed = false
                self.loadedFrameCount = Woman360FrameCache.frameCount
                if self.isLocked {
                    self.attachCutoutIfNeeded()
                }
                self.refreshStatus()
            } catch is CancellationError {
                self.frameCache.release()
            } catch {
                guard !Task.isCancelled else { return }
                self.framesFailed = true
                self.framesReady = false
                self.statusText = "360°视频加载失败"
            }
        }
    }

    private func releaseFrames() {
        materials.removeAll(keepingCapacity: false)
        frameCache.release()
        currentFrameIndex = -1
        framesReady = false
        loadedFrameCount = 0
    }

    private func refreshStatus() {
        if cameraDenied {
            statusText = "需要相机权限以识别桌面"
            return
        }
        if framesFailed {
            statusText = "360°视频加载失败"
            return
        }
        if !framesReady {
            statusText = loadedFrameCount > 0 ? "加载中 \(loadedFrameCount)/60" : "正在准备360°视角..."
            return
        }
        if isLocked {
            statusText = viewMode == .orbit ? "绕桌走动查看全身" : "自动环绕播放中"
        } else {
            statusText = "对准桌面点击固定平面"
        }
    }

    private func clearStage() {
        if let anchor = stageAnchor {
            arView?.scene.removeAnchor(anchor)
        }
        stageAnchor = nil
        characterRoot = nil
        cutout = nil
        shadow = nil
        currentFrameIndex = -1
        autoAngle = 0
        smoothSin = 0
        smoothCos = 1
    }
}
