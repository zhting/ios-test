import ARKit
import AVFoundation
import Combine
import RealityKit
import UIKit
import simd

@MainActor
final class DancerSession: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isLocked = false
    @Published var hasPlaneHit = false
    @Published var occlusionEnabled = true
    @Published var lidarSupported = false
    @Published var assetsReady = false
    @Published var assetsFailed = false
    @Published var playMode: DancerPlayMode = .auto
    @Published var statusText = "正在加载古装舞姬…"
    @Published var cameraDenied = false
    @Published var handGestureEnabled = true
    @Published var handDetected = false
    @Published var handIndicatorPoint: CGPoint?
    @Published var pinchIndicatorPoint: CGPoint?
    @Published var handGesture: HandGestureKind = .none
    @Published var pinchHeld = false
    @Published var handStatus = "手: 未检测到"

    private weak var arView: ARView?
    private var battlefieldAnchor: AnchorEntity?
    private var reticle: ModelEntity?
    private var dancerRoot: Entity?
    private var dancerShadow: ModelEntity?
    private var guideRing: ModelEntity?
    private var danceClip: Entity?
    private var walkClip: Entity?
    private var idleClip: Entity?
    private var lastHitTransform: simd_float4x4?
    private var lastHitResult: ARRaycastResult?
    private var updateSubscription: (any Cancellable)?
    private var sessionStarted = false
    private var gridClock: Float = 0
    private var lockedElapsed: Float = 0
    private var sessionElapsed: Float = 0
    private var loadTask: Task<Void, Never>?
    private let grid = BattleGrid()
    private let planeTracker = TablePlaneTracker()
    private var director = HanfuDirector()
    private var activeClip: DancerClipState = .idle
    private var sunLight: DirectionalLight?
    private var handOccluder: HandOcclusionRig?
    private var handOccluderAnchor: AnchorEntity?
    nonisolated(unsafe) private let handTracker = HandInteractionTracker()
    private let handController = HandInteractionController()
    private var latestHand = TrackedHandSample()
    private var viewportSize = CGSize(width: 390, height: 844)
    private var interactionHint: String?
    private let grabHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let releaseHaptic = UIImpactFeedbackGenerator(style: .light)
    nonisolated(unsafe) private let trackingLock = NSLock()
    nonisolated(unsafe) private var handTrackingActive = false

    func attach(arView: ARView) {
        self.arView = arView
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
        arView.renderOptions.insert(.disableMotionBlur)
        arView.environment.background = .cameraFeed()
        arView.debugOptions = []

        lidarSupported = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        let personOcclusionSupported = HandOcclusionSupport.personSegmentationSupported
        if !lidarSupported && !personOcclusionSupported {
            occlusionEnabled = false
        }

        let reticleMesh = MeshFactory.annulus(innerRadius: 0.016, outerRadius: 0.024)
        let reticleEntity = ModelEntity(
            mesh: reticleMesh,
            materials: [MaterialFactory.transparentUnlit(UIColor(red: 0.92, green: 0.82, blue: 0.62, alpha: 1), opacity: 0.72)]
        )
        reticleEntity.name = "reticle"
        reticleEntity.isEnabled = false
        let reticleAnchor = AnchorEntity(world: .zero)
        reticleAnchor.name = "reticleAnchor"
        reticleAnchor.addChild(reticleEntity)
        arView.scene.addAnchor(reticleAnchor)
        reticle = reticleEntity

        let occluderAnchor = AnchorEntity(world: .zero)
        occluderAnchor.name = "handOccluderAnchor"
        let occluder = HandOcclusionRig()
        occluderAnchor.addChild(occluder.root)
        arView.scene.addAnchor(occluderAnchor)
        handOccluderAnchor = occluderAnchor
        handOccluder = occluder
        HandOcclusionSupport.applyRenderOptions(on: arView, enabled: occlusionEnabled)

        handTracker.onSample = { [weak self] sample in
            guard let self else { return }
            self.latestHand = sample
            self.handDetected = sample.detected
            if !sample.detected {
                self.handOccluder?.hide()
            }
            self.handIndicatorPoint = sample.detected ? (sample.cursorScreen ?? sample.palmScreen ?? sample.indexScreen) : nil
            self.pinchIndicatorPoint = sample.pinchHeld ? sample.pinchScreen : nil
            self.handGesture = sample.gesture
            self.pinchHeld = sample.pinchHeld
            self.handStatus = HandStatusCopy.text(enabled: self.handGestureEnabled, sample: sample)
        }

        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(deltaTime: Float(event.deltaTime))
        }
    }

    func startAfterInterfaceAppears() {
        preloadAssetsIfNeeded()
        startSessionIfNeeded()
        grabHaptic.prepare()
        releaseHaptic.prepare()
        handTracker.prepareEngineIfNeeded()
        handTracker.setEnabled(handGestureEnabled)
    }

    func startSessionIfNeeded() {
        guard let arView, !sessionStarted else { return }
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
        _ = arView
    }

    func lockIfPossible() {
        guard !isLocked, assetsReady, let transform = lastHitTransform, let arView else { return }

        clearStage()

        let anchor = AnchorEntity(world: transform)
        anchor.name = "dancerAnchor"
        arView.scene.addAnchor(anchor)
        battlefieldAnchor = anchor

        planeTracker.captureLock(from: lastHitResult, frame: arView.session.currentFrame, lockTransform: transform)
        spawnDancer(on: anchor)
        isLocked = true
        hasPlaneHit = false
        lockedElapsed = 0
        reticle?.isEnabled = false
        handTracker.prepareEngineIfNeeded()
        handTracker.setEnabled(handGestureEnabled)
        setHandTrackingActive(handGestureEnabled)
        refreshStatus()
    }

    func relock() {
        clearStage()
        isLocked = false
        lastHitTransform = nil
        lastHitResult = nil
        hasPlaneHit = false
        setHandTrackingActive(false)
        refreshStatus()
    }

    func toggleOcclusion() {
        let canToggle = lidarSupported || HandOcclusionSupport.personSegmentationSupported
        guard canToggle else { return }
        occlusionEnabled.toggle()
        applySceneUnderstanding()
        applyPersonOcclusion()
        if !occlusionEnabled {
            handOccluder?.hide()
        }
        refreshStatus()
    }

    func cycleMode() {
        guard isLocked else { return }
        playMode = playMode.next()
        director.setMode(playMode, grid: grid, tracker: planeTracker)
        applyDirectorPose()
        refreshStatus()
    }

    func toggleHandGesture() {
        handGestureEnabled.toggle()
        handTracker.setEnabled(handGestureEnabled)
        setHandTrackingActive(handGestureEnabled && isLocked)
        if !handGestureEnabled {
            latestHand = TrackedHandSample()
            handDetected = false
            handIndicatorPoint = nil
            pinchIndicatorPoint = nil
            handGesture = .none
            pinchHeld = false
            handStatus = HandStatusCopy.text(enabled: false, sample: TrackedHandSample())
            handController.reset()
            interactionHint = nil
            hideGuideRing()
            handOccluder?.hide()
        }
        refreshStatus()
    }

    func shutdown() {
        setHandTrackingActive(false)
        handTracker.shutdown()
        handController.reset()
        loadTask?.cancel()
        loadTask = nil
        updateSubscription?.cancel()
        updateSubscription = nil
        clearStage()
        danceClip = nil
        walkClip = nil
        idleClip = nil
        assetsReady = false
        if let arView {
            arView.scene.anchors.removeAll()
            arView.session.pause()
        }
        reticle = nil
        arView = nil
        sessionStarted = false
        isLocked = false
        handDetected = false
        handIndicatorPoint = nil
        pinchIndicatorPoint = nil
        handGesture = .none
        pinchHeld = false
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        trackingLock.lock()
        let active = handTrackingActive
        trackingLock.unlock()
        guard active else { return }
        handTracker.submit(frame: frame)
    }

    private func setHandTrackingActive(_ active: Bool) {
        trackingLock.lock()
        handTrackingActive = active
        trackingLock.unlock()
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

    private func preloadAssetsIfNeeded() {
        guard loadTask == nil, danceClip == nil else { return }
        statusText = "正在加载古装舞姬…"
        loadTask = Task { [weak self] in
            do {
                let clips = try await HanfuAssetLoader.loadAll()
                guard !Task.isCancelled else { return }
                self?.danceClip = clips.dance
                self?.walkClip = clips.walk
                self?.idleClip = clips.idle
                self?.assetsReady = true
                self?.assetsFailed = false
                self?.refreshStatus()
            } catch {
                guard !Task.isCancelled else { return }
                self?.assetsFailed = true
                self?.assetsReady = false
                self?.statusText = "古装舞姬资源加载失败"
            }
        }
    }

    private func runConfiguration() {
        guard let arView else { return }
        var config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        config.isLightEstimationEnabled = true
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        HandOcclusionSupport.applyPersonSegmentation(to: &config, enabled: occlusionEnabled)
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        arView.session.delegate = self
        HandOcclusionSupport.applyRenderOptions(on: arView, enabled: occlusionEnabled)
        sessionStarted = true
        applySceneUnderstanding()
        handTracker.prepareEngineIfNeeded()
        handTracker.setEnabled(handGestureEnabled)
        if isLocked {
            setHandTrackingActive(handGestureEnabled)
        }
        refreshStatus()
    }

    private func applySceneUnderstanding() {
        guard let arView else { return }
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            arView.environment.sceneUnderstanding.options.insert(.collision)
            arView.environment.sceneUnderstanding.options.remove(.receivesLighting)
            if occlusionEnabled {
                arView.environment.sceneUnderstanding.options.insert(.occlusion)
            } else {
                arView.environment.sceneUnderstanding.options.remove(.occlusion)
            }
        } else {
            arView.environment.sceneUnderstanding.options.remove([.occlusion, .receivesLighting, .collision])
        }
        arView.environment.sceneUnderstanding.options.remove(.receivesLighting)
    }

    private func applyPersonOcclusion() {
        guard let arView else { return }
        HandOcclusionSupport.applyRenderOptions(on: arView, enabled: occlusionEnabled)
        guard sessionStarted, var config = arView.session.configuration as? ARWorldTrackingConfiguration else { return }
        HandOcclusionSupport.applyPersonSegmentation(to: &config, enabled: occlusionEnabled)
        arView.session.run(config)
        arView.session.delegate = self
        arView.environment.sceneUnderstanding.options.remove(.receivesLighting)
    }

    private func updateHandOccluder(in arView: ARView) {
        let perched = handController.state == .perched
        guard occlusionEnabled, handGestureEnabled, !perched, latestHand.detected, let pose = latestHand.occluderPose else {
            handOccluder?.hide()
            return
        }
        handOccluder?.update(
            pose: pose,
            cameraPosition: arView.cameraTransform.translation,
            nudgeTowardCamera: false
        )
    }

    private func refreshStatus() {
        if cameraDenied {
            statusText = "需要相机权限以识别桌面"
            return
        }
        if assetsFailed {
            statusText = "古装舞姬资源加载失败"
            return
        }
        if !assetsReady {
            statusText = "正在加载古装舞姬…"
            return
        }
        if let interactionHint, isLocked, handGestureEnabled {
            statusText = interactionHint
            return
        }
        if isLocked {
            if lidarSupported {
                statusText = occlusionEnabled ? "古装舞姬已锁定 · 遮挡开" : "古装舞姬已锁定 · LiDAR 避障"
            } else {
                statusText = "古装舞姬已锁定"
            }
        } else {
            statusText = "对准桌面点击固定平面"
        }
    }

    private func tick(deltaTime: Float) {
        guard let arView else { return }
        let dt = min(max(deltaTime, 0), 0.05)
        sessionElapsed += dt
        viewportSize = arView.bounds.size
        if let frame = arView.session.currentFrame {
            let depth = currentDancerDepth(frame: frame)
            handTracker.updateViewport(viewportSize, fallbackDepth: depth)
            if handGestureEnabled, isLocked {
                handTracker.submit(frame: frame)
            }
        } else {
            handTracker.updateViewport(viewportSize, fallbackDepth: 0.45)
        }

        if !isLocked {
            handOccluder?.hide()
            if sessionElapsed >= 0.20 {
                updateReticle(in: arView)
            }
            return
        }

        lockedElapsed += dt
        if lockedElapsed >= 0.35, let frame = arView.session.currentFrame, let anchor = battlefieldAnchor {
            planeTracker.refresh(frame: frame, battlefieldInverse: anchor.transformMatrix(relativeTo: nil).inverse)
        }

        gridClock += dt
        if lockedElapsed >= 0.80, gridClock >= 0.32 {
            gridClock = 0
            rebuildObstacleGrid(arView: arView)
        }

        if handGestureEnabled {
            updateHandInteraction(dt: dt, arView: arView)
        } else {
            director.tick(dt: dt, grid: grid, tracker: planeTracker, cameraXZ: cameraLocalXZ())
            hideGuideRing()
        }
        applyDirectorPose()
        updateShadow()
        updateHandOccluder(in: arView)
        refreshStatus()
    }

    private func updateHandInteraction(dt: Float, arView: ARView) {
        guard let anchor = battlefieldAnchor else { return }
        let feetWorld = worldPoint(fromLocal: director.position, anchor: anchor)
        let bodyWorld = worldPoint(fromLocal: director.position + SIMD3<Float>(0, 0.10, 0), anchor: anchor)
        var observation = HandInteractionObservation()
        observation.handDetected = latestHand.detected
        observation.gesture = latestHand.gesture
        observation.pinchHeld = latestHand.pinchHeld
        observation.pinchWorld = latestHand.pinchWorld
        observation.palmWorld = latestHand.palmWorld
        observation.indexWorld = latestHand.indexWorld
        observation.pinchScreen = latestHand.pinchScreen
        observation.palmScreen = latestHand.palmScreen
        observation.dancerBodyWorld = bodyWorld
        observation.dancerFeetWorld = feetWorld
        observation.dancerBodyScreen = arView.project(bodyWorld)
        if latestHand.gesture == .point, let indexScreen = latestHand.indexScreen {
            observation.pointTargetWorld = pointTarget(from: indexScreen, arView: arView, anchor: anchor)
        }

        let output = handController.tick(
            dt: dt,
            observation: observation,
            currentFeet: feetWorld
        ) { [weak self] drop in
            self?.resolveLanding(from: drop, arView: arView, anchor: anchor) ?? SIMD3<Float>(drop.x, anchor.position(relativeTo: nil).y, drop.z)
        }

        if output.haptic == .grab {
            grabHaptic.impactOccurred()
        } else if output.haptic == .release {
            releaseHaptic.impactOccurred()
        }

        interactionHint = output.hint
        if output.showGuideRing, let guide = output.guideWorld {
            showGuideRing(at: guide, anchor: anchor)
        } else {
            hideGuideRing()
        }

        if output.arrivedAtGuide {
            director.adoptLanding(localPoint(fromWorld: output.feetWorld, anchor: anchor))
            director.setMode(.dance, grid: grid, tracker: planeTracker)
        } else if output.overridePose {
            let local = localPoint(fromWorld: output.feetWorld, anchor: anchor)
            director.position = local
            director.clip = output.clip
            if output.clip == .dance {
                director.facing = SIMD3<Float>(0, 0, 1)
            }
        } else if output.state == .guiding, let guide = output.guideWorld {
            if !director.guiding {
                director.beginGuide(to: localPoint(fromWorld: guide, anchor: anchor), grid: grid, tracker: planeTracker)
            }
            _ = director.tickGuide(dt: dt, grid: grid, tracker: planeTracker)
        } else {
            if director.guiding {
                director.guiding = false
            }
            director.tick(dt: dt, grid: grid, tracker: planeTracker, cameraXZ: cameraLocalXZ())
        }

        if output.state == .roaming, !output.overridePose, director.surfaceY != director.position.y {
            director.position.y = director.surfaceY
        }
    }

    private func updateReticle(in arView: ARView) {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        guard arView.bounds.width > 1, arView.bounds.height > 1 else { return }

        let hits = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
        if let hit = hits.first {
            lastHitTransform = hit.worldTransform
            lastHitResult = hit
            hasPlaneHit = assetsReady
            if let reticle {
                reticle.isEnabled = true
                reticle.setTransformMatrix(hit.worldTransform, relativeTo: nil)
                reticle.position.y += 0.0015
            }
        } else {
            lastHitTransform = nil
            lastHitResult = nil
            hasPlaneHit = false
            reticle?.isEnabled = false
        }
        refreshStatus()
    }

    private func spawnDancer(on anchor: AnchorEntity) {
        installLighting(on: anchor)
        SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)

        let root = Entity()
        root.name = "dancerRoot"
        root.position = .zero
        anchor.addChild(root)
        dancerRoot = root

        let shadow = SoldierFactory.makeShadowDisc(name: "dancerShadow", width: 0.072, depth: 0.050)
        shadow.position = SIMD3<Float>(0, 0.0015, 0)
        anchor.addChild(shadow)
        dancerShadow = shadow

        let ring = ModelEntity(
            mesh: MeshFactory.annulus(innerRadius: 0.018, outerRadius: 0.026),
            materials: [MaterialFactory.transparentUnlit(UIColor(red: 0.42, green: 0.82, blue: 0.66, alpha: 1), opacity: 0.62)]
        )
        ring.name = "guideRing"
        ring.isEnabled = false
        ring.position = SIMD3<Float>(0, 0.002, 0)
        anchor.addChild(ring)
        guideRing = ring

        if let idleClip {
            idleClip.removeFromParent()
            root.addChild(idleClip)
        }
        if let walkClip {
            walkClip.removeFromParent()
            root.addChild(walkClip)
        }
        if let danceClip {
            danceClip.removeFromParent()
            root.addChild(danceClip)
        }

        director.reset()
        director.mode = playMode
        director.beginAfterSpawn(grid: grid, tracker: planeTracker)
        handController.reset()
        activeClip = .idle
        applyDirectorPose()
        updateShadow()
    }

    private func installLighting(on anchor: AnchorEntity) {
        let light = DirectionalLight()
        light.name = "dancerSun"
        light.light.intensity = 2400
        light.light.color = .white
        light.look(at: .zero, from: SIMD3<Float>(0.28, 0.62, 0.34), relativeTo: anchor)
        anchor.addChild(light)
        sunLight = light
    }

    private func applyDirectorPose() {
        guard let dancerRoot else { return }
        dancerRoot.position = director.position
        let flat = SIMD3<Float>(director.facing.x, 0, director.facing.z)
        if simd_length(flat) > 0.0001 {
            let n = simd_normalize(flat)
            dancerRoot.orientation = simd_quatf(angle: atan2(n.x, n.z), axis: SIMD3<Float>(0, 1, 0))
        }
        showClip(director.clip)
    }

    private func updateShadow() {
        guard let dancerShadow else { return }
        let altitude = max(director.position.y - director.surfaceY, 0)
        dancerShadow.position = SIMD3<Float>(director.position.x, director.surfaceY + 0.0015, director.position.z)
        let scale = max(0.38, 1 - altitude * 2.4)
        dancerShadow.scale = SIMD3<Float>(scale, 1, scale)
        dancerShadow.isEnabled = scale > 0.40 || altitude < 0.12
    }

    private func showClip(_ clip: DancerClipState) {
        idleClip?.isEnabled = clip == .idle
        walkClip?.isEnabled = clip == .walk
        danceClip?.isEnabled = clip == .dance
        guard clip != activeClip else { return }
        if let idleClip { HanfuAssetLoader.stopAnimations(on: idleClip) }
        if let walkClip { HanfuAssetLoader.stopAnimations(on: walkClip) }
        if let danceClip { HanfuAssetLoader.stopAnimations(on: danceClip) }
        switch clip {
        case .idle:
            if let idleClip { HanfuAssetLoader.playLoop(on: idleClip) }
        case .walk:
            if let walkClip { HanfuAssetLoader.playLoop(on: walkClip) }
        case .dance:
            if let danceClip { HanfuAssetLoader.playLoop(on: danceClip) }
        }
        activeClip = clip
    }

    private func cameraLocalXZ() -> SIMD2<Float>? {
        guard let arView, let anchor = battlefieldAnchor else { return nil }
        let camera = arView.cameraTransform.translation
        let local = anchor.transformMatrix(relativeTo: nil).inverse * SIMD4<Float>(camera.x, camera.y, camera.z, 1)
        guard local.x.isFinite, local.z.isFinite else { return nil }
        return SIMD2<Float>(local.x, local.z)
    }

    private func currentDancerDepth(frame: ARFrame) -> Float {
        guard let anchor = battlefieldAnchor else { return 0.45 }
        let world = worldPoint(fromLocal: director.position + SIMD3<Float>(0, 0.10, 0), anchor: anchor)
        let camera = frame.camera.transform.columns.3
        let delta = SIMD3<Float>(world.x - camera.x, world.y - camera.y, world.z - camera.z)
        return max(simd_length(delta), 0.12)
    }

    private func pointTarget(from screen: CGPoint, arView: ARView, anchor: AnchorEntity) -> SIMD3<Float>? {
        let hits = arView.raycast(from: screen, allowing: .existingPlaneGeometry, alignment: .horizontal)
        let world: SIMD3<Float>
        if let hit = hits.first {
            world = SIMD3<Float>(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y, hit.worldTransform.columns.3.z)
        } else if let hit = arView.raycast(from: screen, allowing: .estimatedPlane, alignment: .horizontal).first {
            world = SIMD3<Float>(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y, hit.worldTransform.columns.3.z)
        } else {
            return nil
        }
        var local = localPoint(fromWorld: world, anchor: anchor)
        if !planeTracker.containsInset(x: local.x, z: local.z) || grid.isBlocked(x: local.x, z: local.z) {
            local = grid.nearestFree(to: local)
        }
        local.y = director.surfaceY
        return worldPoint(fromLocal: local, anchor: anchor)
    }

    private func resolveLanding(from drop: SIMD3<Float>, arView: ARView, anchor: AnchorEntity) -> SIMD3<Float> {
        if let screen = arView.project(drop) {
            let planeHits = arView.raycast(from: screen, allowing: .existingPlaneGeometry, alignment: .horizontal)
            if let hit = planeHits.first {
                let world = SIMD3<Float>(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y, hit.worldTransform.columns.3.z)
                if world.y <= drop.y + 0.02 {
                    return world
                }
            }
            if let meshHit = arView.hitTest(screen, types: []).first {
                _ = meshHit
            }
        }

        if let frame = arView.session.currentFrame {
            var bestY = -Float.greatestFiniteMagnitude
            var found = false
            var best = drop
            let inv = anchor.transformMatrix(relativeTo: nil).inverse
            let localDrop = inv * SIMD4<Float>(drop.x, drop.y, drop.z, 1)
            for case let mesh as ARMeshAnchor in frame.anchors {
                let source = mesh.geometry.vertices
                let descriptor = ARMeshVertexReader.Source(
                    count: source.count,
                    stride: source.stride,
                    offset: source.offset,
                    bufferLength: source.buffer.length
                )
                let points = ARMeshVertexReader.copyVertices(
                    source: descriptor,
                    bytes: source.buffer.contents(),
                    maxSamples: 220
                )
                for point in points {
                    let world4 = mesh.transform * SIMD4<Float>(point.x, point.y, point.z, 1)
                    let local = inv * world4
                    let dx = local.x - localDrop.x
                    let dz = local.z - localDrop.z
                    if dx * dx + dz * dz < 0.0036, local.y <= localDrop.y + 0.01, local.y > bestY {
                        bestY = local.y
                        best = SIMD3<Float>(world4.x, world4.y, world4.z)
                        found = true
                    }
                }
            }
            if found {
                return best
            }
        }

        var local = localPoint(fromWorld: drop, anchor: anchor)
        local.y = 0
        if !planeTracker.containsInset(x: local.x, z: local.z) {
            local = grid.nearestFree(to: local)
            local.y = 0
        }
        return worldPoint(fromLocal: local, anchor: anchor)
    }

    private func showGuideRing(at world: SIMD3<Float>, anchor: AnchorEntity) {
        guard let guideRing else { return }
        let local = localPoint(fromWorld: world, anchor: anchor)
        guideRing.isEnabled = true
        guideRing.position = SIMD3<Float>(local.x, director.surfaceY + 0.002, local.z)
    }

    private func hideGuideRing() {
        guideRing?.isEnabled = false
    }

    private func worldPoint(fromLocal local: SIMD3<Float>, anchor: AnchorEntity) -> SIMD3<Float> {
        let world = anchor.transformMatrix(relativeTo: nil) * SIMD4<Float>(local.x, local.y, local.z, 1)
        return SIMD3<Float>(world.x, world.y, world.z)
    }

    private func localPoint(fromWorld world: SIMD3<Float>, anchor: AnchorEntity) -> SIMD3<Float> {
        let local = anchor.transformMatrix(relativeTo: nil).inverse * SIMD4<Float>(world.x, world.y, world.z, 1)
        return SIMD3<Float>(local.x, local.y, local.z)
    }

    private func rebuildObstacleGrid(arView: ARView) {
        SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)

        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh),
              let anchor = battlefieldAnchor,
              let frame = arView.session.currentFrame else { return }
        let inv = anchor.transformMatrix(relativeTo: nil).inverse

        for case let mesh as ARMeshAnchor in frame.anchors {
            let source = mesh.geometry.vertices
            let descriptor = ARMeshVertexReader.Source(
                count: source.count,
                stride: source.stride,
                offset: source.offset,
                bufferLength: source.buffer.length
            )
            let points = ARMeshVertexReader.copyVertices(
                source: descriptor,
                bytes: source.buffer.contents(),
                maxSamples: 180
            )
            for point in points {
                let world4 = mesh.transform * SIMD4<Float>(point.x, point.y, point.z, 1)
                let local4 = inv * world4
                if local4.y >= 0.035 && local4.y < 0.35 && abs(local4.x) <= BattleGrid.extent && abs(local4.z) <= BattleGrid.extent {
                    grid.markObstacle(localX: local4.x, localZ: local4.z, inflate: 1)
                }
            }
        }

        if grid.walkableFraction() < 0.25 {
            SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)
        }
    }

    private func clearStage() {
        if let idleClip {
            HanfuAssetLoader.stopAnimations(on: idleClip)
            idleClip.removeFromParent()
        }
        if let walkClip {
            HanfuAssetLoader.stopAnimations(on: walkClip)
            walkClip.removeFromParent()
        }
        if let danceClip {
            HanfuAssetLoader.stopAnimations(on: danceClip)
            danceClip.removeFromParent()
        }
        if let anchor = battlefieldAnchor {
            arView?.scene.removeAnchor(anchor)
        }
        battlefieldAnchor = nil
        dancerRoot = nil
        dancerShadow = nil
        guideRing = nil
        handOccluder?.hide()
        sunLight = nil
        grid.reset()
        planeTracker.reset()
        director.reset()
        handController.reset()
        interactionHint = nil
        activeClip = .idle
        lockedElapsed = 0
        gridClock = 0
    }
}
