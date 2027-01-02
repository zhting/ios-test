import CoreGraphics
import Foundation
import RealityKit
import simd

@MainActor
enum FireworkSelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true

        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        // 1. Flame detector: detects warm flickering lighter flame & rejects uniform bright white wall
        var detector = FireworkFlameDetector()
        let viewport = CGSize(width: 390, height: 844)
        let whiteWall = FireworkFlameDetector.syntheticSample(flameCenter: nil, brightWhiteWall: true)
        let whiteResult = detector.update(sample: whiteWall, displayTransform: .identity, viewportSize: viewport)
        check("firework flame detector rejects bright white wall", !whiteResult.detected)

        detector.reset()
        let f1 = FireworkFlameDetector.syntheticSample(flameCenter: SIMD2<Float>(0.50, 0.55), radius: 5, flickerPhase: 0)
        let f2 = FireworkFlameDetector.syntheticSample(flameCenter: SIMD2<Float>(0.50, 0.55), radius: 5, flickerPhase: 1)
        _ = detector.update(sample: f1, displayTransform: .identity, viewportSize: viewport)
        let flameResult = detector.update(sample: f2, displayTransform: .identity, viewportSize: viewport)
        check("firework flame detector locks warm lighter flame", flameResult.detected && flameResult.screenPoint != nil)

        // 2. 3D procedural rockets, painted body textures, and virtual bottles
        for style in FireworkStyle.allCases {
            let img = FireworkRocketFactory.makePaintedBodyCGImage(style: style)
            let rocket = FireworkRocketFactory.makeRocket(style: style)
            let ok = img != nil
                && rocket.findEntity(named: "rocketBody") != nil
                && rocket.findEntity(named: "rocketCone") != nil
                && rocket.findEntity(named: "fuseTarget") != nil
                && rocket.findEntity(named: "thrustGlow") != nil
            check("firework rocket \(style.chineseName) built", ok)
        }
        let bottle = FireworkRocketFactory.makeVirtualBottle(.greenMedium)
        check("firework virtual glass bottle built", bottle.children.count >= 5)

        // 3. Rocket launch & explosion lifecycle state machine
        var slot = FireworkSlotState(
            id: 0,
            style: .crimsonGold,
            bottleMouthWorld: SIMD3<Float>(0, 0.20, -0.60),
            hasVirtualBottle: true
        )
        check("firework slot loads rocket", slot.loadRocket() && slot.phase == .ready)
        check("firework slot ignites", slot.ignite())

        var launched = false
        var exploded = false
        var restored = false
        for _ in 0..<240 {
            let ev = slot.step(dt: 1.0 / 60.0)
            switch ev {
            case .launched: launched = true
            case .exploded: exploded = true
            case .ringRestored: restored = true
            case .none: break
            }
        }
        check("firework lifecycle launches explodes and restores ring", launched && exploded && restored)

        // 4. Pooled 3D particle burst & procedural audio buffers
        let anchor = AnchorEntity()
        let fx = FireworkEffectsSystem(poolSize: 160)
        fx.attach(to: anchor)
        fx.spawnFuseSparks(at: .zero, count: 4)
        fx.spawnLaunchTrail(at: SIMD3<Float>(0, 0.4, 0), style: .violetStar)
        fx.spawnBurst(at: SIMD3<Float>(0, 1.5, 0), style: .cyanBurst)
        fx.update(dt: 0.016)
        check("firework particle pool spawns bursts", fx.pooledCount >= 160 && fx.activeParticleCount >= 60)
        fx.reset()
        check("firework audio buffers ready", FireworkAudioEngine.smokeTestBuffers())

        return (passed, details)
    }
}
