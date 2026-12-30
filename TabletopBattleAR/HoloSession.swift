import ARKit
import AVFoundation
import Combine
import CoreGraphics
import RealityKit
import UIKit
import simd

@MainActor
final class HoloSession: NSObject, ObservableObject, ARSessionDelegate {
    @Published var statusText = "伸出手掌展开全息投影"
    @Published var handStatus = "手: 未检测到"
    @Published var cameraDenied = false
    @Published var currentTab: HoloTab = .watch
    @Published var selectedChannelIndex = 0
    @Published var castedChannelIndex: Int? = nil
    @Published var isDeployed = false
    @Published var pinnedInSpace = false
    @Published var soundEnabled = true
    @Published var handGestureEnabled = true
    @Published var handDetected = false
    @Published var handIndicatorPoint: CGPoint?
    @Published var handGesture: HandGestureKind = .none
    @Published var pinchHeld = false
    @Published var activePose: HoloHandPoseKind = .none

    private weak var arView: ARView?
    private var stageAnchor: AnchorEntity?
    private var panelRoot: Entity?
    private var panelEntity: ModelEntity?
    private var emitterTop: ModelEntity?
    private var emitterBottom: ModelEntity?
    private var emitterBridge: ModelEntity?
    private var panelTexture: TextureResource?

    private var castAnchor: AnchorEntity?
    private var castPanelEntity: ModelEntity?
    private var castBeamEntity: ModelEntity?
    private var castTexture: TextureResource?
    private var castOpenProgress: Float = 0
    private var castFlyClock: Float = 0
    private var castOriginWorld = SIMD3<Float>.zero
    private var castTargetWorld = SIMD3<Float>.zero
    private var castTargetOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))

    private var updateSubscription: (any Cancellable)?
    private var sessionStarted = false
    private var elapsedTime: Float = 0
    private var frameCounter = 0
    private var deployProgress: Float = 0
    private var tabTransitionFlash: Float = 0
    private var castPulse: Float = 0
    private var scanPoints: Float = 0
    private var scanSweep: Float = 0
    private var attachOnLeftEdge = true
    private var hasSmoothPose = false
    private var smoothPosition = SIMD3<Float>(0, 0, -0.45)
    private var smoothOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    private var feedbackText: String?
    private var feedbackClock: Float = 0

    private var gestureEngine = HoloGestureEngine()
    private var latestHand = TrackedHandSample()
    private var viewportSize = CGSize(width: 390, height: 844)
    private let audio = HoloAudioEngine()
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)

    nonisolated(unsafe) private let handTracker = HandInteractionTracker()
    private let trackingLock = NSLock()
    nonisolated(unsafe) private var handTrackingActive = false

    private let renderQueue = DispatchQueue(label: "com.zhting.tabletopbattlear.holo-render", qos: .userInitiated)
    private var panelRenderBusy = false
    private var castRenderBusy = false
    private var panelRenderClock: Float = 0
    private var castRenderClock: Float = 0

    static let panelWidthMeters: Float = 0.192
    static let panelHeightMeters: Float = 0.108
    static let castWidthMeters: Float = 0.62
    static let castHeightMeters: Float = 0.35

    func attach(arView: ARView) {
        self.arView = arView
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
        arView.renderOptions.insert(.disableMotionBlur)
        arView.environment.background = .cameraFeed()
        arView.debugOptions = []

        buildPanelRig(in: arView)

        handTracker.onSample = { [weak self] sample in
            guard let self else { return }
            self.latestHand = sample
            self.handDetected = sample.detected
            self.handIndicatorPoint = sample.detected ? (sample.cursorScreen ?? sample.palmScreen ?? sample.indexScreen) : nil
            self.handGesture = sample.gesture
            self.pinchHeld = sample.pinchHeld
            if !sample.detected {
                self.activePose = .none
                self.handStatus = self.handGestureEnabled ? "手: 未检测到" : "手势: 关"
            }
        }

        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(deltaTime: Float(event.deltaTime))
        }
    }

    func startAfterInterfaceAppears() {
        audio.start()
        audio.setEnabled(soundEnabled)
        lightHaptic.prepare()
        mediumHaptic.prepare()
        handTracker.prepareEngineIfNeeded()
        handTracker.setEnabled(handGestureEnabled)
        setHandTrackingActive(handGestureEnabled)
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
            statusText = "需要相机权限以展开全息投影"
            return
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    if granted {
                        self?.runConfiguration()
                    } else {
                        self?.cameraDenied = true
                        self?.statusText = "需要相机权限以展开全息投影"
                    }
                }
            }
        default:
            runConfiguration()
        }
    }

    func shutdown() {
        setHandTrackingActive(false)
        handTracker.shutdown()
        audio.stop()
        updateSubscription?.cancel()
        updateSubscription = nil
        if let arView {
            arView.scene.anchors.removeAll()
            arView.session.pause()
        }
        stageAnchor = nil
        panelRoot = nil
        panelEntity = nil
        emitterTop = nil
        emitterBottom = nil
        emitterBridge = nil
        panelTexture = nil
        castAnchor = nil
        castPanelEntity = nil
        castBeamEntity = nil
        castTexture = nil
        arView = nil
        sessionStarted = false
        isDeployed = false
        deployProgress = 0
        castedChannelIndex = nil
        castOpenProgress = 0
        gestureEngine.reset()
    }

    // MARK: - User Actions (Gesture + HUD Fallback)

    func toggleDeploy() {
        if isDeployed {
            triggerRetract()
        } else {
            placeInFrontOfCameraIfNeeded()
            triggerDeploy()
        }
    }

    func cycleTab() {
        if !isDeployed {
            placeInFrontOfCameraIfNeeded()
            triggerDeploy()
        }
        currentTab = currentTab.next()
        tabTransitionFlash = 0.95
        if currentTab == .scan {
            scanPoints = 0
            scanSweep = 0
        }
        audio.play(.tabSwitch)
        lightHaptic.impactOccurred()
        showFeedback("切换模式 · \(currentTab.indexLabel) \(currentTab.title)")
    }

    func selectTab(_ tab: HoloTab) {
        if !isDeployed {
            placeInFrontOfCameraIfNeeded()
            triggerDeploy()
        }
        guard currentTab != tab else { return }
        currentTab = tab
        tabTransitionFlash = 0.95
        if tab == .scan {
            scanPoints = 0
            scanSweep = 0
        }
        audio.play(.tabSwitch)
        lightHaptic.impactOccurred()
        showFeedback("\(tab.indexLabel) // \(tab.title)")
    }

    func nextChannel() {
        if !isDeployed {
            placeInFrontOfCameraIfNeeded()
            triggerDeploy()
        }
        if currentTab != .watch {
            currentTab = .watch
            tabTransitionFlash = 0.7
        }
        let count = HoloVideoChannel.catalog.count
        selectedChannelIndex = (selectedChannelIndex + 1) % count
        audio.play(.tick)
        lightHaptic.impactOccurred()
        let ch = HoloVideoChannel.catalog[selectedChannelIndex]
        showFeedback("频道 · \(ch.title)")
    }

    func previousChannel() {
        if !isDeployed {
            placeInFrontOfCameraIfNeeded()
            triggerDeploy()
        }
        if currentTab != .watch {
            currentTab = .watch
            tabTransitionFlash = 0.7
        }
        let count = HoloVideoChannel.catalog.count
        selectedChannelIndex = (selectedChannelIndex - 1 + count) % count
        audio.play(.tick)
        lightHaptic.impactOccurred()
        let ch = HoloVideoChannel.catalog[selectedChannelIndex]
        showFeedback("频道 · \(ch.title)")
    }

    func castCurrentChannel() {
        guard let arView else { return }
        if !isDeployed {
            placeInFrontOfCameraIfNeeded()
            triggerDeploy()
        }
        let ch = HoloVideoChannel.catalog[selectedChannelIndex]
        castedChannelIndex = selectedChannelIndex
        castPulse = 1.0
        castFlyClock = 0.45
        castOpenProgress = max(castOpenProgress, 0.08)

        let cam = arView.cameraTransform
        let forward = -SIMD3<Float>(cam.matrix.columns.2.x, cam.matrix.columns.2.y, cam.matrix.columns.2.z)
        let up = SIMD3<Float>(cam.matrix.columns.1.x, cam.matrix.columns.1.y, cam.matrix.columns.1.z)
        let targetPos = cam.translation + simd_normalize(forward) * 0.88 + simd_normalize(up) * 0.03

        // Orient spatial theater screen upright facing the viewer
        let flatForward = SIMD3<Float>(cam.translation.x - targetPos.x, 0, cam.translation.z - targetPos.z)
        let yaw = atan2(flatForward.x, flatForward.z)
        castTargetWorld = targetPos
        castTargetOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        castOriginWorld = panelRoot?.position(relativeTo: nil) ?? (cam.translation + simd_normalize(forward) * 0.42)

        ensureCastStage(in: arView)
        audio.play(.cast)
        mediumHaptic.impactOccurred()
        showFeedback("已全息投屏 · \(ch.title)")
    }

    func dismissCast() {
        castedChannelIndex = nil
        castOpenProgress = 0
        castFlyClock = 0
        castPanelEntity?.isEnabled = false
        castBeamEntity?.isEnabled = false
        audio.play(.retract)
        lightHaptic.impactOccurred()
        showFeedback("已收回空间大屏")
    }

    func togglePinInSpace() {
        pinnedInSpace.toggle()
        if pinnedInSpace && !isDeployed {
            placeInFrontOfCameraIfNeeded()
            triggerDeploy()
        }
        lightHaptic.impactOccurred()
        showFeedback(pinnedInSpace ? "全息屏已定住空中" : "已恢复跟随手掌")
    }

    func toggleHandGesture() {
        handGestureEnabled.toggle()
        handTracker.setEnabled(handGestureEnabled)
        setHandTrackingActive(handGestureEnabled)
        if !handGestureEnabled {
            latestHand = TrackedHandSample()
            handDetected = false
            handIndicatorPoint = nil
            activePose = .none
            handStatus = "手势: 关"
        }
        refreshStatus()
    }

    func toggleSound() {
        soundEnabled.toggle()
        audio.setEnabled(soundEnabled)
        refreshStatus()
    }

    func handleScreenSwipe(dx: CGFloat) {
        guard abs(dx) >= 36 else { return }
        if dx < 0 {
            nextChannel()
        } else {
            previousChannel()
        }
    }

    // MARK: - ARSessionDelegate

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        trackingLock.lock()
        let active = handTrackingActive
        trackingLock.unlock()
        if active {
            handTracker.submit(frame: frame)
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.statusText = "AR 会话失败，请重试"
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

    // MARK: - Frame Loop

    private func tick(deltaTime: Float) {
        guard let arView else { return }
        let dt = deltaTime.isFinite ? min(max(deltaTime, 0.001), 0.05) : 0.016
        elapsedTime += dt
        frameCounter += 1
        viewportSize = arView.bounds.size
        handTracker.updateViewport(viewportSize, fallbackDepth: 0.44)

        if feedbackClock > 0 {
            feedbackClock -= dt
            if feedbackClock <= 0 {
                feedbackText = nil
            }
        }
        if tabTransitionFlash > 0 {
            tabTransitionFlash = max(0, tabTransitionFlash - dt * 3.0)
        }
        if castPulse > 0 {
            castPulse = max(0, castPulse - dt * 1.9)
        }

        // Update gesture state machine
        if handGestureEnabled {
            let commands = gestureEngine.update(
                sample: latestHand,
                viewport: viewportSize,
                dt: dt,
                pinnedInSpace: pinnedInSpace
            )
            activePose = gestureEngine.currentPose
            if latestHand.detected {
                handStatus = "手: \(activePose.chineseLabel)"
            } else {
                handStatus = "手: 未检测到"
            }
            for cmd in commands {
                handleGestureCommand(cmd)
            }
        }

        // Smooth deploy / retract progress
        let targetDeploy: Float = isDeployed ? 1.0 : 0.0
        let deploySpeed: Float = isDeployed ? 2.45 : 3.20
        if deployProgress < targetDeploy {
            deployProgress = min(targetDeploy, deployProgress + dt * deploySpeed)
        } else if deployProgress > targetDeploy {
            deployProgress = max(targetDeploy, deployProgress - dt * deploySpeed)
        }

        // Climbing point-cloud scan animation when in SCAN tab
        if currentTab == .scan && isDeployed {
            let targetPts: Float = 98_398
            if scanPoints < targetPts {
                scanPoints = min(targetPts, scanPoints + dt * 52_000)
            }
            scanSweep = (scanSweep + dt * 0.62).truncatingRemainder(dividingBy: 1.0)
        }

        updatePanelTransform(in: arView, dt: dt)
        updateCastStage(dt: dt)

        // Render panel texture at ~18 FPS while visible
        panelRenderClock += dt
        if deployProgress > 0.01, !panelRenderBusy, panelRenderClock >= 0.055 {
            panelRenderClock = 0
            schedulePanelRender()
        }

        // Render spatial cast theater texture at ~15 FPS while active
        if let castedIdx = castedChannelIndex {
            castRenderClock += dt
            if !castRenderBusy, castRenderClock >= 0.066 {
                castRenderClock = 0
                scheduleCastRender(channel: HoloVideoChannel.catalog[castedIdx])
            }
        }

        refreshStatus()
    }

    private func handleGestureCommand(_ cmd: HoloGestureCommand) {
        switch cmd {
        case .deploy:
            triggerDeploy()
        case .retract:
            if !pinnedInSpace {
                triggerRetract()
            }
        case .nextChannel:
            nextChannel()
        case .previousChannel:
            previousChannel()
        case .cycleTab:
            cycleTab()
        case .castCurrent:
            castCurrentChannel()
        }
    }

    private func triggerDeploy() {
        isDeployed = true
        gestureEngine.forceDeployed(true)
        audio.play(.deploy)
        lightHaptic.impactOccurred()
        showFeedback("全息光幕已展开")
    }

    private func triggerRetract() {
        isDeployed = false
        gestureEngine.forceDeployed(false)
        audio.play(.retract)
        lightHaptic.impactOccurred()
        showFeedback("全息光幕已收起")
    }

    // MARK: - 3D Rig & Transforms

    private func buildPanelRig(in arView: ARView) {
        let anchor = AnchorEntity(world: .zero)
        anchor.name = "holoStageAnchor"

        let root = Entity()
        root.name = "holoPanelRoot"

        let panelMesh = Self.doubleSidedPlane(width: Self.panelWidthMeters, height: Self.panelHeightMeters)
        let placeholder = HoloCanvasRenderer.renderPanel(snapshot: makeSnapshot())
        var mat = UnlitMaterial()
        if let placeholder, let tex = try? TextureResource.generate(from: placeholder, withName: "holo-panel-init", options: .init(semantic: .color)) {
            panelTexture = tex
            mat.color = .init(tint: .white, texture: .init(tex))
        } else {
            mat.color = .init(tint: UIColor(red: 0.65, green: 0.85, blue: 1.0, alpha: 0.5))
        }
        mat.blending = .transparent(opacity: .init(floatLiteral: 1))
        if #available(iOS 18.0, *) {
            mat.faceCulling = .none
        }

        let panel = ModelEntity(mesh: panelMesh, materials: [mat])
        panel.name = "holoPanel"
        panel.isEnabled = false
        root.addChild(panel)

        // Two subtle optical emitter rings on the hand-side border (replaces the remote's twin projection lenses)
        let ringMesh = MeshFactory.annulus(innerRadius: 0.0022, outerRadius: 0.0044)
        let ringMat = MaterialFactory.transparentUnlit(UIColor(red: 0.82, green: 0.96, blue: 1.0, alpha: 1), opacity: 0.88)
        let topRing = ModelEntity(mesh: ringMesh, materials: [ringMat])
        topRing.name = "holoEmitterTop"
        topRing.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        topRing.isEnabled = false
        root.addChild(topRing)

        let bottomRing = ModelEntity(mesh: ringMesh, materials: [ringMat])
        bottomRing.name = "holoEmitterBottom"
        bottomRing.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        bottomRing.isEnabled = false
        root.addChild(bottomRing)

        let bridgeMesh = Self.doubleSidedPlane(width: 0.022, height: Self.panelHeightMeters * 0.78)
        let bridgeMat = MaterialFactory.transparentUnlit(UIColor(red: 0.74, green: 0.92, blue: 1.0, alpha: 1), opacity: 0.16)
        let bridge = ModelEntity(mesh: bridgeMesh, materials: [bridgeMat])
        bridge.name = "holoEmitterBridge"
        bridge.isEnabled = false
        root.addChild(bridge)

        anchor.addChild(root)
        arView.scene.addAnchor(anchor)

        stageAnchor = anchor
        panelRoot = root
        panelEntity = panel
        emitterTop = topRing
        emitterBottom = bottomRing
        emitterBridge = bridge
    }

    private func ensureCastStage(in arView: ARView) {
        if castAnchor == nil {
            let anchor = AnchorEntity(world: .zero)
            anchor.name = "holoCastAnchor"

            let mesh = Self.doubleSidedPlane(width: Self.castWidthMeters, height: Self.castHeightMeters)
            var mat = UnlitMaterial()
            mat.color = .init(tint: UIColor(red: 0.72, green: 0.90, blue: 1.0, alpha: 0.85))
            mat.blending = .transparent(opacity: .init(floatLiteral: 1))
            if #available(iOS 18.0, *) {
                mat.faceCulling = .none
            }
            let screen = ModelEntity(mesh: mesh, materials: [mat])
            screen.name = "holoCastScreen"
            anchor.addChild(screen)

            let beamMesh = MeshFactory.cylinder(height: 1.0, radius: 0.004)
            let beamMat = MaterialFactory.transparentUnlit(UIColor(red: 0.76, green: 0.95, blue: 1.0, alpha: 1), opacity: 0.55)
            let beam = ModelEntity(mesh: beamMesh, materials: [beamMat])
            beam.name = "holoCastBeam"
            beam.isEnabled = false
            anchor.addChild(beam)

            arView.scene.addAnchor(anchor)
            castAnchor = anchor
            castPanelEntity = screen
            castBeamEntity = beam
        }
        castPanelEntity?.isEnabled = true
        castPanelEntity?.position = castOriginWorld
        castPanelEntity?.orientation = castTargetOrientation
        castPanelEntity?.scale = SIMD3<Float>(repeating: 0.25)
    }

    private func updatePanelTransform(in arView: ARView, dt: Float) {
        guard let panelRoot, let panelEntity else { return }
        let visible = deployProgress > 0.01
        panelEntity.isEnabled = visible
        emitterTop?.isEnabled = visible
        emitterBottom?.isEnabled = visible
        emitterBridge?.isEnabled = visible

        guard visible else { return }

        let cam = arView.cameraTransform
        let camRight = simd_normalize(SIMD3<Float>(cam.matrix.columns.0.x, cam.matrix.columns.0.y, cam.matrix.columns.0.z))
        let camUp = simd_normalize(SIMD3<Float>(cam.matrix.columns.1.x, cam.matrix.columns.1.y, cam.matrix.columns.1.z))
        let camForward = simd_normalize(-SIMD3<Float>(cam.matrix.columns.2.x, cam.matrix.columns.2.y, cam.matrix.columns.2.z))

        if !pinnedInSpace {
            if latestHand.detected, let palmWorld = latestHand.palmWorld {
                // Clamp hand world point to a comfortable viewing depth range
                let toHand = palmWorld - cam.translation
                let dist = simd_length(toHand)
                let clampedHand: SIMD3<Float>
                if dist.isFinite, dist > 0.05 {
                    let clampedDist = min(max(dist, 0.28), 0.85)
                    clampedHand = cam.translation + (toHand / dist) * clampedDist
                } else {
                    clampedHand = cam.translation + camForward * 0.44
                }

                // Decide side based on hand horizontal screen placement so the projection stays well inside frame
                if let palmScreen = latestHand.palmScreen, viewportSize.width > 1 {
                    let nx = Float(palmScreen.x / viewportSize.width)
                    if nx < 0.56 {
                        attachOnLeftEdge = true
                    } else if nx > 0.64 {
                        attachOnLeftEdge = false
                    }
                }

                let sideSign: Float = attachOnLeftEdge ? 1.0 : -1.0
                let horizontalOffset = sideSign * (Self.panelWidthMeters * 0.5 + 0.048)
                let targetPos = clampedHand + camRight * horizontalOffset + camUp * 0.012

                // Build orientation facing camera + live hand roll / tilt / turn perspective
                let t = gestureEngine.telemetry
                let baseRot = cam.rotation
                let rollQ = simd_quatf(angle: -t.rollDeg * (.pi / 180) * 0.72, axis: SIMD3<Float>(0, 0, 1))
                let tiltQ = simd_quatf(angle: t.tiltDeg * (.pi / 180) * 0.36, axis: SIMD3<Float>(1, 0, 0))
                let turnQ = simd_quatf(angle: t.turnDeg * (.pi / 180) * 0.42, axis: SIMD3<Float>(0, 1, 0))
                let targetOri = simd_normalize(baseRot * rollQ * turnQ * tiltQ)

                if !hasSmoothPose {
                    smoothPosition = targetPos
                    smoothOrientation = targetOri
                    hasSmoothPose = true
                } else {
                    let posLerp = min(1, dt * 13)
                    let rotLerp = min(1, dt * 10)
                    smoothPosition = simd_mix(smoothPosition, targetPos, SIMD3<Float>(repeating: posLerp))
                    smoothOrientation = simd_slerp(smoothOrientation, targetOri, rotLerp)
                }
            } else if !hasSmoothPose {
                placeInFrontOfCameraIfNeeded()
            }
        }

        panelRoot.position = smoothPosition
        panelRoot.orientation = smoothOrientation

        // Position optical emitter rings on the hand-side vertical edge
        let edgeX: Float = (attachOnLeftEdge ? -1 : 1) * (Self.panelWidthMeters * 0.5 + 0.004)
        emitterTop?.position = SIMD3<Float>(edgeX, Self.panelHeightMeters * 0.33, 0.002)
        emitterBottom?.position = SIMD3<Float>(edgeX, -Self.panelHeightMeters * 0.33, 0.002)
        emitterBridge?.position = SIMD3<Float>(edgeX - (attachOnLeftEdge ? 0.010 : -0.010), 0, -0.001)

        // Subtle elastic scale-in on Y axis during initial burst
        let scaleY = 0.86 + 0.14 * deployProgress
        panelEntity.scale = SIMD3<Float>(1, scaleY, 1)
    }

    private func updateCastStage(dt: Float) {
        guard castedChannelIndex != nil, let screen = castPanelEntity else { return }
        castOpenProgress = min(1, castOpenProgress + dt * 2.6)
        let eased = 1 - pow(1 - castOpenProgress, 3)

        screen.isEnabled = true
        screen.position = simd_mix(castOriginWorld, castTargetWorld, SIMD3<Float>(repeating: eased))
        screen.orientation = castTargetOrientation
        let s = 0.25 + 0.75 * eased
        screen.scale = SIMD3<Float>(repeating: s)

        if castFlyClock > 0, let beam = castBeamEntity {
            castFlyClock = max(0, castFlyClock - dt)
            let start = panelRoot?.position(relativeTo: nil) ?? castOriginWorld
            let end = screen.position
            let vec = end - start
            let len = simd_length(vec)
            if len > 0.04, castFlyClock > 0.02 {
                beam.isEnabled = true
                beam.position = (start + end) * 0.5
                beam.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: vec / len)
                beam.scale = SIMD3<Float>(1, len, 1)
            } else {
                beam.isEnabled = false
            }
        } else {
            castBeamEntity?.isEnabled = false
        }
    }

    private func placeInFrontOfCameraIfNeeded() {
        guard let arView else { return }
        let cam = arView.cameraTransform
        let camForward = simd_normalize(-SIMD3<Float>(cam.matrix.columns.2.x, cam.matrix.columns.2.y, cam.matrix.columns.2.z))
        let camUp = simd_normalize(SIMD3<Float>(cam.matrix.columns.1.x, cam.matrix.columns.1.y, cam.matrix.columns.1.z))
        smoothPosition = cam.translation + camForward * 0.44 - camUp * 0.02
        smoothOrientation = cam.rotation
        hasSmoothPose = true
    }

    // MARK: - Asynchronous Texture Updates

    private func makeSnapshot() -> HoloRenderSnapshot {
        HoloRenderSnapshot(
            tab: currentTab,
            selectedChannelIndex: selectedChannelIndex,
            castedChannelIndex: castedChannelIndex,
            deployProgress: deployProgress,
            tabTransitionFlash: tabTransitionFlash,
            castPulse: castPulse,
            elapsedTime: elapsedTime,
            frameNumber: frameCounter,
            tracked: handDetected,
            pinnedInSpace: pinnedInSpace,
            activePose: activePose,
            telemetry: gestureEngine.telemetry,
            scanPointsCount: Int(scanPoints),
            scanSweepProgress: scanSweep,
            liveJoints: latestHand.joints2D,
            attachOnLeftEdge: attachOnLeftEdge
        )
    }

    private func schedulePanelRender() {
        panelRenderBusy = true
        let snapshot = makeSnapshot()
        renderQueue.async { [weak self] in
            let image = HoloCanvasRenderer.renderPanel(snapshot: snapshot)
            DispatchQueue.main.async {
                guard let self else { return }
                self.panelRenderBusy = false
                if let image {
                    self.applyPanelTexture(image)
                }
            }
        }
    }

    private func applyPanelTexture(_ image: CGImage) {
        guard let panel = panelEntity, var model = panel.model else { return }
        do {
            let tex: TextureResource
            if let existing = panelTexture {
                try existing.replace(withImage: image, options: .init(semantic: .color))
                tex = existing
            } else {
                tex = try TextureResource.generate(from: image, withName: "holo-panel-live", options: .init(semantic: .color))
                panelTexture = tex
            }
            var mat = UnlitMaterial()
            mat.color = .init(tint: .white, texture: .init(tex))
            mat.blending = .transparent(opacity: .init(floatLiteral: 1))
            if #available(iOS 18.0, *) {
                mat.faceCulling = .none
            }
            model.materials = [mat]
            panel.model = model
        } catch {
            return
        }
    }

    private func scheduleCastRender(channel: HoloVideoChannel) {
        castRenderBusy = true
        let time = elapsedTime
        let progress = castOpenProgress
        renderQueue.async { [weak self] in
            let image = HoloCanvasRenderer.renderCastScreen(channel: channel, elapsedTime: time, openProgress: progress)
            DispatchQueue.main.async {
                guard let self else { return }
                self.castRenderBusy = false
                if let image {
                    self.applyCastTexture(image)
                }
            }
        }
    }

    private func applyCastTexture(_ image: CGImage) {
        guard let screen = castPanelEntity, var model = screen.model else { return }
        do {
            let tex: TextureResource
            if let existing = castTexture {
                try existing.replace(withImage: image, options: .init(semantic: .color))
                tex = existing
            } else {
                tex = try TextureResource.generate(from: image, withName: "holo-cast-live", options: .init(semantic: .color))
                castTexture = tex
            }
            var mat = UnlitMaterial()
            mat.color = .init(tint: .white, texture: .init(tex))
            mat.blending = .transparent(opacity: .init(floatLiteral: 1))
            if #available(iOS 18.0, *) {
                mat.faceCulling = .none
            }
            model.materials = [mat]
            screen.model = model
        } catch {
            return
        }
    }

    // MARK: - Helpers

    private func runConfiguration() {
        guard let arView else { return }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        config.isLightEstimationEnabled = true
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        arView.session.delegate = self
        sessionStarted = true
        refreshStatus()
    }

    private func setHandTrackingActive(_ active: Bool) {
        trackingLock.lock()
        handTrackingActive = active
        trackingLock.unlock()
    }

    private func showFeedback(_ text: String) {
        feedbackText = text
        feedbackClock = 1.4
        refreshStatus()
    }

    private func refreshStatus() {
        if cameraDenied {
            statusText = "需要相机权限以展开全息投影"
            return
        }
        if let feedbackText {
            statusText = feedbackText
            return
        }
        if isDeployed {
            let ch = HoloVideoChannel.catalog[selectedChannelIndex]
            switch currentTab {
            case .watch:
                statusText = "\(ch.title) · 挥手切台 / 捏合投屏"
            case .motion:
                statusText = "姿态遥测 · 转动手腕查看 3D 透视"
            case .scan:
                statusText = "手部扫描 · 实时 21 关节点云"
            }
        } else {
            statusText = "伸出手掌展开全息投影"
        }
    }

    static func doubleSidedPlane(width: Float, height: Float) -> MeshResource {
        if #available(iOS 18.0, *) {
            return MeshResource.generatePlane(width: width, height: height)
        }
        var descriptor = MeshDescriptor(name: "holoPlane-\(width)x\(height)")
        let hw = width * 0.5
        let hh = height * 0.5
        descriptor.positions = MeshBuffers.Positions([
            SIMD3<Float>(-hw, -hh, 0),
            SIMD3<Float>( hw, -hh, 0),
            SIMD3<Float>( hw,  hh, 0),
            SIMD3<Float>(-hw,  hh, 0)
        ])
        descriptor.normals = MeshBuffers.Normals([
            SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(0, 0, 1),
            SIMD3<Float>(0, 0, 1)
        ])
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates([
            SIMD2<Float>(0, 0),
            SIMD2<Float>(1, 0),
            SIMD2<Float>(1, 1),
            SIMD2<Float>(0, 1)
        ])
        descriptor.primitives = .triangles([0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2])
        if let mesh = try? MeshResource.generate(from: [descriptor]) {
            return mesh
        }
        return MeshResource.generatePlane(width: width, depth: height)
    }
}
