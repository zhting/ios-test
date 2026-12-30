import CoreVideo
import Foundation
import RealityKit
import simd

struct BattlefieldUpgradeReport {
    var passed: Bool
    var details: [String]
}

@MainActor
enum BattlefieldUpgradeSelfCheck {
    static func run() -> BattlefieldUpgradeReport {
        var details: [String] = []
        var failures: [String] = []

        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { failures.append(name) }
        }

        let grid = BattleGrid()
        grid.stampHeight(localX: 0.04, localZ: 0.02, height: 0.046)
        grid.stampHeight(localX: -0.08, localZ: 0.05, height: 0.12)
        check("low obstacle classified 2.5-7.5cm", grid.obstacleClass(x: 0.04, z: 0.02) == .low)
        check("tall obstacle classified above 7.5cm", grid.obstacleClass(x: -0.08, z: 0.05) == .tall)
        check("open table stays clear", grid.obstacleClass(x: 0.18, z: -0.16) == .none)
        check("obstacle clusters counted", grid.obstacleClusterCount() == 2)
        grid.finalizeObstacleClasses()
        check("tall cover blocks path cells", grid.isBlocked(x: -0.08, z: 0.05))
        check("low obstacle stays vaultable", !grid.isBlocked(x: 0.04, z: 0.02))

        let tracker = TablePlaneTracker()
        tracker.setPolygonForTesting([
            SIMD2<Float>(-0.22, -0.18),
            SIMD2<Float>( 0.22, -0.18),
            SIMD2<Float>( 0.22,  0.18),
            SIMD2<Float>(-0.22,  0.18)
        ])
        check("table center stays inside boundary", tracker.containsInset(x: 0, z: 0))
        check("table rim is rejected by inset", !tracker.containsInset(x: 0.21, z: 0))
        check("boundary distance shrinks near rim", tracker.distanceToBoundary(x: 0.20, z: 0) < tracker.distanceToBoundary(x: 0, z: 0))

        var vaultBrain = SoldierBrain(position: SIMD3<Float>(0.01, 0, 0.02), team: .blue, home: .zero)
        SoldierTactics.begin(&vaultBrain)
        vaultBrain.path = [SIMD3<Float>(0.10, 0, 0.02)]
        vaultBrain.waypointIndex = 0
        vaultBrain.phase = .relocate
        vaultBrain.phaseDuration = 4
        var sawVault = false
        var maxLift: Float = 0
        for _ in 0..<40 {
            let steer = SoldierTactics.tick(&vaultBrain, dt: 1.0 / 60.0, grid: grid, tracker: tracker)
            if steer.vaulting {
                sawVault = true
                maxLift = max(maxLift, steer.vaultLift)
            }
        }
        check("soldier vaults over low obstacle", sawVault && maxLift > 0.03)

        var coverBrain = SoldierBrain(position: SIMD3<Float>(-0.02, 0, 0.05), team: .blue, home: .zero)
        SoldierTactics.begin(&coverBrain)
        coverBrain.phase = .engage
        coverBrain.phaseDuration = 2
        var sawCover = false
        var sawPeekFire = false
        let enemy = SIMD3<Float>(-0.16, 0, 0.05)
        for _ in 0..<140 {
            let steer = SoldierTactics.tick(
                &coverBrain,
                dt: 1.0 / 60.0,
                grid: grid,
                tracker: tracker,
                enemies: [enemy]
            )
            if steer.coverCrouch { sawCover = true }
            if steer.peeking && steer.fired { sawPeekFire = true }
        }
        check("soldier takes cover behind tall obstacle", sawCover)
        check("soldier peek-fires from cover", sawPeekFire)

        var edgeBrain = SoldierBrain(position: SIMD3<Float>(0.16, 0, 0), team: .red, home: .zero)
        SoldierTactics.begin(&edgeBrain)
        edgeBrain.phase = .relocate
        edgeBrain.phaseDuration = 3
        edgeBrain.path = [SIMD3<Float>(0.24, 0, 0)]
        var sawEdge = false
        var leftTable = false
        for _ in 0..<50 {
            let steer = SoldierTactics.tick(&edgeBrain, dt: 1.0 / 60.0, grid: grid, tracker: tracker)
            if steer.edgeStance { sawEdge = true }
            if !tracker.hasTableSupport(x: edgeBrain.position.x, z: edgeBrain.position.z) {
                leftTable = true
            }
        }
        check("soldier brakes into edge overwatch", sawEdge)
        check("soldier never leaves table polygon", !leftTable)

        let shot = grid.raycastObstacle(
            from: SIMD3<Float>(-0.16, 0.03, 0.05),
            to: SIMD3<Float>(0.02, 0.03, 0.05)
        )
        check("bullet ray hits tall desk obstacle", shot != nil && shot?.obstacleClass == .tall)

        check("ARMeshGeometry bounds-safe reader rejects bad buffers", ARMeshVertexReader.selfCheck())
        check("scene depth accepts DepthFloat32", BattleSession.acceptsSceneDepthFormat(kCVPixelFormatType_DepthFloat32))
        check("scene depth rejects non-float32 buffers", !BattleSession.acceptsSceneDepthFormat(kCVPixelFormatType_32BGRA))
        check("Rocketbox soldier USDZ removed from bundle", Bundle.main.url(forResource: "soldier_idle", withExtension: "usdz") == nil && Bundle.main.url(forResource: "soldier_run", withExtension: "usdz") == nil)

        let blue = SoldierFactory.makeSoldier(team: .blue)
        let red = SoldierFactory.makeSoldier(team: .red)
        let height = blue.visualBounds(relativeTo: nil).extents.y
        details.append("soldier height \(height)")
        let partsOK = SoldierFactory.requiredPartNames.allSatisfy { blue.findEntity(named: $0) != nil && red.findEntity(named: $0) != nil }
        check("cartoon soldiers are about 4.5cm with helmet, goggles, vest and rifle", height > 0.038 && height < 0.058 && partsOK)
        check("cartoon soldiers have no team discs", blue.findEntity(named: "teamMarker") == nil && red.findEntity(named: "teamMarker") == nil)
        let shadow = blue.findEntity(named: "contactShadow") as? ModelEntity
        let shadowSize = shadow?.model?.mesh.bounds.extents ?? .zero
        check("soldiers keep only a tiny dark contact shadow", shadow != nil && shadowSize.x < 0.016 && shadowSize.z < 0.016 && shadow?.model?.materials.first is UnlitMaterial)
        let blueHelmet = (blue.findEntity(named: "helmet") as? ModelEntity)?.model?.mesh.bounds.extents
        let redHelmet = (red.findEntity(named: "helmet") as? ModelEntity)?.model?.mesh.bounds.extents
        check("soldier clones share helmet mesh bounds", blueHelmet != nil && blueHelmet == redHelmet)
        check("cartoon limbs and muzzle are attached", blue.findEntity(named: "leftThigh") != nil && blue.findEntity(named: "rightUpperArm") != nil && blue.findEntity(named: "muzzle") != nil)

        let drone = SoldierFactory.makeDrone()
        drone.findEntity(named: "spotlight")?.removeFromParent()
        drone.findEntity(named: "ledStreak")?.removeFromParent()
        let droneSpan = drone.visualBounds(relativeTo: nil).extents
        details.append("drone span \(max(droneSpan.x, droneSpan.z))")
        let droneParts = ["fuselage", "canopy", "gpsDome", "leftBatteryRail", "rightBatteryRail", "gimbal", "gimbalPod", "gimbalLens", "bombBay", "bayBombL", "bayBombR", "ledFront", "ledRear", "motor0", "motor3", "shroud0", "shroud3", "rotor0", "rotor3", "propBlade0a", "propBlade3b", "rotorBlur0"]
        check("tactical quadcopter has fuselage, gimbal, motors, props and LEDs", droneParts.allSatisfy { drone.findEntity(named: $0) != nil })
        check("drone wingspan is about 7.5cm", max(droneSpan.x, droneSpan.z) > 0.068 && max(droneSpan.x, droneSpan.z) < 0.086)
        check("drone rotors are spinning blades rather than flat cyan squares", drone.findEntity(named: "rotor0") is Entity && !(drone.findEntity(named: "rotor0") is ModelEntity) && drone.findEntity(named: "propBlade0a") != nil)
        check("drone LEDs use unlit materials", (drone.findEntity(named: "ledFront") as? ModelEntity)?.model?.materials.first is UnlitMaterial && (drone.findEntity(named: "ledRear") as? ModelEntity)?.model?.materials.first is UnlitMaterial)

        let effects = CombatEffects()
        let anchor = AnchorEntity()
        effects.attach(to: anchor)
        check("glowing combat VFX use bright UnlitMaterial", effects.glowingMaterialsAreUnlit())
        effects.spawnTracer(from: .zero, direction: SIMD3<Float>(0, 0, 1), color: Team.blue.tracer, speed: 0.7, life: 0.2)
        effects.spawnMuzzleCone(at: SIMD3<Float>(0, 0.02, 0), direction: SIMD3<Float>(0, 0, 1))
        check("tracers and muzzle flashes spawn as unlit glow", effects.activeKinds.contains(.tracer) && effects.activeKinds.contains(.flash) && effects.activeKinds.contains(.muzzleStar) && effects.glowingMaterialsAreUnlit())
        effects.spawnBombBlast(at: .zero)
        let kinds = effects.activeKinds
        check("blast flash and shockwave spawn", kinds.contains(.flash) && kinds.contains(.shockwave))
        check("blast fireball puffs spawn", kinds.contains(.fireball))
        check("blast dark smoke plume spawns", kinds.contains(.darkSmoke))
        check("blast sparks and debris spawn", kinds.contains(.sparkStreak) && kinds.contains(.debris))
        check("blast scorch decal spawns", kinds.contains(.scorch))
        check("blast reports five layers", effects.lastBlastLayerCount == 5)
        effects.spawnRicochet(at: SIMD3<Float>(0.02, 0.02, 0))
        check("ricochet spark and dust spawn", effects.activeKinds.contains(.dust))
        for _ in 0..<40 {
            effects.update(dt: 0.05)
        }
        check("short-lived blast layers clean up", !effects.activeKinds.contains(.flash) && !effects.activeKinds.contains(.shockwave))
        for _ in 0..<320 {
            effects.update(dt: 0.05)
        }
        check("scorch and smoke finish without leaking active effects", effects.activeCount == 0)
        check("effect pool stays allocated after cleanup", effects.pooledCount >= 100 && anchor.children.count == effects.pooledCount)
        let meshBefore = effects.meshAllocationCount
        let stress = effects.stressBlasts(30)
        check("30-explosion stress keeps entity count bounded", stress.children == effects.pooledCount && effects.pooledCount == stress.pooled)
        check("30-explosion stress caps concurrent blasts at 4", stress.peakBlasts <= 4)
        check("explosions allocate no new meshes or textures", effects.meshAllocationCount == meshBefore && effects.textureAllocationCount == 0)
        check("blast pool creates no PointLight", anchor.children.allSatisfy { !($0 is PointLight) })
        effects.reset()
        check("effect reset detaches pooled entities", anchor.children.isEmpty)

        check("battlefield keeps LiDAR occlusion available", BattleSession.lidarOcclusionSupportedDefault)
        check("slap scene still disables LiDAR mesh occlusion", SlapSession.usesLiDARMeshOcclusion == false)
        check("real-human pain wav hashes stay intact", SlapPainVoice.bundledClipsMatchHumanRecordings())
        check("hanfu assets still bundled", HanfuAssetLoader.allBundleFilesPresent())
        check("woman360 self-check still passes", Woman360SelfCheck.run().passed)

        return BattlefieldUpgradeReport(passed: failures.isEmpty, details: details)
    }
}
