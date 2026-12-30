import ARKit
import AVFoundation
import Combine
import CoreVideo
import RealityKit
import UIKit
import simd

private enum DroneManeuver {
    case patrol
    case bomb
    case roll
    case strafe
}

private struct FallingBomb {
    let entity: Entity
    var velocity: SIMD3<Float>
}

private struct FlyingGrenade {
    let entity: Entity
    var velocity: SIMD3<Float>
    var trailClock: Float = 0
}

@MainActor
final class BattleSession: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isLocked = false
    @Published var hasPlaneHit = false
    @Published var actionEnabled = false
    @Published var occlusionEnabled = true
    @Published var soundEnabled = true
    @Published var lidarSupported = false
    @Published var statusText = "对准桌面点击固定平面"
    @Published var cameraDenied = false

    private weak var arView: ARView?
    private var battlefieldAnchor: AnchorEntity?
    private var reticle: ModelEntity?
    private var soldiers: [SoldierUnit] = []
    private var drone: Entity?
    private var droneShadow: ModelEntity?
    private var droneTime: Float = 0
    private var droneFireCooldown: Float = 1.4
    private var droneScanCooldown: Float = 2.2
    private var lastHitTransform: simd_float4x4?
    private var lastHitResult: ARRaycastResult?
    private var updateSubscription: (any Cancellable)?
    private var sessionStarted = false
    private var gridClock: Float = 0
    private let grid = BattleGrid()
    private let effects = CombatEffects()
    private let audio = TacticalAudio()
    private let planeTracker = TablePlaneTracker()
    private var sunLight: DirectionalLight?
    private var blastLight: PointLight?
    private var blastLightLife: Float = 0
    private var maneuver: DroneManeuver = .patrol
    private var maneuverTime: Float = 0
    private var bombReleased = false
    private var fallingBomb: FallingBomb?
    private var flyingGrenades: [FlyingGrenade] = []
    private var strafeShots = 0
    private var rotorSpeed: Float = 42
    private var lockedElapsed: Float = 0
    private var sessionElapsed: Float = 0
    private var meshScanCursor = 0
    private var meshScanActive = false
    private var grenadePool: [Entity] = []
    private var bombPool: [Entity] = []
    private var pendingTableSamples: [SIMD3<Float>] = []

    private let bound: Float = 0.33
    static let lidarOcclusionSupportedDefault = true

    static func acceptsSceneDepthFormat(_ format: OSType) -> Bool {
        format == kCVPixelFormatType_DepthFloat32
    }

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

        let reticleMesh = MeshFactory.annulus(innerRadius: 0.016, outerRadius: 0.024)
        let reticleEntity = ModelEntity(
            mesh: reticleMesh,
            materials: [MaterialFactory.transparentUnlit(UIColor(red: 0.75, green: 0.93, blue: 1.0, alpha: 1), opacity: 0.72)]
        )
        reticleEntity.name = "reticle"
        reticleEntity.isEnabled = false
        let reticleAnchor = AnchorEntity(world: .zero)
        reticleAnchor.name = "reticleAnchor"
        reticleAnchor.addChild(reticleEntity)
        arView.scene.addAnchor(reticleAnchor)
        reticle = reticleEntity

        audio.setEnabled(soundEnabled)

        updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(deltaTime: Float(event.deltaTime))
        }
    }

    func startAfterInterfaceAppears() {
        audio.start()
        audio.setEnabled(soundEnabled)
        startSessionIfNeeded()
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
        guard !isLocked, let transform = lastHitTransform, let arView else { return }

        clearBattlefield()

        let anchor = AnchorEntity(world: transform)
        anchor.name = "battlefieldAnchor"
        arView.scene.addAnchor(anchor)
        battlefieldAnchor = anchor

        planeTracker.captureLock(from: lastHitResult, frame: arView.session.currentFrame, lockTransform: transform)
        if let frame = arView.session.currentFrame {
            planeTracker.refresh(frame: frame, battlefieldInverse: anchor.transformMatrix(relativeTo: nil).inverse)
        }
        spawnBattlefield(on: anchor)
        isLocked = true
        actionEnabled = true
        hasPlaneHit = false
        lockedElapsed = 0
        reticle?.isEnabled = false
        audio.setDroneActive(true)
        refreshStatus()
    }

    func relock() {
        clearBattlefield()
        isLocked = false
        actionEnabled = false
        lastHitTransform = nil
        lastHitResult = nil
        hasPlaneHit = false
        audio.setDroneActive(false)
        refreshStatus()
    }

    func toggleAction() {
        guard isLocked else { return }
        actionEnabled.toggle()
        if actionEnabled {
            for soldier in soldiers {
                soldier.syncBrainFromEntity()
                SoldierTactics.enterRelocateNow(&soldier.brain, grid: grid, tracker: planeTracker)
                soldier.syncFromBrain()
            }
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
        audio.setDroneActive(isLocked && soundEnabled)
        refreshStatus()
    }

    func dropBomb() {
        guard isLocked, drone != nil else { return }
        maneuver = .bomb
        maneuverTime = 0
        bombReleased = false
    }

    func barrelRoll() {
        guard isLocked, drone != nil else { return }
        maneuver = .roll
        maneuverTime = 0
        rotorSpeed = 78
        audio.play(.roll)
        drone?.findEntity(named: "ledStreak")?.isEnabled = true
    }

    func strafeRun() {
        guard isLocked, drone != nil else { return }
        maneuver = .strafe
        maneuverTime = 0
        strafeShots = 0
        drone?.findEntity(named: "spotlight")?.isEnabled = true
        audio.play(.strafe)
    }

    func shutdown() {
        updateSubscription?.cancel()
        updateSubscription = nil
        clearBattlefield()
        if let arView {
            arView.environment.sceneUnderstanding.options.remove([.occlusion, .collision, .receivesLighting])
            arView.scene.anchors.removeAll()
            arView.session.pause()
        }
        audio.setDroneActive(false)
        audio.stop()
        reticle = nil
        arView = nil
        sessionStarted = false
        isLocked = false
        actionEnabled = false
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
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            lidarSupported = true
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        sessionStarted = true
        applySceneUnderstanding()
        refreshStatus()
    }

    private func applySceneUnderstanding() {
        guard let arView else { return }
        if lidarSupported {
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
    }

    private func refreshStatus() {
        if cameraDenied {
            statusText = "需要相机权限以识别桌面"
            return
        }
        if isLocked {
            let obstacles = grid.obstacleClusterCount()
            if lidarSupported {
                statusText = occlusionEnabled
                    ? "桌面已锁定 · 障碍物 \(obstacles) 处"
                    : "桌面已锁定 · 障碍物 \(obstacles) 处 · 遮挡关"
            } else {
                statusText = "桌面已锁定 · 障碍物 \(obstacles) 处"
            }
        } else {
            statusText = "对准桌面点击固定平面"
        }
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

        lockedElapsed += dt
        if let frame = arView.session.currentFrame, let anchor = battlefieldAnchor {
            if lockedElapsed >= 0.12 {
                planeTracker.refresh(frame: frame, battlefieldInverse: anchor.transformMatrix(relativeTo: nil).inverse)
                SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)
                clampSoldiersToTable()
            }
            syncLighting(from: frame)
        }

        gridClock += dt
        if lockedElapsed >= 0.80, gridClock >= 0.25 {
            gridClock = 0
            rebuildObstacleGrid(arView: arView)
        }

        updateDrone(dt: dt)
        updateBomb(dt: dt)
        updateGrenades(dt: dt)
        updateBlastLight(dt: dt)
        effects.update(dt: dt)

        if actionEnabled {
            updateCombat(dt: dt)
        } else {
            for soldier in soldiers {
                soldier.crouchTime = max(0, soldier.crouchTime - dt)
                soldier.throwTime = max(0, soldier.throwTime - dt)
                soldier.advanceAnimation(dt: dt, moving: false, firing: false, sprinting: false, aimTarget: nil, turnLean: 0)
                soldier.keepUpright()
            }
        }
    }

    private func updateReticle(in arView: ARView) {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        guard arView.bounds.width > 1, arView.bounds.height > 1 else { return }

        let hits = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal)
        if let hit = hits.first {
            lastHitTransform = hit.worldTransform
            lastHitResult = hit
            hasPlaneHit = true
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

    private func spawnBattlefield(on anchor: AnchorEntity) {
        soldiers.removeAll()
        grid.reset()
        effects.attach(to: anchor)
        installLighting(on: anchor)

        let scale = planeTracker.spawnScale()
        let xs: [Float] = [-0.090, -0.030, 0.030, 0.090].map { $0 * scale }
        let lane = 0.085 * scale
        for (index, x) in xs.enumerated() {
            let blue = SoldierFactory.makeSoldier(team: .blue)
            var bluePos = SIMD3<Float>(x, 0, -lane)
            let blueClamp = planeTracker.clampToWalkable(x: bluePos.x, z: bluePos.z)
            bluePos.x = blueClamp.x
            bluePos.z = blueClamp.y
            blue.position = bluePos
            blue.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
            anchor.addChild(blue)
            let blueUnit = SoldierUnit(entity: blue, team: .blue, home: bluePos, index: index)
            soldiers.append(blueUnit)

            let red = SoldierFactory.makeSoldier(team: .red)
            var redPos = SIMD3<Float>(x, 0, lane)
            let redClamp = planeTracker.clampToWalkable(x: redPos.x, z: redPos.z)
            redPos.x = redClamp.x
            redPos.z = redClamp.y
            red.position = redPos
            red.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(0, 1, 0))
            anchor.addChild(red)
            let redUnit = SoldierUnit(entity: red, team: .red, home: redPos, index: index)
            soldiers.append(redUnit)
        }

        SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)
        for soldier in soldiers {
            soldier.syncBrainFromEntity()
            SoldierTactics.begin(&soldier.brain)
            SoldierTactics.retarget(&soldier.brain, grid: grid, tracker: planeTracker)
            soldier.syncFromBrain()
        }

        let droneEntity = SoldierFactory.makeDrone()
        droneEntity.position = SIMD3<Float>(0, 0.23, 0)
        anchor.addChild(droneEntity)
        drone = droneEntity

        let shadow = SoldierFactory.makeShadowDisc(name: "droneShadow", width: 0.046, depth: 0.038)
        shadow.position = SIMD3<Float>(0, 0.0007, 0)
        anchor.addChild(shadow)
        droneShadow = shadow
        updateDroneShadow()
        droneTime = 0
        droneFireCooldown = 1.6
        droneScanCooldown = 1.8
        maneuver = .patrol
        fallingBomb = nil
        flyingGrenades.removeAll()
        rotorSpeed = 42
    }

    private func installLighting(on anchor: AnchorEntity) {
        let light = DirectionalLight()
        light.name = "sunLight"
        light.light.intensity = 2200
        light.light.color = .white
        let elevation: Float = 55 * .pi / 180
        light.look(at: .zero, from: SIMD3<Float>(0.35, tan(elevation) * 0.55, 0.28), relativeTo: anchor)
        anchor.addChild(light)
        sunLight = light

        let blast = PointLight()
        blast.name = "blastLight"
        blast.light.intensity = 0
        blast.light.color = UIColor(red: 1.0, green: 0.48, blue: 0.12, alpha: 1)
        blast.light.attenuationRadius = 0.45
        blast.isEnabled = false
        anchor.addChild(blast)
        blastLight = blast
    }

    private func syncLighting(from frame: ARFrame) {
        guard let light = sunLight, let estimate = frame.lightEstimate else { return }
        let intensity = Float(estimate.ambientIntensity)
        let scale = max(0.4, min(intensity / 1000.0, 1.7))
        light.light.intensity = 2100 * scale
        light.light.color = colorFromTemperature(Float(estimate.ambientColorTemperature))
    }

    private func colorFromTemperature(_ kelvin: Float) -> UIColor {
        let t = max(2000, min(kelvin, 9000)) / 100
        let r: Float
        let g: Float
        let b: Float
        if t <= 66 {
            r = 1
            g = max(0, min(1, 0.3900816 * log(t) - 0.6318414))
            b = t <= 19 ? 0 : max(0, min(1, 0.5432068 * log(t - 10) - 1.196254))
        } else {
            r = max(0, min(1, 1.2929362 * pow(t - 60, -0.1332047)))
            g = max(0, min(1, 1.1298909 * pow(t - 60, -0.0755148)))
            b = 1
        }
        return UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
    }

    private func clearBattlefield() {
        effects.reset()
        fallingBomb?.entity.removeFromParent()
        fallingBomb = nil
        for grenade in flyingGrenades {
            grenade.entity.removeFromParent()
        }
        flyingGrenades.removeAll()
        grenadePool.removeAll()
        bombPool.removeAll()
        meshScanCursor = 0
        meshScanActive = false
        if let anchor = battlefieldAnchor {
            arView?.scene.removeAnchor(anchor)
        }
        battlefieldAnchor = nil
        soldiers.removeAll()
        drone = nil
        droneShadow = nil
        sunLight = nil
        blastLight = nil
        grid.reset()
        planeTracker.reset()
        maneuver = .patrol
    }

    private func rebuildObstacleGrid(arView: ARView) {
        guard let anchor = battlefieldAnchor, let frame = arView.session.currentFrame else {
            SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)
            return
        }
        let inv = anchor.transformMatrix(relativeTo: nil).inverse
        let soldierPoints = soldiers.map { SIMD2<Float>($0.entity.position.x, $0.entity.position.z) }

        if lidarSupported {
            let meshes = frame.anchors.compactMap { $0 as? ARMeshAnchor }
            if !meshScanActive {
                grid.clearHeights()
                pendingTableSamples.removeAll(keepingCapacity: true)
                meshScanActive = true
                meshScanCursor = 0
            }
            var processed = 0
            while meshScanCursor < meshes.count, processed < 2 {
                ingestMesh(meshes[meshScanCursor], inverse: inv, soldierPoints: soldierPoints, tableSamples: &pendingTableSamples)
                meshScanCursor += 1
                processed += 1
            }
            if meshScanCursor >= meshes.count {
                ingestSceneDepth(frame: frame, inverse: inv, soldierPoints: soldierPoints, tableSamples: &pendingTableSamples)
                meshScanActive = false
                meshScanCursor = 0
                planeTracker.updateLidarSupport(tableY: 0, samples: pendingTableSamples)
                SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)
                clampSoldiersToTable()
                refreshStatus()
            }
            return
        }

        SoldierTactics.applyPlaneMask(grid: grid, tracker: planeTracker)
        clampSoldiersToTable()
        refreshStatus()
    }

    private func ingestMesh(
        _ mesh: ARMeshAnchor,
        inverse: simd_float4x4,
        soldierPoints: [SIMD2<Float>],
        tableSamples: inout [SIMD3<Float>]
    ) {
        let source = mesh.geometry.vertices
        let descriptor = ARMeshVertexReader.Source(
            count: source.count,
            stride: source.stride,
            offset: source.offset,
            bufferLength: source.buffer.length
        )
        // Copy immediately on the session thread. ARKit may mutate the buffer later.
        let points = ARMeshVertexReader.copyVertices(
            source: descriptor,
            bytes: source.buffer.contents(),
            maxSamples: 180
        )
        for point in points {
            let world4 = mesh.transform * SIMD4<Float>(point.x, point.y, point.z, 1)
            ingestLocalSample(inverse * world4, soldierPoints: soldierPoints, tableSamples: &tableSamples)
        }
    }

    private func ingestSceneDepth(
        frame: ARFrame,
        inverse: simd_float4x4,
        soldierPoints: [SIMD2<Float>],
        tableSamples: inout [SIMD3<Float>]
    ) {
        guard let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth else { return }
        let depthMap = depthData.depthMap
        guard Self.acceptsSceneDepthFormat(CVPixelBufferGetPixelFormatType(depthMap)) else { return }
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return }
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(depthMap)
        let dataSize = CVPixelBufferGetDataSize(depthMap)
        guard width > 8, height > 8, bytesPerRow >= width * 4, dataSize >= bytesPerRow * height else { return }

        let imageRes = frame.camera.imageResolution
        let scaleX = Float(width) / Float(max(imageRes.width, 1))
        let scaleY = Float(height) / Float(max(imageRes.height, 1))
        let intrinsics = frame.camera.intrinsics
        let fx = intrinsics[0, 0] * scaleX
        let fy = intrinsics[1, 1] * scaleY
        let cx = intrinsics[2, 0] * scaleX
        let cy = intrinsics[2, 1] * scaleY
        let cameraTransform = frame.camera.transform

        let stepX = max(width / 48, 2)
        let stepY = max(height / 36, 2)
        for py in stride(from: 0, to: height, by: stepY) {
            let rowOffset = py * bytesPerRow
            guard rowOffset >= 0, rowOffset + width * 4 <= dataSize else { break }
            let row = base.advanced(by: rowOffset).assumingMemoryBound(to: Float32.self)
            for px in stride(from: 0, to: width, by: stepX) {
                guard px >= 0, px < width else { continue }
                let depth = row[px]
                guard depth.isFinite, depth > 0.08, depth < 1.6 else { continue }
                let x = (Float(px) - cx) * depth / max(fx, 0.001)
                let y = (Float(py) - cy) * depth / max(fy, 0.001)
                let cameraPoint = SIMD4<Float>(x, -y, -depth, 1)
                let world = cameraTransform * cameraPoint
                ingestLocalSample(inverse * world, soldierPoints: soldierPoints, tableSamples: &tableSamples)
            }
        }
    }

    private func ingestLocalSample(
        _ local4: SIMD4<Float>,
        soldierPoints: [SIMD2<Float>],
        tableSamples: inout [SIMD3<Float>]
    ) {
        guard local4.x.isFinite, local4.y.isFinite, local4.z.isFinite else { return }
        guard abs(local4.x) <= BattleGrid.extent, abs(local4.z) <= BattleGrid.extent else { return }
        if abs(local4.y) <= 0.04, tableSamples.count < 240 {
            tableSamples.append(SIMD3<Float>(local4.x, local4.y, local4.z))
        }
        if local4.y >= 0.025, local4.y <= 0.35 {
            let nearSoldier = soldierPoints.contains { point in
                let dx = point.x - local4.x
                let dz = point.y - local4.z
                return dx * dx + dz * dz < 0.0009
            }
            if !nearSoldier {
                grid.stampHeight(localX: local4.x, localZ: local4.z, height: local4.y)
            }
        }
    }

    private func clampSoldiersToTable() {
        for soldier in soldiers {
            let pos = soldier.entity.position
            if planeTracker.hasTableSupport(x: pos.x, z: pos.z) { continue }
            let clamped = planeTracker.clampToWalkable(x: pos.x, z: pos.z)
            soldier.entity.position = SIMD3<Float>(clamped.x, 0, clamped.y)
            soldier.syncBrainFromEntity()
            SoldierTactics.retarget(&soldier.brain, grid: grid, tracker: planeTracker)
            soldier.syncFromBrain()
        }
    }

    private func updateDrone(dt: Float) {
        guard let drone else { return }
        droneTime += dt
        maneuverTime += dt

        var x: Float
        var z: Float
        var y: Float
        var extraRoll: Float = 0
        var extraPitch: Float = 0

        switch maneuver {
        case .patrol:
            x = cos(droneTime * 0.55) * 0.16
            z = sin(droneTime * 0.55) * 0.12
            y = 0.23 + sin(droneTime * 1.35) * 0.04
        case .bomb:
            let target = opposingCentroid()
            let t = min(maneuverTime / 0.85, 1)
            x = drone.position.x + (target.x - drone.position.x) * min(1, dt * 3.2)
            z = drone.position.z + (target.z - drone.position.z) * min(1, dt * 3.2)
            y = 0.24
            if t >= 1 && !bombReleased {
                releaseBomb(from: drone.position)
                bombReleased = true
            }
            if maneuverTime > 1.5 && fallingBomb == nil {
                maneuver = .patrol
            }
        case .roll:
            x = cos(droneTime * 0.55) * 0.16
            z = sin(droneTime * 0.55) * 0.12
            y = 0.24
            extraRoll = min(maneuverTime / 0.72, 1) * (.pi * 2)
            if maneuverTime >= 0.72 {
                maneuver = .patrol
                rotorSpeed = 42
                drone.findEntity(named: "ledStreak")?.isEnabled = false
            }
        case .strafe:
            let pass = min(maneuverTime / 1.15, 1)
            x = -0.18 + pass * 0.36
            z = 0.02
            y = 0.145
            extraPitch = 0.42
            if strafeShots < 10 && maneuverTime > Float(strafeShots) * 0.08 {
                fireStrafeShot()
                strafeShots += 1
            }
            if maneuverTime >= 1.2 {
                maneuver = .patrol
                drone.findEntity(named: "spotlight")?.isEnabled = false
            }
        }

        let prev = drone.position
        let clearance = max(0.18, grid.maxObstacleHeight + 0.09)
        drone.position = SIMD3<Float>(x, min(max(max(y, clearance), 0.16), 0.36), z)
        updateDroneShadow()
        let vel = drone.position - prev
        let yaw = atan2(vel.x == 0 && vel.z == 0 ? 0.0001 : vel.x, vel.z == 0 && vel.x == 0 ? 1 : vel.z)
        let bank = max(-0.38, min(0.38, -vel.x * 10))
        let pitch = extraPitch + max(-0.24, min(0.24, vel.z * 7))
        drone.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
            * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
            * simd_quatf(angle: bank + extraRoll, axis: SIMD3<Float>(0, 0, 1))

        for child in drone.children where child.name.hasPrefix("rotor") {
            child.orientation *= simd_quatf(angle: dt * rotorSpeed, axis: SIMD3<Float>(0, 1, 0))
        }
        drone.findEntity(named: "gimbal")?.orientation = simd_quatf(angle: sin(droneTime * 0.8) * 0.35, axis: SIMD3<Float>(0, 1, 0))

        if maneuver == .roll, let streak = drone.findEntity(named: "ledStreak") {
            streak.isEnabled = true
            let pulse = 0.8 + 0.4 * sin(maneuverTime * 28)
            streak.scale = SIMD3<Float>(pulse, 1, pulse)
        }

        if maneuver == .patrol {
            droneScanCooldown -= dt
            if let spotlight = drone.findEntity(named: "spotlight") {
                if droneScanCooldown < 0.7 {
                    spotlight.isEnabled = true
                    let pulse = 0.9 + 0.15 * sin(droneTime * 10)
                    spotlight.scale = SIMD3<Float>(pulse, 1, pulse)
                } else {
                    spotlight.isEnabled = false
                }
                if droneScanCooldown <= 0 {
                    droneScanCooldown = Float.random(in: 2.4...3.6)
                }
            }

            if actionEnabled {
                droneFireCooldown -= dt
                if droneFireCooldown <= 0 {
                    fireDroneBurst()
                    droneFireCooldown = Float.random(in: 2.1...3.4)
                }
            }
        }
    }

    private func updateDroneShadow() {
        guard let drone, let droneShadow else { return }
        droneShadow.position = SIMD3<Float>(drone.position.x, 0.0007, drone.position.z)
        let height = max(drone.position.y, 0.12)
        let scale = 0.82 + height * 1.15
        droneShadow.scale = SIMD3<Float>(scale, 1, scale)
    }

    private func opposingCentroid() -> SIMD3<Float> {
        let reds = soldiers.filter { $0.team == .red }
        guard !reds.isEmpty else { return SIMD3<Float>(0, 0.24, 0.08) }
        let sum = reds.reduce(SIMD3<Float>.zero) { $0 + $1.entity.position }
        return sum / Float(reds.count)
    }

    private func releaseBomb(from position: SIMD3<Float>) {
        guard let anchor = battlefieldAnchor else { return }
        let bomb = bombPool.popLast() ?? SoldierFactory.makeBomb()
        bomb.position = position + SIMD3<Float>(0, -0.012, 0)
        bomb.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        anchor.addChild(bomb)
        fallingBomb = FallingBomb(entity: bomb, velocity: SIMD3<Float>(0, -0.02, 0))
        audio.play(.whistle)
    }

    private func updateBomb(dt: Float) {
        guard var bomb = fallingBomb else { return }
        bomb.velocity.y -= 1.7 * dt
        bomb.entity.position += bomb.velocity * dt
        bomb.entity.orientation *= simd_quatf(angle: dt * 6, axis: SIMD3<Float>(0, 1, 0))
        if bomb.entity.position.y <= 0.004 {
            let impact = SIMD3<Float>(bomb.entity.position.x, 0, bomb.entity.position.z)
            bomb.entity.removeFromParent()
            if bombPool.count < 2 { bombPool.append(bomb.entity) }
            fallingBomb = nil
            detonate(at: impact, grenade: false)
        } else {
            fallingBomb = bomb
        }
    }

    private func updateGrenades(dt: Float) {
        var remaining: [FlyingGrenade] = []
        remaining.reserveCapacity(flyingGrenades.count)
        for var grenade in flyingGrenades {
            grenade.velocity.y -= 1.85 * dt
            grenade.entity.position += grenade.velocity * dt
            grenade.entity.orientation *= simd_quatf(angle: dt * 10, axis: simd_normalize(SIMD3<Float>(1, 0.3, 0)))
            grenade.trailClock += dt
            if grenade.trailClock >= 0.05 {
                grenade.trailClock = 0
                effects.spawnTrailPuff(at: grenade.entity.position)
            }
            if grenade.entity.position.y <= 0.004 {
                let impact = SIMD3<Float>(grenade.entity.position.x, 0, grenade.entity.position.z)
                grenade.entity.removeFromParent()
                if grenadePool.count < 4 { grenadePool.append(grenade.entity) }
                detonate(at: impact, grenade: true)
            } else {
                remaining.append(grenade)
            }
        }
        flyingGrenades = remaining
    }

    private func detonate(at position: SIMD3<Float>, grenade: Bool) {
        if grenade {
            effects.spawnGrenadeBlast(at: position)
            audio.play(.explosion)
        } else {
            effects.spawnBombBlast(at: position)
            audio.play(.boom)
        }
        if let blastLight {
            blastLight.isEnabled = true
            blastLight.position = position + SIMD3<Float>(0, 0.04, 0)
            blastLight.light.intensity = 28000
            blastLight.light.color = UIColor(red: 1.0, green: 0.86, blue: 0.55, alpha: 1)
            blastLightLife = 0.42
        }
        for soldier in soldiers {
            let delta = SIMD3<Float>(soldier.entity.position.x - position.x, 0, soldier.entity.position.z - position.z)
            let dist = simd_length(delta)
            if dist < 0.16 {
                soldier.flinch = 1
                if dist > 0.0001 {
                    let push = simd_normalize(delta) * (0.16 - dist) * 0.55
                    var next = soldier.entity.position + push
                    next.y = 0
                    if planeTracker.hasTableSupport(x: next.x, z: next.z) && !grid.isBlocked(x: next.x, z: next.z) {
                        soldier.entity.position = next
                    }
                    soldier.syncBrainFromEntity()
                    SoldierTactics.retarget(&soldier.brain, grid: grid, tracker: planeTracker)
                    soldier.syncFromBrain()
                }
                soldier.blastFall = 1
            }
        }
    }

    private func updateBlastLight(dt: Float) {
        guard blastLightLife > 0, let blastLight else { return }
        blastLightLife -= dt
        blastLight.light.intensity = max(0, blastLightLife / 0.42) * 28000
        if blastLightLife <= 0 {
            blastLight.isEnabled = false
            blastLight.light.intensity = 0
        }
    }

    private func fireStrafeShot() {
        guard let anchor = battlefieldAnchor, let drone, let muzzle = drone.findEntity(named: "droneMuzzle") else { return }
        let start = muzzle.position(relativeTo: anchor)
        let end = SIMD3<Float>(drone.position.x + Float.random(in: -0.03...0.03), 0.01, drone.position.z + 0.08)
        var dir = end - start
        let dist = max(simd_length(dir), 0.001)
        dir /= dist
        effects.spawnTracer(from: start, direction: dir, color: UIColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 1), speed: 0.95, life: min(dist / 0.95, 0.35))
        effects.spawnMuzzleCone(at: start, direction: dir)
        effects.spawnHit(at: end, explosive: false)
    }

    private func updateCombat(dt: Float) {
        applySeparation()

        for soldier in soldiers {
            soldier.flinch = max(0, soldier.flinch - dt * 4)
            soldier.recoil = max(0, soldier.recoil - dt * 8)
            soldier.syncBrainFromEntity()

            let prevYaw = atan2(soldier.entity.transform.matrix.columns.2.x, soldier.entity.transform.matrix.columns.2.z)
            let enemies = soldiers.filter { $0.team != soldier.team }.map(\.entity.position)
            let steer = SoldierTactics.tick(&soldier.brain, dt: dt, grid: grid, tracker: planeTracker, enemies: enemies)
            soldier.syncFromBrain()
            var placed = steer.position
            if !planeTracker.hasTableSupport(x: placed.x, z: placed.z) {
                let clamped = planeTracker.clampToWalkable(x: placed.x, z: placed.z)
                placed = SIMD3<Float>(clamped.x, 0, clamped.y)
                soldier.brain.position = placed
            }
            placed.y = steer.vaultLift
            soldier.entity.position = placed
            soldier.vaulting = steer.vaulting
            soldier.peeking = steer.peeking
            soldier.edgeStance = steer.edgeStance
            soldier.coverCrouch = steer.coverCrouch
            soldier.face(direction: steer.face)
            let newYaw = atan2(steer.face.x, steer.face.z)
            var turn = newYaw - prevYaw
            if turn > .pi { turn -= .pi * 2 }
            if turn < -.pi { turn += .pi * 2 }

            let enemyUnits = soldiers.filter { $0.team != soldier.team }
            let aim = enemyUnits.min(by: {
                simd_length($0.entity.position - soldier.entity.position) < simd_length($1.entity.position - soldier.entity.position)
            })?.entity.position

            soldier.advanceAnimation(
                dt: dt,
                moving: steer.moving,
                firing: steer.fired || soldier.crouchTime > 0 || soldier.recoil > 0,
                sprinting: steer.sprinting,
                aimTarget: aim,
                turnLean: turn
            )
            soldier.keepUpright()

            if steer.threw {
                throwGrenade(from: soldier, toward: aim)
            } else if steer.fired {
                fire(from: soldier)
                soldier.recoil = 1
            }
        }
    }

    private func applySeparation() {
        for i in 0..<soldiers.count {
            for j in (i + 1)..<soldiers.count {
                let a = soldiers[i].entity.position
                let b = soldiers[j].entity.position
                var delta = SIMD3<Float>(a.x - b.x, 0, a.z - b.z)
                let dist = simd_length(delta)
                if dist < 0.030 && dist > 0.0001 {
                    delta = simd_normalize(delta) * (0.030 - dist) * 0.5
                    soldiers[i].entity.position += delta
                    soldiers[j].entity.position -= delta
                    soldiers[i].entity.position.y = 0
                    soldiers[j].entity.position.y = 0
                }
            }
        }
    }

    private func fire(from soldier: SoldierUnit) {
        guard let anchor = battlefieldAnchor else { return }
        guard let muzzle = soldier.entity.findEntity(named: "muzzle") else { return }
        let enemies = soldiers.filter { $0.team != soldier.team }
        guard let target = enemies.min(by: {
            simd_length($0.entity.position - soldier.entity.position) < simd_length($1.entity.position - soldier.entity.position)
        }) else { return }

        let start = muzzle.position(relativeTo: anchor)
        var end = target.entity.position + SIMD3<Float>(0, 0.024, 0)
        end.x += Float.random(in: -0.012...0.012)
        end.z += Float.random(in: -0.012...0.012)
        var dir = end - start
        let dist = max(simd_length(dir), 0.001)
        dir /= dist

        if let obstacleHit = grid.raycastObstacle(from: start, to: end) {
            let travel = max(simd_length(obstacleHit.point - start), 0.001)
            effects.spawnTracer(from: start, direction: dir, color: soldier.team.tracer, speed: 0.72, life: min(travel / 0.72, 0.55))
            effects.spawnMuzzleCone(at: start, direction: dir)
            effects.spawnRicochet(at: obstacleHit.point)
            audio.play(.rifle)
            audio.play(.ricochet)
            return
        }

        effects.spawnTracer(from: start, direction: dir, color: soldier.team.tracer, speed: 0.72, life: min(dist / 0.72, 0.55))
        effects.spawnMuzzleCone(at: start, direction: dir)
        audio.play(.rifle)

        let hit = Float.random(in: 0...1) < 0.62
        if hit {
            target.flinch = 1
            let explosive = Float.random(in: 0...1) < 0.18
            effects.spawnHit(at: end, explosive: explosive)
            if explosive {
                audio.play(.explosion)
            }
        } else {
            effects.spawnHit(at: start + dir * dist, explosive: false)
        }
    }

    private func fireDroneBurst() {
        guard let anchor = battlefieldAnchor, let drone, let muzzle = drone.findEntity(named: "droneMuzzle") else { return }
        guard let target = soldiers.randomElement() else { return }
        let start = muzzle.position(relativeTo: anchor)
        let end = target.entity.position + SIMD3<Float>(0, 0.03, 0)
        var dir = end - start
        let dist = max(simd_length(dir), 0.001)
        dir /= dist
        effects.spawnTracer(from: start, direction: dir, color: UIColor(red: 1.0, green: 0.85, blue: 0.35, alpha: 1), speed: 0.85, life: min(dist / 0.85, 0.5))
        effects.spawnMuzzleCone(at: start, direction: dir)
        effects.spawnHit(at: end, explosive: true)
        if end.y < 0.04 {
            effects.spawnScorch(at: SIMD3<Float>(end.x, 0, end.z), radiusScale: 0.55)
        }
        target.flinch = 1
        audio.play(.burst)
        audio.play(.explosion)
    }

    private func throwGrenade(from soldier: SoldierUnit, toward aim: SIMD3<Float>?) {
        guard let anchor = battlefieldAnchor else { return }
        let grenade = grenadePool.popLast() ?? SoldierFactory.makeGrenade()
        let start = soldier.entity.position + SIMD3<Float>(0, 0.030, 0)
        grenade.position = start
        anchor.addChild(grenade)

        var target = aim ?? (soldier.entity.position + SIMD3<Float>(0, 0, soldier.team == .blue ? 0.12 : -0.12))
        target.x += Float.random(in: -0.03...0.03)
        target.z += Float.random(in: -0.03...0.03)
        target.y = 0
        if !planeTracker.hasTableSupport(x: target.x, z: target.z) {
            target = soldier.entity.position + SIMD3<Float>(0, 0, soldier.team == .blue ? 0.08 : -0.08)
        }

        var flat = SIMD3<Float>(target.x - start.x, 0, target.z - start.z)
        let dist = max(simd_length(flat), 0.04)
        flat /= dist
        let speed = min(max(dist * 1.35, 0.16), 0.28)
        flyingGrenades.append(
            FlyingGrenade(
                entity: grenade,
                velocity: SIMD3<Float>(flat.x * speed, 0.22, flat.z * speed)
            )
        )
        audio.play(.rifle)
    }
}

@MainActor
private final class SoldierUnit {
    let entity: Entity
    let team: Team
    let home: SIMD3<Float>
    let index: Int
    var brain: SoldierBrain
    var walkPhase: Float = 0
    var recoil: Float = 0
    var flinch: Float = 0
    var crouchTime: Float = 0
    var throwTime: Float = 0
    var vaulting = false
    var peeking = false
    var edgeStance = false
    var coverCrouch = false
    var blastFall: Float = 0

    init(entity: Entity, team: Team, home: SIMD3<Float>, index: Int) {
        self.entity = entity
        self.team = team
        self.home = home
        self.index = index
        self.brain = SoldierBrain(
            position: home,
            team: team,
            home: home,
            fireCooldown: Float.random(in: 0.25...1.0),
            grenadeCooldown: Float.random(in: 2.4...6.8)
        )
        SoldierTactics.begin(&brain)
    }

    func syncBrainFromEntity() {
        brain.position = entity.position
        brain.position.y = 0
        brain.crouchTime = crouchTime
        brain.throwTime = throwTime
    }

    func syncFromBrain() {
        crouchTime = brain.crouchTime
        throwTime = brain.throwTime
    }

    func face(direction: SIMD3<Float>) {
        entity.orientation = simd_quatf(angle: atan2(direction.x, direction.z), axis: SIMD3<Float>(0, 1, 0))
    }

    func keepUpright() {
        if !vaulting {
            let bounce = entity.position.y
            entity.position.y = bounce > 0 && bounce < 0.004 ? bounce : 0
        }
        let forward = entity.transform.matrix.columns.2
        let flat = SIMD3<Float>(forward.x, 0, forward.z)
        if simd_length(flat) > 0.0001 {
            let n = simd_normalize(flat)
            entity.orientation = simd_quatf(angle: atan2(n.x, n.z), axis: SIMD3<Float>(0, 1, 0))
        }
        entity.scale = SIMD3<Float>(repeating: 1)
    }

    func advanceAnimation(dt: Float, moving: Bool, firing: Bool, sprinting: Bool, aimTarget: SIMD3<Float>?, turnLean: Float) {
        if moving {
            walkPhase += dt * (sprinting ? 12.2 : 9.8)
        }
        blastFall = max(0, blastFall - dt * 1.8)
        recoil = max(0, recoil - dt * 5.2)
        let crouched = crouchTime > 0.08 || coverCrouch || edgeStance
        let throwing = throwTime > 0
        let swing = moving && !crouched && !vaulting ? sin(walkPhase) * (sprinting ? 0.70 : 0.52) : 0
        let bounce = moving && !crouched && !vaulting ? abs(sin(walkPhase)) * (sprinting ? 0.0024 : 0.0014) : 0
        entity.position.y = vaulting ? entity.position.y : bounce

        let kneeL = vaulting ? 1.25 : (crouched ? 1.18 : (moving ? max(0.06, -sin(walkPhase) * 0.68) : 0.08))
        let kneeR = vaulting ? 1.05 : (crouched ? 0.42 : (moving ? max(0.06, sin(walkPhase) * 0.68) : 0.08))
        let thighL = vaulting ? 1.05 : (crouched ? 0.92 : swing)
        let thighR = vaulting ? 0.72 : (crouched ? 0.28 : -swing)

        entity.findEntity(named: "leftThigh")?.orientation = simd_quatf(angle: thighL, axis: SIMD3<Float>(1, 0, 0))
        entity.findEntity(named: "rightThigh")?.orientation = simd_quatf(angle: thighR, axis: SIMD3<Float>(1, 0, 0))
        entity.findEntity(named: "leftShin")?.orientation = simd_quatf(angle: kneeL, axis: SIMD3<Float>(1, 0, 0))
        entity.findEntity(named: "rightShin")?.orientation = simd_quatf(angle: kneeR, axis: SIMD3<Float>(1, 0, 0))

        var aimYaw: Float = 0
        var aimPitch: Float = 0
        if let aimTarget {
            let local = aimTarget - entity.position
            aimYaw = atan2(local.x, local.z) - atan2(entity.transform.matrix.columns.2.x, entity.transform.matrix.columns.2.z)
            if aimYaw > .pi { aimYaw -= .pi * 2 }
            if aimYaw < -.pi { aimYaw += .pi * 2 }
            aimYaw = max(-0.45, min(0.45, aimYaw))
            aimPitch = max(-0.18, min(0.12, -local.y * 2))
        }

        if let torso = entity.findEntity(named: "torso") {
            torso.position.y = (crouched ? 0.0156 : 0.0224) + bounce
            let peekLean: Float = peeking ? 0.30 : 0
            let lean = max(-0.34, min(0.34, turnLean * 1.4 + peekLean))
            let pitch: Float
            if blastFall > 0.05 {
                pitch = -0.95 * blastFall
            } else if throwing {
                pitch = -0.22
            } else if vaulting {
                pitch = 0.28
            } else if crouched {
                pitch = 0.18
            } else if sprinting {
                pitch = 0.20
            } else {
                pitch = firing ? 0.05 : 0
            }
            torso.orientation = simd_quatf(angle: -flinch * 0.18 + pitch, axis: SIMD3<Float>(1, 0, 0))
                * simd_quatf(angle: lean, axis: SIMD3<Float>(0, 0, 1))
        }

        entity.findEntity(named: "head")?.orientation =
            simd_quatf(angle: aimYaw, axis: SIMD3<Float>(0, 1, 0))
            * simd_quatf(angle: aimPitch, axis: SIMD3<Float>(1, 0, 0))

        if let rifle = entity.findEntity(named: "rifle") {
            let kick = recoil * 0.004
            rifle.position = SIMD3<Float>(0.0020, (crouched ? -0.0032 : -0.0010) + recoil * 0.0008, 0.0104 - kick)
            rifle.orientation = simd_quatf(angle: aimYaw * 0.7, axis: SIMD3<Float>(0, 1, 0))
                * simd_quatf(angle: (firing ? -0.12 : -0.02) + aimPitch, axis: SIMD3<Float>(1, 0, 0))
            rifle.findEntity(named: "laser")?.isEnabled = aimTarget != nil && !throwing
        }

        let armSwing = moving && !crouched ? sin(walkPhase) * 0.10 : 0
        let leftThrow: Float = throwing ? -0.85 : 0
        entity.findEntity(named: "leftUpperArm")?.orientation =
            simd_quatf(angle: (crouched ? 0.92 : 0.62) + armSwing + leftThrow, axis: SIMD3<Float>(1, 0, 0))
            * simd_quatf(angle: 0.22, axis: SIMD3<Float>(0, 0, 1))
        entity.findEntity(named: "rightUpperArm")?.orientation =
            simd_quatf(angle: (crouched ? 0.98 : 0.78) - armSwing + recoil * 0.16, axis: SIMD3<Float>(1, 0, 0))
            * simd_quatf(angle: -0.22, axis: SIMD3<Float>(0, 0, 1))
        entity.findEntity(named: "leftForearm")?.orientation =
            simd_quatf(angle: throwing ? 0.35 : 0.92, axis: SIMD3<Float>(1, 0, 0))
        entity.findEntity(named: "rightForearm")?.orientation =
            simd_quatf(angle: crouched ? 0.78 : 0.62, axis: SIMD3<Float>(1, 0, 0))
    }
}
