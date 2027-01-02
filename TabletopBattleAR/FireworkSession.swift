import ARKit
import AVFoundation
import Combine
import CoreGraphics
import RealityKit
import UIKit
import simd

@MainActor
final class FireworkSession: NSObject, ObservableObject, ARSessionDelegate {
    @Published var statusText = "对准瓶口放环，或点「模拟三瓶」"
    @Published var sensorStatus = "火焰: 待机 · 手: 未检测到"
    @Published var cameraDenied = false
    @Published var lidarSupported = false
    @Published var occlusionEnabled = true
    @Published var flameDetectionEnabled = true
    @Published var handGestureEnabled = true
    @Published var soundEnabled = true
    @Published var slotCount = 0
    @Published var readyRocketCount = 0
    @Published var launchedTotal = 0
    @Published var hasSurfaceHit = false
    @Published var flamePoint: CGPoint?
    @Published var handIndicatorPoint: CGPoint?
    @Published var handDetected = false
    @Published var handGesture: HandGestureKind = .none
    @Published var pinchHeld = false

    private struct VisualSlot {
        var state: FireworkSlotState
        var bottleEntity: Entity?
        var ringEntity: ModelEntity
        var rocketEntity: Entity
        var fuseTargetEntity: Entity?
        var thrustGlowEntity: Entity?
        var handHoverClock: Float = 0
        var flameHoverClock: Float = 0
    }

    private weak var arView: ARView?
    private var worldAnchor: AnchorEntity?
    private var reticle: ModelEntity?
    private var slots: [VisualSlot] = []
    private var nextSlotID = 0
    private var lastHitTransform: simd_float4x4?
    private var updateSubscription: (any Cancellable)?
    private var sessionStarted = false
    private var elapsedTime: Float = 0
    private var viewportSize = CGSize(width: 390, height: 844)
    private var volleyQueue: [(slotID: Int, delay: Float)] = []
    private var feedbackText: String?
    private var feedbackClock: Float = 0

    private let effects = FireworkEffectsSystem(poolSize: 240)
    private let audio = FireworkAudioEngine()
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let heavyHaptic = UIImpactFeedbackGenerator(style: .heavy)

    nonisolated(unsafe) private let handTracker = HandInteractionTracker()
    private var latestHand = TrackedHandSample()
    private var pinchLatched = false

    private let flameQueue = DispatchQueue(label: "com.zhting.tabletopbattlear.flame", qos: .userInitiated)
    private let lock = NSLock()
    nonisolated(unsafe) private var flameBusy = false
    nonisolated(unsafe) private var flameActive = true
    nonisolated(unsafe) private var handActive = true
    nonisolated(unsafe) private var cachedViewportSize = CGSize(width: 390, height: 844)
    nonisolated(unsafe) private var flameDetector = FireworkFlameDetector()
    private var latestFlame = FlameDetection()

    private let maxSlots = 6

    func attach(arView: ARView) {
        self.arView = arView
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
        arView.renderOptions.insert(.disableMotionBlur)
        arView.environment.background = .cameraFeed()
        arView.debugOptions = []

        lidarSupported = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        if !lidarSupported {
            occlusionEnabled = false
        }

        let anchor = AnchorEntity(world: .zero)
        anchor.name = "fireworkWorldAnchor"
        effects.attach(to: anchor)
        arView.scene.addAnchor(anchor)
        worldAnchor = anchor

        let reticleEntity = FireworkRocketFactory.makeBottleRing()
        reticleEntity.name = "fireworkReticle"
        reticleEntity.isEnabled = false
        anchor.addChild(reticleEntity)
        reticle = reticleEntity

        handTracker.onSample = { [weak self] sample in
            guard let self else { return }
            self.latestHand = sample
            self.handDetected = sample.detected
            self.handIndicatorPoint = sample.detected ? (sample.pinchScreen ?? sample.indexScreen ?? sample.cursorScreen) : nil
            self.handGesture = sample.gesture
            self.pinchHeld = sample.pinchHeld
            if !sample.detected {
                self.pinchLatched = false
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
        heavyHaptic.prepare()
        handTracker.prepareEngineIfNeeded()
        handTracker.setEnabled(handGestureEnabled)
        setTrackerFlags(hand: handGestureEnabled, flame: flameDetectionEnabled)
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
            statusText = "需要相机权限以释放 AR 烟花"
            return
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    if granted {
                        self?.runConfiguration()
                    } else {
                        self?.cameraDenied = true
                        self?.statusText = "需要相机权限以释放 AR 烟花"
                    }
                }
            }
        default:
            runConfiguration()
        }
    }

    func shutdown() {
        setTrackerFlags(hand: false, flame: false)
        handTracker.shutdown()
        audio.stop()
        updateSubscription?.cancel()
        updateSubscription = nil
        clearSlots()
        effects.reset()
        if let arView {
            arView.environment.sceneUnderstanding.options.remove([.occlusion, .collision, .receivesLighting])
            arView.scene.anchors.removeAll()
            arView.session.pause()
        }
        worldAnchor = nil
        reticle = nil
        arView = nil
        sessionStarted = false
        flamePoint = nil
        handIndicatorPoint = nil
        handDetected = false
    }

    // MARK: - User Actions (Bottle Placement, Loading, Ignition)

    /// Places a single bottle-mouth ring at the current crosshair (ideal for real bottles on a table/floor).
    func addRealBottleRingAtCenter() {
        guard let arView else { return }
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let worldPos = raycastPosition(at: center, in: arView) ?? defaultFrontFloorPosition(in: arView)
        addSlot(atMouthWorld: worldPos, virtualBottle: nil, autoLoad: false)
        lightHaptic.impactOccurred()
        showFeedback("已标记瓶口 \(slots.count) · 捏合或点装填")
    }

    /// Places a trio of translucent glass bottles (clear tall, amber short, green medium) matching the reference video.
    func placeMockBottleTrio() {
        guard let arView else { return }
        clearSlots()
        let base = lastHitTransform.map { SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) }
            ?? defaultFrontFloorPosition(in: arView)

        let cam = arView.cameraTransform
        let camRight = simd_normalize(SIMD3<Float>(cam.matrix.columns.0.x, 0, cam.matrix.columns.0.z))
        let right = simd_length(camRight) > 0.01 ? camRight : SIMD3<Float>(1, 0, 0)
        let forward = simd_normalize(SIMD3<Float>(-cam.matrix.columns.2.x, 0, -cam.matrix.columns.2.z))
        let fwd = simd_length(forward) > 0.01 ? forward : SIMD3<Float>(0, 0, -1)

        let specs: [(FireworkBottleVisual, SIMD3<Float>)] = [
            (.clearTall, base - right * 0.12 + fwd * 0.03),
            (.amberShort, base - fwd * 0.05),
            (.greenMedium, base + right * 0.12 + fwd * 0.02)
        ]
        for (visual, floorPos) in specs {
            let mouthPos = floorPos + SIMD3<Float>(0, visual.height, 0)
            addSlot(atMouthWorld: mouthPos, virtualBottle: (visual, floorPos), autoLoad: false)
        }
        loadAllEmptySlots()
        showFeedback("已布置三瓶阵 · 用火焰/手势/点按点火")
    }

    func loadAllEmptySlots() {
        var loaded = 0
        for i in slots.indices {
            if slots[i].state.loadRocket() {
                slots[i].ringEntity.isEnabled = false
                slots[i].rocketEntity.isEnabled = true
                slots[i].rocketEntity.position = slots[i].state.bottleMouthWorld
                slots[i].rocketEntity.scale = SIMD3<Float>(repeating: 0.2)
                slots[i].fuseTargetEntity?.isEnabled = true
                slots[i].thrustGlowEntity?.isEnabled = false
                loaded += 1
            }
        }
        if loaded > 0 {
            audio.play(.loadPop)
            mediumHaptic.impactOccurred()
            showFeedback("已装填 \(loaded) 支烟花火箭")
        } else if slots.isEmpty {
            placeMockBottleTrio()
        }
        syncCounts()
    }

    /// Launches all currently ready rockets in a staggered festival volley.
    func launchVolley() {
        if slots.isEmpty {
            placeMockBottleTrio()
        }
        if readyRocketCount == 0 {
            loadAllEmptySlots()
        }
        var delay: Float = 0
        var queued = 0
        for slot in slots {
            if case .ready = slot.state.phase {
                volleyQueue.append((slot.state.id, delay))
                delay += 0.40
                queued += 1
            }
        }
        if queued > 0 {
            showFeedback("连发点火！共 \(queued) 支升空")
        }
    }

    func clearSlots() {
        volleyQueue.removeAll()
        for slot in slots {
            slot.bottleEntity?.removeFromParent()
            slot.ringEntity.removeFromParent()
            slot.rocketEntity.removeFromParent()
        }
        slots.removeAll()
        syncCounts()
        refreshStatus()
    }

    func handleTap(at point: CGPoint) {
        guard let arView else { return }

        // 1. Check if user tapped near any ready rocket or its fuse target -> ignite it!
        var closestIndex: Int?
        var closestDist: CGFloat = 76
        for (i, slot) in slots.enumerated() {
            guard case .ready = slot.state.phase else { continue }
            let bodyPt = arView.project(slot.state.bottleMouthWorld + SIMD3<Float>(0, 0.12, 0))
            let fuseWorld = fuseWorldPos(for: slot)
            let fusePt = arView.project(fuseWorld)
            let d1 = bodyPt.map { hypot($0.x - point.x, $0.y - point.y) } ?? .greatestFiniteMagnitude
            let d2 = fusePt.map { hypot($0.x - point.x, $0.y - point.y) } ?? .greatestFiniteMagnitude
            let d = min(d1, d2)
            if d < closestDist {
                closestDist = d
                closestIndex = i
            }
        }
        if let idx = closestIndex {
            igniteSlot(at: idx, source: "点按")
            return
        }

        // 2. Check if user tapped an empty bottle ring -> load that slot
        for (i, slot) in slots.enumerated() {
            guard case .emptyRing = slot.state.phase else { continue }
            if let ringPt = arView.project(slot.state.bottleMouthWorld),
               hypot(ringPt.x - point.x, ringPt.y - point.y) < 58 {
                if slots[i].state.loadRocket() {
                    slots[i].ringEntity.isEnabled = false
                    slots[i].rocketEntity.isEnabled = true
                    slots[i].rocketEntity.position = slots[i].state.bottleMouthWorld
                    slots[i].fuseTargetEntity?.isEnabled = true
                    slots[i].thrustGlowEntity?.isEnabled = false
                    audio.play(.loadPop)
                    lightHaptic.impactOccurred()
                    syncCounts()
                    showFeedback("已装填 \(slots[i].state.style.chineseName)")
                }
                return
            }
        }

        // 3. Otherwise place a new bottle-mouth ring at tapped real-world bottle / surface point
        if slots.count < maxSlots, let hitPos = raycastPosition(at: point, in: arView) {
            addSlot(atMouthWorld: hitPos, virtualBottle: nil, autoLoad: false)
            lightHaptic.impactOccurred()
            showFeedback("已添加瓶口环 (\(slots.count)/\(maxSlots))")
        }
    }

    func toggleFlameDetection() {
        flameDetectionEnabled.toggle()
        setTrackerFlags(hand: handGestureEnabled, flame: flameDetectionEnabled)
        if !flameDetectionEnabled {
            latestFlame = FlameDetection()
            flamePoint = nil
        }
        refreshStatus()
    }

    func toggleHandGesture() {
        handGestureEnabled.toggle()
        handTracker.setEnabled(handGestureEnabled)
        setTrackerFlags(hand: handGestureEnabled, flame: flameDetectionEnabled)
        if !handGestureEnabled {
            latestHand = TrackedHandSample()
            handDetected = false
            handIndicatorPoint = nil
            pinchLatched = false
        }
        refreshStatus()
    }

    func toggleOcclusion() {
        guard lidarSupported else { return }
        occlusionEnabled.toggle()
        applySceneUnderstanding()
        refreshStatus()
    }

    func toggleSound() {
        soundEnabled.toggle()
        audio.setEnabled(soundEnabled)
        refreshStatus()
    }

    // MARK: - ARSessionDelegate

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        lock.lock()
        let runHand = handActive
        let runFlame = flameActive
        let busy = flameBusy
        let viewport = cachedViewportSize
        if runFlame && !busy {
            flameBusy = true
        }
        lock.unlock()

        if runHand {
            handTracker.submit(frame: frame)
        }

        if runFlame && !busy {
            guard let copy = HandInteractionTracker.copyPixelBuffer(frame.capturedImage) else {
                lock.lock()
                flameBusy = false
                lock.unlock()
                return
            }
            let transform = frame.displayTransform(for: .portrait, viewportSize: viewport)
            flameQueue.async { [weak self] in
                guard let self else { return }
                let detection: FlameDetection
                if let sample = FireworkFlameDetector.downsample420f(pixelBuffer: copy) {
                    detection = self.flameDetector.update(
                        sample: sample,
                        displayTransform: transform,
                        viewportSize: viewport
                    )
                } else {
                    detection = FlameDetection()
                }
                self.lock.lock()
                self.flameBusy = false
                self.lock.unlock()
                DispatchQueue.main.async {
                    self.latestFlame = detection
                    self.flamePoint = detection.detected ? detection.screenPoint : nil
                }
            }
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
        viewportSize = arView.bounds.size
        lock.lock()
        cachedViewportSize = viewportSize
        lock.unlock()
        handTracker.updateViewport(viewportSize, fallbackDepth: 0.55)

        if feedbackClock > 0 {
            feedbackClock -= dt
            if feedbackClock <= 0 {
                feedbackText = nil
            }
        }

        updateReticle(in: arView)
        processVolleyQueue(dt: dt)
        processHandAndFlameInteractions(in: arView, dt: dt)
        stepAllSlots(in: arView, dt: dt)
        effects.update(dt: dt)
        updateSensorStatus()
        refreshStatus()
    }

    private func processVolleyQueue(dt: Float) {
        guard !volleyQueue.isEmpty else { return }
        var remaining: [(slotID: Int, delay: Float)] = []
        for item in volleyQueue {
            let nextDelay = item.delay - dt
            if nextDelay <= 0 {
                if let idx = slots.firstIndex(where: { $0.state.id == item.slotID }) {
                    igniteSlot(at: idx, source: "齐射")
                }
            } else {
                remaining.append((item.slotID, nextDelay))
            }
        }
        volleyQueue = remaining
    }

    private func processHandAndFlameInteractions(in arView: ARView, dt: Float) {
        // 1. Hand pinch loads empty bottle rings when not directly igniting a fuse
        if handGestureEnabled && latestHand.detected {
            let isPinching = latestHand.pinchHeld || latestHand.gesture == .pinch
            if isPinching && !pinchLatched {
                let hasEmptyRings = slots.contains {
                    if case .emptyRing = $0.state.phase { return true }
                    return false
                }
                if hasEmptyRings && !isHandNearAnyReadyFuse(in: arView) {
                    pinchLatched = true
                    loadAllEmptySlots()
                }
            } else if !isPinching {
                pinchLatched = false
            }
        }

        // 2. Real lighter flame OR hand finger / pinch near a ready rocket fuse target ignites it
        let handPt = (handGestureEnabled && latestHand.detected)
            ? (latestHand.pinchScreen ?? latestHand.indexScreen ?? latestHand.cursorScreen)
            : nil
        let flamePt = (flameDetectionEnabled && latestFlame.detected) ? latestFlame.screenPoint : nil

        for i in slots.indices {
            guard case .ready = slots[i].state.phase else {
                slots[i].handHoverClock = 0
                slots[i].flameHoverClock = 0
                continue
            }
            let fuseWorld = fuseWorldPos(for: slots[i])
            guard let fuseScreen = arView.project(fuseWorld) else { continue }

            // Real flame check (matches Christoph Spinger's lighter ignition)
            if let flamePt, hypot(flamePt.x - fuseScreen.x, flamePt.y - fuseScreen.y) < 68 {
                slots[i].flameHoverClock += dt
                effects.spawnFuseSparks(at: fuseWorld, count: 1)
                if slots[i].flameHoverClock >= 0.12 {
                    slots[i].flameHoverClock = 0
                    igniteSlot(at: i, source: "真火焰")
                    continue
                }
            } else {
                slots[i].flameHoverClock = max(0, slots[i].flameHoverClock - dt * 2)
            }

            // Safe hand gesture ignition (pinch or pointing finger touches fuse crosshair)
            let canHandIgnite = latestHand.pinchHeld || latestHand.gesture == .pinch || latestHand.gesture == .point
            if canHandIgnite, let handPt, hypot(handPt.x - fuseScreen.x, handPt.y - fuseScreen.y) < 64 {
                slots[i].handHoverClock += dt
                effects.spawnFuseSparks(at: fuseWorld, count: 1)
                if slots[i].handHoverClock >= 0.18 {
                    slots[i].handHoverClock = 0
                    igniteSlot(at: i, source: "手势")
                }
            } else {
                slots[i].handHoverClock = max(0, slots[i].handHoverClock - dt * 2)
            }
        }
    }

    private func isHandNearAnyReadyFuse(in arView: ARView) -> Bool {
        guard let handPt = latestHand.pinchScreen ?? latestHand.indexScreen ?? latestHand.cursorScreen else { return false }
        for slot in slots {
            guard case .ready = slot.state.phase else { continue }
            if let fuseScreen = arView.project(fuseWorldPos(for: slot)),
               hypot(handPt.x - fuseScreen.x, handPt.y - fuseScreen.y) < 76 {
                return true
            }
        }
        return false
    }

    private func fuseWorldPos(for slot: VisualSlot) -> SIMD3<Float> {
        if slot.rocketEntity.isEnabled {
            return slot.rocketEntity.convert(position: SIMD3<Float>(0.054, 0.088, 0.012), to: nil)
        }
        return slot.state.fuseWorldPosition
    }

    private func stepAllSlots(in arView: ARView, dt: Float) {
        let camPos = arView.cameraTransform.translation
        let pulse = 0.94 + 0.08 * sin(elapsedTime * 5.2)

        for i in slots.indices {
            let event = slots[i].state.step(dt: dt)
            let phase = slots[i].state.phase

            switch phase {
            case .emptyRing:
                slots[i].ringEntity.isEnabled = true
                slots[i].ringEntity.scale = SIMD3<Float>(repeating: pulse)
                slots[i].rocketEntity.isEnabled = false

            case .ready:
                slots[i].ringEntity.isEnabled = false
                slots[i].rocketEntity.isEnabled = true
                slots[i].rocketEntity.position = slots[i].state.bottleMouthWorld
                slots[i].rocketEntity.scale = SIMD3<Float>(repeating: slots[i].state.rocketScale)
                // Keep rocket facing camera so the side fuse target stays clearly accessible
                let dir = camPos - slots[i].state.bottleMouthWorld
                if dir.x * dir.x + dir.z * dir.z > 0.0001 {
                    slots[i].rocketEntity.orientation = simd_quatf(angle: atan2(dir.x, dir.z), axis: SIMD3<Float>(0, 1, 0))
                }
                slots[i].fuseTargetEntity?.isEnabled = true
                slots[i].fuseTargetEntity?.scale = SIMD3<Float>(repeating: 0.92 + 0.14 * sin(elapsedTime * 6.5 + Float(i)))

            case .igniting(let t):
                slots[i].ringEntity.isEnabled = false
                slots[i].rocketEntity.isEnabled = true
                slots[i].fuseTargetEntity?.isEnabled = false
                // Subtle pre-launch anticipation tremor
                let jitter = sin(t * 58) * 0.0018 * min(1, t / 0.5)
                slots[i].rocketEntity.position = slots[i].state.bottleMouthWorld + SIMD3<Float>(jitter, 0, -jitter)
                let fuseWorld = slots[i].rocketEntity.convert(position: SIMD3<Float>(0.048, 0.088, 0.010), to: nil)
                effects.spawnFuseSparks(at: fuseWorld, count: 3)

            case .launching(let t):
                slots[i].ringEntity.isEnabled = false
                slots[i].rocketEntity.isEnabled = true
                slots[i].fuseTargetEntity?.isEnabled = false
                slots[i].thrustGlowEntity?.isEnabled = true
                let pos = slots[i].state.currentRocketWorldPosition
                slots[i].rocketEntity.position = pos
                let spin = simd_quatf(angle: t * 14, axis: SIMD3<Float>(0, 1, 0))
                let tilt = simd_quatf(angle: sin(t * 16) * 0.06, axis: SIMD3<Float>(1, 0, 0))
                slots[i].rocketEntity.orientation = spin * tilt
                effects.spawnLaunchTrail(at: pos + SIMD3<Float>(0, 0.05, 0), style: slots[i].state.style)

            case .cooldown:
                slots[i].ringEntity.isEnabled = false
                slots[i].rocketEntity.isEnabled = false
                slots[i].thrustGlowEntity?.isEnabled = false
            }

            switch event {
            case .launched:
                audio.play(.launchWhoosh)
                mediumHaptic.impactOccurred()
                launchedTotal += 1
                syncCounts()
            case .exploded(let worldPos, let style):
                effects.spawnBurst(at: worldPos, style: style)
                audio.play(.burstBoom)
                heavyHaptic.impactOccurred()
            case .ringRestored:
                syncCounts()
            case .none:
                break
            }
        }
    }

    private func igniteSlot(at index: Int, source: String) {
        guard index < slots.count else { return }
        if slots[index].state.ignite() {
            audio.play(.fuseSizzle)
            lightHaptic.impactOccurred()
            syncCounts()
            showFeedback("\(source)引燃 · \(slots[index].state.style.chineseName)！")
        }
    }

    private func addSlot(
        atMouthWorld mouthPos: SIMD3<Float>,
        virtualBottle: (FireworkBottleVisual, SIMD3<Float>)?,
        autoLoad: Bool
    ) {
        guard let worldAnchor, slots.count < maxSlots else { return }
        let style = FireworkStyle.allCases[nextSlotID % FireworkStyle.allCases.count]
        var state = FireworkSlotState(
            id: nextSlotID,
            style: style,
            bottleMouthWorld: mouthPos,
            hasVirtualBottle: virtualBottle != nil
        )
        nextSlotID += 1

        var bottleEntity: Entity?
        if let vb = virtualBottle {
            let b = FireworkRocketFactory.makeVirtualBottle(vb.0)
            b.position = vb.1
            worldAnchor.addChild(b)
            bottleEntity = b
        }

        let ring = FireworkRocketFactory.makeBottleRing()
        ring.position = mouthPos + SIMD3<Float>(0, 0.004, 0)
        worldAnchor.addChild(ring)

        let rocket = FireworkRocketFactory.makeRocket(style: style)
        rocket.position = mouthPos
        rocket.isEnabled = false
        worldAnchor.addChild(rocket)

        let fuseTarget = rocket.findEntity(named: "fuseTarget")
        let thrustGlow = rocket.findEntity(named: "thrustGlow")

        if autoLoad, state.loadRocket() {
            ring.isEnabled = false
            rocket.isEnabled = true
        }

        slots.append(
            VisualSlot(
                state: state,
                bottleEntity: bottleEntity,
                ringEntity: ring,
                rocketEntity: rocket,
                fuseTargetEntity: fuseTarget,
                thrustGlowEntity: thrustGlow
            )
        )
        syncCounts()
    }

    // MARK: - Helpers

    private func updateReticle(in arView: ARView) {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        guard arView.bounds.width > 1, arView.bounds.height > 1 else { return }
        let hits = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
        if let hit = hits.first {
            lastHitTransform = hit.worldTransform
            hasSurfaceHit = true
            reticle?.isEnabled = slots.count < maxSlots
            reticle?.setTransformMatrix(hit.worldTransform, relativeTo: nil)
            reticle?.position.y += 0.003
        } else {
            hasSurfaceHit = false
            reticle?.isEnabled = false
        }
    }

    private func raycastPosition(at screenPoint: CGPoint, in arView: ARView) -> SIMD3<Float>? {
        if let query = arView.makeRaycastQuery(from: screenPoint, allowing: .existingPlaneGeometry, alignment: .any),
           let first = arView.session.raycast(query).first {
            return SIMD3<Float>(first.worldTransform.columns.3.x, first.worldTransform.columns.3.y, first.worldTransform.columns.3.z)
        }
        if let first = arView.raycast(from: screenPoint, allowing: .estimatedPlane, alignment: .horizontal).first {
            return SIMD3<Float>(first.worldTransform.columns.3.x, first.worldTransform.columns.3.y, first.worldTransform.columns.3.z)
        }
        return nil
    }

    private func defaultFrontFloorPosition(in arView: ARView) -> SIMD3<Float> {
        let cam = arView.cameraTransform
        let forward = simd_normalize(SIMD3<Float>(-cam.matrix.columns.2.x, 0, -cam.matrix.columns.2.z))
        let fwd = simd_length(forward) > 0.01 ? forward : SIMD3<Float>(0, 0, -1)
        return cam.translation + fwd * 0.72 + SIMD3<Float>(0, -0.32, 0)
    }

    private func runConfiguration() {
        guard let arView else { return }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        config.isLightEstimationEnabled = true
        if lidarSupported {
            config.sceneReconstruction = .mesh
        }
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        arView.session.delegate = self
        sessionStarted = true
        applySceneUnderstanding()
        refreshStatus()
    }

    private func applySceneUnderstanding() {
        guard let arView else { return }
        if lidarSupported && occlusionEnabled {
            arView.environment.sceneUnderstanding.options.insert(.occlusion)
        } else {
            arView.environment.sceneUnderstanding.options.remove(.occlusion)
        }
    }

    private func setTrackerFlags(hand: Bool, flame: Bool) {
        lock.lock()
        handActive = hand
        flameActive = flame
        lock.unlock()
        if !flame {
            flameQueue.async { [weak self] in
                self?.flameDetector.reset()
            }
        }
    }

    private func syncCounts() {
        slotCount = slots.count
        readyRocketCount = slots.reduce(0) { acc, slot in
            if case .ready = slot.state.phase { return acc + 1 }
            return acc
        }
    }

    private func updateSensorStatus() {
        let fText: String
        if !flameDetectionEnabled {
            fText = "火焰: 关"
        } else if latestFlame.detected {
            fText = "🔥 检测到真火焰"
        } else {
            fText = "火焰: 监测中"
        }
        let hText: String
        if !handGestureEnabled {
            hText = "手势: 关"
        } else if latestHand.detected {
            hText = latestHand.pinchHeld ? "手: 捏合" : "手: 已追踪"
        } else {
            hText = "手: 未检测到"
        }
        sensorStatus = "\(fText) · \(hText)"
    }

    private func showFeedback(_ text: String) {
        feedbackText = text
        feedbackClock = 1.6
        refreshStatus()
    }

    private func refreshStatus() {
        if cameraDenied {
            statusText = "需要相机权限以释放 AR 烟花"
            return
        }
        if let feedbackText {
            statusText = feedbackText
            return
        }
        if slots.isEmpty {
            statusText = "对准真瓶口点按放环，或点「模拟三瓶」"
        } else if readyRocketCount > 0 {
            statusText = "\(readyRocketCount) 支烟花待燃 · 靠火焰 / 手势 / 点按点火"
        } else {
            statusText = "\(slots.count) 个瓶口就绪 · 捏合或点「装填火箭」"
        }
    }
}
