import ARKit
import AVFoundation
import Combine
import RealityKit
import UIKit
import simd

@MainActor
final class SlapSession: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isLocked = false
    @Published var hasPlaneHit = false
    @Published var assetsReady = false
    @Published var assetsFailed = false
    @Published var statusText = "正在加载半身模型…"
    @Published var cameraDenied = false
    @Published var handGestureEnabled = true
    @Published var soundEnabled = true
    @Published var handOcclusionEnabled = true
    @Published var combo = 0
    @Published var handDetected = false
    @Published var handIndicatorPoint: CGPoint?
    @Published var handGesture: HandGestureKind = .none
    @Published var pinchHeld = false
    @Published var slapFlashDirection: SlapSwipeDirection?
    @Published var handStatus = "手: 未检测到"

    private weak var arView: ARView?
    private var stageAnchor: AnchorEntity?
    private var reticle: ModelEntity?
    private var bust: SlapBustRig?
    private var shadow: ModelEntity?
    private var handOccluder: HandOcclusionRig?
    private var handOccluderAnchor: AnchorEntity?
    private var slapSweepClock: Float = 0
    private var lastPalmScreen: CGPoint?
    private var swipePalmScreen: CGPoint?
    private var lastPalmTime: CFTimeInterval = 0
    private var lastSwipeSpeed: Float = 0
    private var lastAnimationTickAt: CFTimeInterval = 0
    private var lastARFrameTimestamp: TimeInterval = 0
    private var lastHitTransform: simd_float4x4?
    private var updateSubscription: (any Cancellable)?
    private var sessionStarted = false
    private var sessionElapsed: Float = 0
    private var loadTask: Task<Void, Never>?
    private var bustPrototype: Entity?
    private var detector = SlapSwipeDetector()
    private var lidarDetector = LiDARSwipeDetector()
    private var rescueDetector = FastSwipeRescueDetector()
    private var lastVisionHandAt: CFTimeInterval = 0
    private var lastVisionVX: Float = 0
    private var lastHandSeenAt: CFTimeInterval = 0
    private var lastCameraTransform: simd_float4x4?
    private var lastCameraTime: TimeInterval = 0
    nonisolated(unsafe) private var rescueArmed = false
    nonisolated(unsafe) private var rescueBusy = false
    private let rescueQueue = DispatchQueue(label: "com.zhting.tabletopbattlear.fast-swipe", qos: .userInitiated)
    private var latestHand = TrackedHandSample()
    private var slapFlashClock: Float = 0
    private let lidarQueue = DispatchQueue(label: "com.zhting.tabletopbattlear.lidar-slap", qos: .userInitiated)
    nonisolated(unsafe) private var lidarBusy = false
    nonisolated(unsafe) private var latestFaceROI = CGRect(x: 0.28, y: 0.22, width: 0.44, height: 0.50)
    nonisolated(unsafe) private var latestDisplayTransform = CGAffineTransform.identity
    nonisolated(unsafe) private var latestBustDistance: Float = 0.42
    nonisolated(unsafe) private var lidarArmed = false
    private var viewportSize = CGSize(width: 390, height: 844)
    private var faceBox = CGRect(x: 120, y: 260, width: 150, height: 170)
    private var comboClock: Float = 0
    private var feedbackClock: Float = 0
    private var feedbackText: String?
    private let audio = SlapAudioEngine()
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let heavyHaptic = UIImpactFeedbackGenerator(style: .heavy)
    nonisolated(unsafe) private let handTracker = HandInteractionTracker()
    private let trackingLock = NSLock()
    nonisolated(unsafe) private var handTrackingActive = false

    func attach(arView: ARView) {
        self.arView = arView
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
        arView.renderOptions.insert(.disableMotionBlur)
        arView.environment.background = .cameraFeed()
        arView.debugOptions = []

        let reticleEntity = ModelEntity(
            mesh: MeshFactory.annulus(innerRadius: 0.016, outerRadius: 0.024),
            materials: [MaterialFactory.transparentUnlit(UIColor(red: 0.96, green: 0.62, blue: 0.42, alpha: 1), opacity: 0.74)]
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
        HandOcclusionSupport.applyRenderOptions(on: arView, enabled: handOcclusionEnabled)

        handTracker.onSample = { [weak self] sample in
            guard let self else { return }
            self.latestHand = sample
            self.handDetected = sample.detected
            self.handIndicatorPoint = sample.detected ? (sample.palmScreen ?? sample.cursorScreen ?? sample.indexScreen) : nil
            self.handGesture = sample.gesture
            self.pinchHeld = sample.pinchHeld
            if sample.detected {
                self.lastHandSeenAt = CACurrentMediaTime()
                self.lastVisionHandAt = self.lastHandSeenAt
                self.lastVisionVX = self.lastSwipeSpeed
            } else {
                self.handOccluder?.hide()
            }
            self.updateSwipeSpeed(from: sample)
            self.handStatus = HandStatusCopy.text(
                enabled: self.handGestureEnabled,
                sample: sample,
                swipeSpeed: self.lastSwipeSpeed
            )
        }

        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tickFromDriver(deltaTime: Float(event.deltaTime))
        }
    }

    func startAfterInterfaceAppears() {
        preloadBustIfNeeded()
        startSessionIfNeeded()
        audio.start()
        audio.setEnabled(soundEnabled)
        lightHaptic.prepare()
        mediumHaptic.prepare()
        heavyHaptic.prepare()
        handTracker.prepareEngineIfNeeded()
        handTracker.setEnabled(handGestureEnabled)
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
        guard !isLocked, assetsReady, let transform = lastHitTransform, let arView else { return }
        clearStage()

        let anchor = AnchorEntity(world: transform)
        anchor.name = "slapAnchor"
        arView.scene.addAnchor(anchor)
        stageAnchor = anchor
        spawnBust(on: anchor)
        isLocked = true
        hasPlaneHit = false
        reticle?.isEnabled = false
        setHandTrackingActive(handGestureEnabled)
        setLiDARArmed(false)
        setRescueArmed(handGestureEnabled)
        refreshStatus()
    }

    func relock() {
        clearStage()
        isLocked = false
        lastHitTransform = nil
        hasPlaneHit = false
        setHandTrackingActive(false)
        setLiDARArmed(false)
        setRescueArmed(false)
        handOccluder?.hide()
        refreshStatus()
    }

    func toggleHandGesture() {
        handGestureEnabled.toggle()
        handTracker.setEnabled(handGestureEnabled)
        setHandTrackingActive(handGestureEnabled && isLocked)
        setLiDARArmed(false)
        setRescueArmed(handGestureEnabled && isLocked)
        if !handGestureEnabled {
            latestHand = TrackedHandSample()
            handDetected = false
            handIndicatorPoint = nil
            handGesture = .none
            pinchHeld = false
            lastSwipeSpeed = 0
            handStatus = HandStatusCopy.text(enabled: false, sample: TrackedHandSample())
            detector.reset()
            lidarDetector.reset()
            rescueDetector.reset()
            handOccluder?.hide()
        }
        refreshStatus()
    }

    func toggleHandOcclusion() {
        handOcclusionEnabled.toggle()
        applyPersonOcclusion()
        if !handOcclusionEnabled {
            handOccluder?.hide()
        }
        refreshStatus()
    }

    func toggleSound() {
        soundEnabled.toggle()
        audio.setEnabled(soundEnabled)
        refreshStatus()
    }

    func resetBust() {
        combo = 0
        comboClock = 0
        feedbackClock = 0
        feedbackText = nil
        detector.reset()
        lidarDetector.reset()
        rescueDetector.reset()
        slapFlashDirection = nil
        bust?.resetLook()
        handOccluder?.hide()
        refreshStatus()
    }

    func handleScreenSwipe(start: CGPoint, translation: CGPoint, velocity: CGPoint) {
        guard isLocked else { return }
        let speed = Float(hypot(velocity.x, velocity.y) / max(viewportSize.width, 1))
        let hitFace = faceBox.insetBy(dx: -48, dy: -36).contains(start)
            || faceBox.insetBy(dx: -48, dy: -36).contains(CGPoint(x: start.x + translation.x, y: start.y + translation.y))
        if detector.isCoolingDown || lidarDetector.isCoolingDown { return }
        if let event = detector.screenSwipe(dx: translation.x, dy: translation.y, speed: max(speed, 1.0), hitFace: hitFace) {
            applySlap(event)
        }
    }

    func shutdown() {
        setHandTrackingActive(false)
        setLiDARArmed(false)
        setRescueArmed(false)
        handOccluder?.hide()
        handTracker.shutdown()
        audio.stop()
        loadTask?.cancel()
        loadTask = nil
        bustPrototype = nil
        assetsReady = false
        updateSubscription?.cancel()
        updateSubscription = nil
        clearStage()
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
        handGesture = .none
        pinchHeld = false
        slapFlashDirection = nil
        combo = 0
        feedbackText = nil
        handStatus = "手: 未检测到"
        lastSwipeSpeed = 0
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        trackingLock.lock()
        let active = handTrackingActive
        let lidarOn = lidarArmed
        let rescueOn = rescueArmed
        let roi = latestFaceROI
        let bustDistance = latestBustDistance
        let displayTransform = latestDisplayTransform
        trackingLock.unlock()
        if active {
            handTracker.submit(frame: frame)
        }
        if rescueOn {
            submitRescue(frame: frame, roi: roi, bustDistance: bustDistance, displayTransform: displayTransform)
        }
        let timestamp = frame.timestamp
        Task { @MainActor in
            self.tickFromARFrame(timestamp: timestamp)
        }
        guard lidarOn else { return }
        submitLiDAR(frame: frame, roi: roi, bustDistance: bustDistance, displayTransform: displayTransform)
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

    private func setHandTrackingActive(_ active: Bool) {
        trackingLock.lock()
        handTrackingActive = active
        trackingLock.unlock()
    }

    private func setLiDARArmed(_ armed: Bool) {
        trackingLock.lock()
        lidarArmed = armed
        trackingLock.unlock()
    }

    private func setRescueArmed(_ armed: Bool) {
        trackingLock.lock()
        rescueArmed = armed
        trackingLock.unlock()
    }

    nonisolated private func submitLiDAR(
        frame: ARFrame,
        roi: CGRect,
        bustDistance: Float,
        displayTransform: CGAffineTransform
    ) {
        trackingLock.lock()
        if lidarBusy {
            trackingLock.unlock()
            return
        }
        lidarBusy = true
        trackingLock.unlock()

        let depthSource = frame.sceneDepth ?? frame.smoothedSceneDepth
        guard let depthMap = depthSource?.depthMap,
              let depthCopy = HandInteractionTracker.copyPixelBuffer(depthMap) else {
            trackingLock.lock()
            lidarBusy = false
            trackingLock.unlock()
            return
        }
        let time = frame.timestamp
        lidarQueue.async { [weak self] in
            guard let self else { return }
            let sample = LiDARSwipeDetector.downsample(depthMap: depthCopy)
            DispatchQueue.main.async {
                self.trackingLock.lock()
                self.lidarBusy = false
                self.trackingLock.unlock()
                guard let sample else { return }
                if let event = self.lidarDetector.update(
                    sample: sample,
                    roi: roi,
                    bustDistance: bustDistance,
                    time: time,
                    displayTransform: displayTransform
                ) {
                    self.applySlap(event)
                }
            }
        }
    }

    nonisolated private func submitRescue(
        frame: ARFrame,
        roi: CGRect,
        bustDistance: Float,
        displayTransform: CGAffineTransform
    ) {
        trackingLock.lock()
        if rescueBusy {
            trackingLock.unlock()
            return
        }
        rescueBusy = true
        trackingLock.unlock()

        guard let imageCopy = HandInteractionTracker.copyPixelBuffer(frame.capturedImage) else {
            trackingLock.lock()
            rescueBusy = false
            trackingLock.unlock()
            return
        }
        let depthSource = frame.sceneDepth ?? frame.smoothedSceneDepth
        let depthCopy = depthSource.flatMap { HandInteractionTracker.copyPixelBuffer($0.depthMap) }
        let time = frame.timestamp
        let cameraTransform = frame.camera.transform
        rescueQueue.async { [weak self] in
            guard let self else { return }
            let luma = FastSwipeRescueDetector.downsampleLuma(pixelBuffer: imageCopy)
            let depth = depthCopy.flatMap { LiDARSwipeDetector.downsample(depthMap: $0) }
            DispatchQueue.main.async {
                self.trackingLock.lock()
                self.rescueBusy = false
                self.trackingLock.unlock()
                guard let luma else { return }
                let speeds = self.cameraSpeeds(transform: cameraTransform, time: time)
                let handoff = CACurrentMediaTime() - self.lastVisionHandAt <= 0.45
                if let event = self.rescueDetector.update(
                    luma: luma,
                    depth: depth,
                    roi: roi,
                    bustDistance: bustDistance,
                    cameraAngularSpeed: speeds.angular,
                    cameraLinearSpeed: speeds.linear,
                    time: time,
                    visionHandoff: handoff,
                    lastVisionVX: abs(self.lastVisionVX) >= 0.35 ? self.lastVisionVX : nil,
                    displayTransform: displayTransform
                ) {
                    if !self.detector.isCoolingDown {
                        self.applySlap(event)
                    }
                }
            }
        }
    }

    private func cameraSpeeds(transform: simd_float4x4, time: TimeInterval) -> (angular: Float, linear: Float) {
        defer {
            lastCameraTransform = transform
            lastCameraTime = time
        }
        guard let lastCameraTransform, lastCameraTime > 0 else { return (0, 0) }
        let dt = Float(max(time - lastCameraTime, 0.001))
        let lastPos = SIMD3<Float>(lastCameraTransform.columns.3.x, lastCameraTransform.columns.3.y, lastCameraTransform.columns.3.z)
        let pos = SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        let linear = simd_length(pos - lastPos) / dt
        let lastQ = simd_quatf(lastCameraTransform)
        let currentQ = simd_quatf(transform)
        let delta = currentQ * lastQ.inverse
        let angular = abs(delta.angle) / dt
        return (angular, linear)
    }

    private func runConfiguration() {
        guard let arView else { return }
        var config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        config.isLightEstimationEnabled = true
        // Do not reconstruct a LiDAR world mesh in the slap scene. Moving hands
        // get baked into that mesh and leave a jagged hole for ~0.5s.
        config.sceneReconstruction = []
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        }
        HandOcclusionSupport.applyPersonSegmentation(to: &config, enabled: false)
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        arView.session.delegate = self
        HandOcclusionSupport.applyRenderOptions(on: arView, enabled: false)
        sessionStarted = true
        applySceneUnderstanding()
        refreshStatus()
    }

    static let usesLiDARMeshOcclusion = false

    private func applySceneUnderstanding() {
        guard let arView else { return }
        arView.environment.sceneUnderstanding.options.remove([.occlusion, .receivesLighting, .collision])
    }

    private func applyPersonOcclusion() {
        guard let arView else { return }
        HandOcclusionSupport.applyRenderOptions(on: arView, enabled: false)
        guard sessionStarted, var config = arView.session.configuration as? ARWorldTrackingConfiguration else { return }
        config.sceneReconstruction = []
        HandOcclusionSupport.applyPersonSegmentation(to: &config, enabled: false)
        arView.session.run(config)
        arView.session.delegate = self
        applySceneUnderstanding()
    }

    private func tickFromARFrame(timestamp: TimeInterval) {
        let dt: Float
        if lastARFrameTimestamp > 0 {
            dt = Float(timestamp - lastARFrameTimestamp)
        } else {
            dt = 1.0 / 60.0
        }
        lastARFrameTimestamp = timestamp
        tickFromDriver(deltaTime: dt)
    }

    private func tickFromDriver(deltaTime: Float) {
        let now = CACurrentMediaTime()
        if lastAnimationTickAt > 0, now - lastAnimationTickAt < 0.008 {
            return
        }
        lastAnimationTickAt = now
        tick(deltaTime: deltaTime)
    }

    private func tick(deltaTime: Float) {
        guard let arView else { return }
        let dt = deltaTime.isFinite ? min(max(deltaTime, 0.001), 0.05) : 0.016
        sessionElapsed += dt
        viewportSize = arView.bounds.size
        detector.tickCooldown(dt: dt)
        lidarDetector.tickCooldown(dt: dt)
        rescueDetector.tickCooldown(dt: dt)
        if slapFlashClock > 0 {
            slapFlashClock -= dt
            if slapFlashClock <= 0 {
                slapFlashDirection = nil
            }
        }
        if slapSweepClock > 0 {
            slapSweepClock -= dt
        }

        if let frame = arView.session.currentFrame {
            handTracker.updateViewport(viewportSize, fallbackDepth: currentBustDepth(frame: frame))
            if handGestureEnabled, isLocked {
                handTracker.submit(frame: frame)
            }
        } else {
            handTracker.updateViewport(viewportSize, fallbackDepth: 0.42)
        }

        if lastHandSeenAt > 0, CACurrentMediaTime() - lastHandSeenAt > 0.08, !latestHand.detected {
            handOccluder?.hide()
        }

        if !isLocked {
            handOccluder?.hide()
            if sessionElapsed >= 0.20 {
                updateReticle(in: arView)
            }
            return
        }

        faceCamera()
        updateFaceBox(in: arView)
        bust?.tick(dt: dt)
        updateHandOccluder(in: arView)

        if comboClock > 0 {
            comboClock -= dt
            if comboClock <= 0 {
                combo = 0
            }
        }
        if feedbackClock > 0 {
            feedbackClock -= dt
            if feedbackClock <= 0 {
                feedbackText = nil
            }
        }

        if handGestureEnabled {
            let time = CACurrentMediaTime()
            if !detector.isCoolingDown, !lidarDetector.isCoolingDown, !rescueDetector.isCoolingDown, let event = detector.updateHand(
                palm: latestHand.detected ? latestHand.palmScreen : nil,
                viewport: viewportSize,
                faceBox: faceBox,
                time: time
            ) {
                applySlap(event)
            }
        }

        refreshStatus()
    }

    private func applySlap(_ event: SlapEvent) {
        detector.beginCooldown()
        lidarDetector.beginCooldown()
        rescueDetector.beginCooldown()
        combo += 1
        slapFlashDirection = event.direction
        slapFlashClock = 0.22
        comboClock = 1.45
        slapSweepClock = 0.16
        bust?.applySlap(event, combo: combo)
        audio.playSlap(event.force, speedFactor: event.speedFactor)
        switch event.force {
        case .light: lightHaptic.impactOccurred()
        case .medium: mediumHaptic.impactOccurred()
        case .heavy: heavyHaptic.impactOccurred()
        }
        feedbackText = hudFeedback(for: event)
        feedbackClock = 1.15
        refreshStatus()
    }

    private func hudFeedback(for event: SlapEvent) -> String {
        let base = event.force.hudName.hasSuffix("！") ? String(event.force.hudName.dropLast()) : event.force.hudName
        if combo >= 2 {
            return "\(base)！连击 x\(combo)"
        }
        return event.force == .heavy ? "暴击！" : "\(base)！"
    }

    private func refreshStatus() {
        if cameraDenied {
            statusText = "需要相机权限以识别桌面"
            return
        }
        if assetsFailed {
            statusText = "半身模型加载失败"
            return
        }
        if !assetsReady {
            statusText = "正在加载半身模型…"
            return
        }
        if let feedbackText, isLocked {
            statusText = feedbackText
            return
        }
        if isLocked {
            statusText = "挥手左右扇耳光"
        } else {
            statusText = "对准桌面点击固定平面"
        }
    }

    private func updateReticle(in arView: ARView) {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        guard arView.bounds.width > 1, arView.bounds.height > 1 else { return }
        let hits = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
        if let hit = hits.first {
            lastHitTransform = hit.worldTransform
            hasPlaneHit = assetsReady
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

    private func spawnBust(on anchor: AnchorEntity) {
        let light = DirectionalLight()
        light.name = "slapSun"
        light.light.intensity = 2600
        light.light.color = .white
        light.look(at: .zero, from: SIMD3<Float>(0.22, 0.58, 0.36), relativeTo: anchor)
        anchor.addChild(light)

        guard let bustPrototype else { return }
        let rig = SlapBustRig.make(model: bustPrototype.clone(recursive: true))
        rig.root.position = .zero
        anchor.addChild(rig.root)
        bust = rig

        let disc = SoldierFactory.makeShadowDisc(name: "slapShadow", width: 0.20, depth: 0.12)
        disc.position = SIMD3<Float>(0, 0.0015, 0)
        anchor.addChild(disc)
        shadow = disc

        detector.reset()
        combo = 0
        comboClock = 0
        feedbackText = nil
        faceCamera()
    }

    private func preloadBustIfNeeded() {
        guard loadTask == nil, bustPrototype == nil else { return }
        statusText = "正在加载半身模型…"
        loadTask = Task { [weak self] in
            do {
                let model = try await SlapBustAssetLoader.loadPrototype()
                guard !Task.isCancelled else { return }
                self?.bustPrototype = model
                self?.assetsReady = true
                self?.assetsFailed = false
                self?.refreshStatus()
            } catch {
                guard !Task.isCancelled else { return }
                self?.assetsFailed = true
                self?.assetsReady = false
                self?.statusText = "半身模型加载失败"
            }
        }
    }

    private func faceCamera() {
        guard let arView, let bust else { return }
        let camera = arView.cameraTransform.translation
        let pos = bust.root.position(relativeTo: nil)
        let dx = camera.x - pos.x
        let dz = camera.z - pos.z
        if dx * dx + dz * dz > 0.0001 {
            bust.root.orientation = simd_quatf(angle: atan2(dx, dz), axis: SIMD3<Float>(0, 1, 0))
        }
    }

    private func updateFaceBox(in arView: ARView) {
        guard let bust, let projected = arView.project(bust.headWorldPosition()) else { return }
        faceBox = CGRect(x: projected.x - 78, y: projected.y - 86, width: 156, height: 172)
        let viewport = arView.bounds.size
        if viewport.width > 1, viewport.height > 1, let frame = arView.session.currentFrame {
            let displayTransform = frame.displayTransform(for: .portrait, viewportSize: viewport)
            trackingLock.lock()
            latestDisplayTransform = displayTransform
            trackingLock.unlock()
            let inverse = displayTransform.inverted()
            let corners = [
                CGPoint(x: faceBox.minX / viewport.width, y: faceBox.minY / viewport.height),
                CGPoint(x: faceBox.maxX / viewport.width, y: faceBox.minY / viewport.height),
                CGPoint(x: faceBox.minX / viewport.width, y: faceBox.maxY / viewport.height),
                CGPoint(x: faceBox.maxX / viewport.width, y: faceBox.maxY / viewport.height)
            ].map { $0.applying(inverse) }
            let xs = corners.map(\.x)
            let ys = corners.map(\.y)
            if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() {
                let roi = CGRect(x: minX, y: minY, width: max(maxX - minX, 0.08), height: max(maxY - minY, 0.08))
                    .insetBy(dx: -0.06, dy: -0.06)
                trackingLock.lock()
                latestFaceROI = roi
                trackingLock.unlock()
            }
        }
    }

    private func updateHandOccluder(in arView: ARView) {
        guard handOcclusionEnabled, handGestureEnabled, latestHand.detected, let pose = latestHand.occluderPose else {
            handOccluder?.hide()
            lastPalmScreen = latestHand.palmScreen
            return
        }
        let sweeping = slapSweepActive()
        handOccluder?.update(
            pose: pose,
            cameraPosition: arView.cameraTransform.translation,
            nudgeTowardCamera: sweeping
        )
        lastPalmScreen = latestHand.palmScreen
    }

    private func updateSwipeSpeed(from sample: TrackedHandSample) {
        let now = CACurrentMediaTime()
        defer {
            lastPalmTime = now
        }
        guard sample.detected, let palm = sample.palmScreen, let swipePalmScreen, lastPalmTime > 0 else {
            lastSwipeSpeed = 0
            swipePalmScreen = sample.palmScreen
            return
        }
        let dt = Float(max(now - lastPalmTime, 0.001))
        lastSwipeSpeed = Float((palm.x - swipePalmScreen.x) / max(viewportSize.width, 1)) / dt
        self.swipePalmScreen = palm
    }

    private func slapSweepActive() -> Bool {
        if slapSweepClock > 0 { return true }
        guard let palm = latestHand.palmScreen, faceBox.insetBy(dx: -28, dy: -20).contains(palm) else {
            return false
        }
        guard let lastPalmScreen else { return false }
        let dx = abs(palm.x - lastPalmScreen.x)
        return dx > 10
    }

    private func currentBustDepth(frame: ARFrame) -> Float {
        guard let bust else { return 0.42 }
        let world = bust.headWorldPosition()
        let camera = frame.camera.transform.columns.3
        let delta = SIMD3<Float>(world.x - camera.x, world.y - camera.y, world.z - camera.z)
        let distance = max(simd_length(delta), 0.12)
        trackingLock.lock()
        latestBustDistance = distance
        trackingLock.unlock()
        return distance
    }

    private func clearStage() {
        if let anchor = stageAnchor {
            arView?.scene.removeAnchor(anchor)
        }
        stageAnchor = nil
        bust = nil
        shadow = nil
        handOccluder?.hide()
        slapSweepClock = 0
        lastPalmScreen = nil
        detector.reset()
        rescueDetector.reset()
        lastCameraTransform = nil
        combo = 0
        comboClock = 0
        feedbackClock = 0
        feedbackText = nil
    }
}
