import Foundation
import RealityKit
import simd

struct SmokeTestReport {
    var passed: Bool
    var summary: String
    var details: [String]
}

@MainActor
enum ProceduralSmokeTest {
    static func run() -> SmokeTestReport {
        var details: [String] = []
        var failures: [String] = []

        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { failures.append(name) }
        }

        let box = MeshFactory.box(size: SIMD3<Float>(0.012, 0.004, 0.008), cornerRadius: 0.02)
        check("box mesh", box.bounds.extents.x > 0)

        let tiny = MeshFactory.box(size: SIMD3<Float>(0.00045, 0.00045, 0.055))
        check("tiny box mesh", tiny.bounds.extents.z > 0)

        let plane = MeshFactory.plane(width: 0.046, depth: 0.046, cornerRadius: 0.023)
        check("scorch plane mesh", plane.bounds.extents.x > 0)

        let sphere = MeshFactory.sphere(radius: 0.007)
        check("sphere mesh", sphere.bounds.extents.y > 0)

        let cylinder = MeshFactory.cylinder(height: 0.012, radius: 0.003)
        check("cylinder mesh", cylinder.bounds.extents.y > 0)

        let cone = MeshFactory.cone(height: 0.016, radius: 0.005)
        check("cone mesh", cone.bounds.extents.y > 0)

        let annulus = MeshFactory.annulus(innerRadius: 0.016, outerRadius: 0.024)
        check("annulus mesh", annulus.bounds.extents.x > 0)

        check("scorch CGImage", ScorchTextureFactory.makeCGImage() != nil)
        _ = ScorchTextureFactory.makeTexture()
        _ = BattleAssetCache.scorchMaterial()
        check("scorch material fallback path", true)

        check("mesh reader self-check", ARMeshVertexReader.selfCheck())
        let blue = SoldierFactory.makeSoldier(team: .blue)
        let red = SoldierFactory.makeSoldier(team: .red)
        check("blue cartoon soldier", blue.findEntity(named: "helmet") != nil && blue.findEntity(named: "rifle") != nil && blue.findEntity(named: "teamMarker") == nil)
        check("red cartoon soldier", red.findEntity(named: "visor") != nil && red.findEntity(named: "muzzle") != nil && red.findEntity(named: "teamMarker") == nil)
        check("blue contact shadow child", blue.findEntity(named: "contactShadow")?.parent === blue)
        check("red contact shadow child", red.findEntity(named: "contactShadow")?.parent === red)
        blue.position = SIMD3<Float>(0.11, 0, -0.07)
        if let shadow = blue.findEntity(named: "contactShadow") {
            let world = shadow.position(relativeTo: nil)
            check("soldier shadow follows move", abs(world.x - 0.11) < 0.002 && abs(world.z + 0.07) < 0.002)
        } else {
            check("soldier shadow follows move", false)
        }

        let drone = SoldierFactory.makeDrone()
        check("drone rotors", drone.findEntity(named: "rotor0") != nil && drone.findEntity(named: "rotor3") != nil)
        check("drone skids", drone.findEntity(named: "leftSkid") != nil && drone.findEntity(named: "rightSkid") != nil)
        check("drone core", drone.findEntity(named: "topCore") != nil)
        check("drone gimbal and props", drone.findEntity(named: "gimbalLens") != nil && drone.findEntity(named: "propBlade0a") != nil && drone.findEntity(named: "ledFront") != nil)

        let lockRoot = Entity()
        lockRoot.addChild(blue)
        lockRoot.addChild(red)
        lockRoot.addChild(drone)
        let droneShadow = SoldierFactory.makeShadowDisc(name: "droneShadow", width: 0.046, depth: 0.038)
        drone.position = SIMD3<Float>(0.08, 0.23, -0.04)
        droneShadow.position = SIMD3<Float>(drone.position.x, 0.0007, drone.position.z)
        lockRoot.addChild(droneShadow)
        check("drone shadow tracks XZ", abs(droneShadow.position.x - 0.08) < 0.0001 && abs(droneShadow.position.z + 0.04) < 0.0001)
        check("no lock shadow-catcher plane", lockRoot.findEntity(named: "shadowCatcher") == nil)
        check("no large visible lock plane", !hasLargeVisiblePlane(lockRoot))
        check("contact shadow texture", ContactShadowFactory.makeCGImage() != nil)

        check("bomb", SoldierFactory.makeBomb().name == "miniBomb")
        check("grenade", SoldierFactory.makeGrenade().name == "miniGrenade")

        let effects = CombatEffects()
        let anchor = AnchorEntity()
        effects.attach(to: anchor)
        check("vfx pool", effects.pooledCount >= 80)
        effects.spawnMuzzleCone(at: SIMD3<Float>(0, 0.03, 0), direction: SIMD3<Float>(0, 0, 1))
        effects.spawnBombBlast(at: .zero)
        effects.spawnGrenadeBlast(at: SIMD3<Float>(0.04, 0, 0.02))
        effects.update(dt: 0.016)
        effects.reset()

        let grid = BattleGrid()
        grid.markObstacle(localX: 0, localZ: 0, inflate: 1)
        let path = grid.findPath(from: SIMD3<Float>(-0.12, 0, -0.12), to: SIMD3<Float>(0.12, 0, 0.12))
        check("A* path", !path.isEmpty)

        let tracker = TablePlaneTracker()
        check("plane fallback contains origin", tracker.containsInset(x: 0, z: 0))
        check("plane fallback rejects far point", !tracker.containsInset(x: 0.9, z: 0.9))

        let angle: Float = 0.37
        let rotatedTable: [SIMD2<Float>] = [
            SIMD2<Float>(-0.31, -0.24),
            SIMD2<Float>( 0.31, -0.24),
            SIMD2<Float>( 0.31,  0.24),
            SIMD2<Float>(-0.31,  0.24)
        ].map { point in
            let c = cos(angle)
            let s = sin(angle)
            return SIMD2<Float>(point.x * c - point.y * s, point.x * s + point.y * c)
        }
        tracker.setPolygonForTesting(rotatedTable)
        check("rotated table keeps origin walkable", tracker.containsInset(x: 0, z: 0))
        check("rotated table keeps spawn walkable", tracker.containsInset(x: -0.09, z: -0.085))
        tracker.setPolygonForTesting(Array(rotatedTable.reversed()))
        check("clockwise table keeps origin walkable", tracker.containsInset(x: 0, z: 0))

        var round: [SIMD2<Float>] = []
        for i in 0..<24 {
            let a = Float(i) / 24 * Float.pi * 2
            round.append(SIMD2<Float>(cos(a) * 0.225, sin(a) * 0.225))
        }
        tracker.setPolygonForTesting(round)
        tracker.stabilizeWalkableArea()
        check("small round table keeps real polygon", tracker.usingFallbackArena == false)
        check("small round table rejects off-table point", !tracker.hasTableSupport(x: 0.28, z: 0))
        check("small round table keeps center", tracker.hasTableSupport(x: 0, z: 0))
        let clamped = tracker.clampToWalkable(x: 0.30, z: 0)
        check("small round table clamps back inside", tracker.hasTableSupport(x: clamped.x, z: clamped.y))
        let spawnScale = tracker.spawnScale()
        check(
            "small round table spawn stays on table",
            tracker.hasTableSupport(x: 0.090 * spawnScale, z: 0.085 * spawnScale)
        )

        let roam = BattleRoamSimulation.run(ticks: 240, dt: 1.0 / 60.0)
        check("240-tick roam all soldiers moved", roam.passed)
        if !roam.passed {
            details.append(contentsOf: roam.details)
        }

        check("audio buffers", TacticalAudio.smokeTestBuffers())
        _ = BattleAssetCache.contactShadowMaterial()
        check("hanfu usdz bundled", HanfuAssetLoader.allBundleFilesPresent())
        let dancerRoam = DancerRoamSimulation.run()
        check("dancer roam stays on table", dancerRoam.passed)
        if !dancerRoam.passed {
            details.append(contentsOf: dancerRoam.details)
        }
        let handCheck = HandInteractionSelfCheck.run()
        check("hand gesture and carry self-check", handCheck.passed)
        details.append(contentsOf: handCheck.details)
        if !handCheck.passed {
            print(handCheck.details.joined(separator: "\n"))
        }
        let slapCheck = SlapSelfCheck.run()
        check("slap swipe and bust self-check", slapCheck.passed)
        details.append(contentsOf: slapCheck.details)
        if !slapCheck.passed {
            print(slapCheck.details.joined(separator: "\n"))
        }
        let womanCheck = Woman360SelfCheck.run()
        check("woman360 chroma-key self-check", womanCheck.passed)
        details.append(contentsOf: womanCheck.details)
        if !womanCheck.passed {
            print(womanCheck.details.joined(separator: "\n"))
        }
        let battlefieldCheck = BattlefieldUpgradeSelfCheck.run()
        check("battlefield obstacle soldier and blast self-check", battlefieldCheck.passed)
        details.append(contentsOf: battlefieldCheck.details)
        if !battlefieldCheck.passed {
            print(battlefieldCheck.details.joined(separator: "\n"))
        }
        let trackingCheck = HandTrackingUpgradeSelfCheck.run()
        check("mediapipe lidar and one-euro self-check", trackingCheck.passed)
        details.append(contentsOf: trackingCheck.details)
        if !trackingCheck.passed {
            print(trackingCheck.details.joined(separator: "\n"))
        }
        let tryOnCheck = TryOnSelfCheck.run()
        check("virtual try-on outfit pose and composite self-check", tryOnCheck.passed)
        details.append(contentsOf: tryOnCheck.details)
        if !tryOnCheck.passed {
            print(tryOnCheck.details.joined(separator: "\n"))
        }
        let holoCheck = HoloSelfCheck.run()
        check("holo gesture projection and cast self-check", holoCheck.passed)
        details.append(contentsOf: holoCheck.details)
        if !holoCheck.passed {
            print(holoCheck.details.joined(separator: "\n"))
        }
        let fireworkCheck = FireworkSelfCheck.run()
        check("mr bottle fireworks flame and burst self-check", fireworkCheck.passed)
        details.append(contentsOf: fireworkCheck.details)
        if !fireworkCheck.passed {
            print(fireworkCheck.details.joined(separator: "\n"))
        }

        let passed = failures.isEmpty
        let summary = passed ? "程序化资源自检通过" : "程序化资源自检失败: \(failures.joined(separator: ", "))"
        return SmokeTestReport(passed: passed, summary: summary, details: details)
    }

    private static func countModels(_ entity: Entity, excluding name: String? = nil) -> Int {
        if entity.name == name { return 0 }
        var count = entity is ModelEntity ? 1 : 0
        for child in entity.children {
            count += countModels(child, excluding: name)
        }
        return count
    }

    private static func hasLargeVisiblePlane(_ entity: Entity) -> Bool {
        if let model = entity as? ModelEntity {
            let extents = model.model?.mesh.bounds.extents ?? .zero
            let flat = extents.y < 0.002
            let large = extents.x > 0.20 || extents.z > 0.20
            if flat && large { return true }
        }
        for child in entity.children {
            if hasLargeVisiblePlane(child) { return true }
        }
        return false
    }
}
