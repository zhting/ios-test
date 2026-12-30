import RealityKit
import UIKit
import simd

enum EffectKind {
    case tracer
    case flash
    case muzzleCone
    case muzzleStar
    case spark
    case sparkStreak
    case debris
    case fireball
    case smoke
    case shockwave
    case darkSmoke
    case dust
    case scorch
}

final class PooledEffect {
    let entity: ModelEntity
    let kind: EffectKind
    var velocity: SIMD3<Float> = .zero
    var life: Float = 0
    var maxLife: Float = 0
    var grow: Float = 0
    var spin: Float = 0
    var active = false
    var blastID = 0

    init(entity: ModelEntity, kind: EffectKind) {
        self.entity = entity
        self.kind = kind
        entity.isEnabled = false
    }
}

/// Preallocated combat VFX so firing never hitches on entity allocation.
@MainActor
final class CombatEffects {
    private var pool: [PooledEffect] = []
    private weak var anchor: AnchorEntity?
    private let maxScorch = 4
    private let maxConcurrentBlasts = 4
    private var fireYellow: UnlitMaterial?
    private var fireOrange: UnlitMaterial?
    private var fireRed: UnlitMaterial?
    private var nextBlastID = 1
    private var liveBlastIDs: [Int] = []
    private(set) var lastBlastLayerCount = 0
    private(set) var meshAllocationCount = 0
    private(set) var textureAllocationCount = 0

    func attach(to anchor: AnchorEntity) {
        reset()
        self.anchor = anchor
        pool.reserveCapacity(220)
        meshAllocationCount = 0
        textureAllocationCount = 0
        fireYellow = BattleAssetCache.unlit(key: "fire-yellow", color: UIColor(red: 1.0, green: 0.94, blue: 0.42, alpha: 1), opacity: 0.92)
        fireOrange = BattleAssetCache.unlit(key: "fire-orange", color: UIColor(red: 1.0, green: 0.48, blue: 0.08, alpha: 1), opacity: 0.88)
        fireRed = BattleAssetCache.unlit(key: "fire-red", color: UIColor(red: 0.78, green: 0.12, blue: 0.04, alpha: 1), opacity: 0.78)
        for _ in 0..<32 { pool.append(make(.tracer, mesh: MeshFactory.box(size: SIMD3<Float>(0.0011, 0.0011, 0.028)), color: UIColor(red: 1.0, green: 0.86, blue: 0.28, alpha: 1), opacity: 1)) }
        for _ in 0..<16 { pool.append(make(.flash, mesh: MeshFactory.sphere(radius: 0.010), color: UIColor(red: 1, green: 0.98, blue: 0.82, alpha: 1), opacity: 1)) }
        for _ in 0..<12 { pool.append(make(.muzzleCone, mesh: MeshFactory.cone(height: 0.022, radius: 0.0072), color: UIColor(red: 1.0, green: 0.62, blue: 0.12, alpha: 1), opacity: 0.94)) }
        for _ in 0..<24 { pool.append(make(.muzzleStar, mesh: MeshFactory.box(size: SIMD3<Float>(0.016, 0.0016, 0.0016)), color: UIColor(red: 1.0, green: 0.94, blue: 0.55, alpha: 1), opacity: 1)) }
        for _ in 0..<28 { pool.append(make(.spark, mesh: MeshFactory.sphere(radius: 0.0018), color: UIColor(red: 1, green: 0.72, blue: 0.18, alpha: 1), opacity: 1)) }
        for _ in 0..<64 { pool.append(make(.sparkStreak, mesh: MeshFactory.box(size: SIMD3<Float>(0.0012, 0.0012, 0.016)), color: UIColor(red: 1.0, green: 0.78, blue: 0.22, alpha: 1), opacity: 1)) }
        for _ in 0..<28 { pool.append(make(.debris, mesh: MeshFactory.box(size: SIMD3<Float>(0.0022, 0.0016, 0.0024)), color: UIColor(white: 0.10, alpha: 1), opacity: 1)) }
        for _ in 0..<40 { pool.append(makeFireball()) }
        for _ in 0..<16 { pool.append(make(.smoke, mesh: MeshFactory.sphere(radius: 0.007), color: UIColor(white: 0.58, alpha: 1), opacity: 0.34)) }
        for _ in 0..<4 { pool.append(make(.shockwave, mesh: MeshFactory.annulus(innerRadius: 0.016, outerRadius: 0.024), color: UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 1), opacity: 0.82)) }
        for _ in 0..<48 { pool.append(make(.darkSmoke, mesh: MeshFactory.sphere(radius: 0.012), color: UIColor(white: 0.18, alpha: 1), opacity: 0.46)) }
        for _ in 0..<8 { pool.append(make(.dust, mesh: MeshFactory.sphere(radius: 0.005), color: UIColor(red: 0.62, green: 0.50, blue: 0.32, alpha: 1), opacity: 0.40)) }
        for _ in 0..<maxScorch {
            let entity = ModelEntity(
                mesh: MeshFactory.plane(width: 0.052, depth: 0.052, cornerRadius: 0.014),
                materials: [BattleAssetCache.scorchMaterial()]
            )
            entity.isEnabled = false
            pool.append(PooledEffect(entity: entity, kind: .scorch))
        }
        for item in pool {
            anchor.addChild(item.entity)
        }
    }

    func reset() {
        for item in pool {
            item.entity.removeFromParent()
        }
        pool.removeAll()
        anchor = nil
        lastBlastLayerCount = 0
        liveBlastIDs.removeAll()
        nextBlastID = 1
    }

    func spawnTracer(from start: SIMD3<Float>, direction: SIMD3<Float>, color: UIColor, speed: Float, life: Float) {
        guard let item = acquire(.tracer) else { return }
        let green = color.cgColor.components?.dropFirst().first ?? 0
        let key = green > 0.75 ? "tracer-gold" : "tracer-orange"
        let glow = green > 0.75
            ? UIColor(red: 1.0, green: 0.88, blue: 0.28, alpha: 1)
            : UIColor(red: 1.0, green: 0.52, blue: 0.12, alpha: 1)
        item.entity.model?.materials = [BattleAssetCache.unlit(key: key, color: glow)]
        item.entity.position = start
        item.entity.scale = SIMD3<Float>(1, 1, 1.15)
        item.entity.look(at: start + direction, from: start, relativeTo: anchor)
        item.velocity = direction * speed
        item.life = life
        item.maxLife = life
        item.grow = 0
        activate(item)
    }

    func spawnFlash(at position: SIMD3<Float>) {
        guard let item = acquire(.flash) else { return }
        item.entity.position = position
        item.entity.scale = SIMD3<Float>(repeating: 1)
        item.velocity = .zero
        item.life = 0.09
        item.maxLife = 0.09
        item.grow = 0
        activate(item)
    }

    func spawnMuzzleCone(at position: SIMD3<Float>, direction: SIMD3<Float>) {
        spawnFlash(at: position)
        spawnMuzzleStar(at: position, direction: direction)
        guard let item = acquire(.muzzleCone) else { return }
        item.entity.position = position
        item.entity.scale = SIMD3<Float>(repeating: 1)
        let tip = position + simd_normalize(direction) * 0.02
        item.entity.look(at: tip, from: position, relativeTo: anchor)
        item.entity.orientation *= simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        item.velocity = .zero
        item.life = 0.055
        item.maxLife = 0.055
        item.grow = 0.8
        activate(item)
    }

    func spawnRicochet(at position: SIMD3<Float>) {
        spawnFlash(at: position)
        for _ in 0..<8 {
            guard let item = acquire(.spark) else { break }
            item.entity.position = position
            item.entity.scale = SIMD3<Float>(repeating: 1.15)
            item.velocity = SIMD3<Float>(
                Float.random(in: -0.14...0.14),
                Float.random(in: 0.06...0.18),
                Float.random(in: -0.14...0.14)
            )
            item.life = Float.random(in: 0.14...0.26)
            item.maxLife = item.life
            item.grow = 0
            activate(item)
        }
        if let dust = acquire(.dust) {
            dust.entity.position = position + SIMD3<Float>(0, 0.004, 0)
            dust.entity.scale = SIMD3<Float>(repeating: 0.8)
            dust.velocity = SIMD3<Float>(0, 0.02, 0)
            dust.life = 0.42
            dust.maxLife = 0.42
            dust.grow = 0.06
            activate(dust)
        }
    }

    func spawnTrailPuff(at position: SIMD3<Float>) {
        guard let smoke = acquire(.smoke) else { return }
        smoke.entity.position = position
        smoke.entity.scale = SIMD3<Float>(repeating: 0.55)
        smoke.velocity = SIMD3<Float>(0, 0.012, 0)
        smoke.life = 0.38
        smoke.maxLife = 0.38
        smoke.grow = 0.04
        activate(smoke)
    }

    func glowingMaterialsAreUnlit() -> Bool {
        let kinds: [EffectKind] = [.tracer, .flash, .muzzleCone, .muzzleStar, .spark, .fireball, .shockwave]
        return pool.filter { kinds.contains($0.kind) }.allSatisfy { item in
            guard let materials = item.entity.model?.materials, !materials.isEmpty else { return false }
            return materials.allSatisfy { $0 is UnlitMaterial }
        }
    }

    func spawnHit(at position: SIMD3<Float>, explosive: Bool) {
        spawnFlash(at: position)
        let sparkCount = explosive ? 6 : 3
        for _ in 0..<sparkCount {
            guard let item = acquire(.spark) else { break }
            item.entity.position = position
            item.entity.scale = SIMD3<Float>(repeating: 1)
            item.velocity = SIMD3<Float>(
                Float.random(in: -0.08...0.08),
                Float.random(in: 0.04...0.12),
                Float.random(in: -0.08...0.08)
            )
            item.life = Float.random(in: 0.16...0.28)
            item.maxLife = item.life
            item.grow = 0
            activate(item)
        }
        if explosive, let fire = acquire(.fireball) {
            fire.entity.position = position
            fire.entity.scale = SIMD3<Float>(repeating: 0.7)
            fire.velocity = SIMD3<Float>(0, 0.03, 0)
            fire.life = 0.22
            fire.maxLife = 0.22
            fire.grow = 1.8
            activate(fire)
        }
        if let smoke = acquire(.smoke) {
            smoke.entity.position = position + SIMD3<Float>(0, 0.004, 0)
            smoke.entity.scale = SIMD3<Float>(repeating: 1)
            smoke.velocity = SIMD3<Float>(0, 0.025, 0)
            smoke.life = explosive ? 0.55 : 0.38
            smoke.maxLife = smoke.life
            smoke.grow = explosive ? 0.08 : 0.045
            activate(smoke)
        }
    }

    func spawnBombBlast(at position: SIMD3<Float>) {
        spawnLayeredBlast(at: position, scale: 1.0)
        spawnScorch(at: position)
        lastBlastLayerCount = 5
    }

    func spawnGrenadeBlast(at position: SIMD3<Float>) {
        spawnLayeredBlast(at: position, scale: 0.72)
        spawnScorch(at: position, radiusScale: 0.78)
        lastBlastLayerCount = 5
    }

    func spawnScorch(at position: SIMD3<Float>, radiusScale: Float = 1) {
        recycleOldestScorchIfNeeded()
        guard let item = acquire(.scorch) else { return }
        let life = Float.random(in: 12...15)
        item.entity.position = SIMD3<Float>(position.x, 0.0008, position.z)
        item.entity.orientation = simd_quatf(angle: Float.random(in: 0...(.pi * 2)), axis: SIMD3<Float>(0, 1, 0))
        item.entity.scale = SIMD3<Float>(radiusScale, 1, radiusScale)
        item.velocity = .zero
        item.life = life
        item.maxLife = life
        item.grow = 0
        activate(item)
    }

    func update(dt: Float) {
        let step = dt.isFinite ? min(max(dt, 0), 0.05) : 0.016
        for item in pool where item.active {
            item.life -= step
            item.entity.position += item.velocity * step
            if item.kind == .spark || item.kind == .debris || item.kind == .sparkStreak {
                item.velocity.y -= 0.85 * step
                if item.entity.position.y < 0.0015, item.velocity.y < 0 {
                    item.entity.position.y = 0.0015
                    item.velocity.y = abs(item.velocity.y) * 0.38
                    item.velocity.x *= 0.72
                    item.velocity.z *= 0.72
                }
            }
            if item.kind == .sparkStreak || item.kind == .debris {
                let speed = simd_length(item.velocity)
                if speed > 0.001 {
                    let dir = item.velocity / speed
                    item.entity.look(at: item.entity.position + dir, from: item.entity.position, relativeTo: anchor)
                }
            }
            if item.kind == .darkSmoke || item.kind == .fireball {
                item.entity.orientation *= simd_quatf(angle: item.spin * step, axis: SIMD3<Float>(0, 1, 0))
            }
            if item.kind == .fireball {
                let t = 1 - max(item.life / max(item.maxLife, 0.001), 0)
                let material = t < 0.34 ? fireYellow : (t < 0.68 ? fireOrange : fireRed)
                if let material {
                    item.entity.model?.materials = [material]
                }
            }
            if item.grow > 0 {
                item.entity.scale += SIMD3<Float>(repeating: item.grow * step)
            }
            if item.kind == .smoke || item.kind == .fireball || item.kind == .darkSmoke || item.kind == .dust {
                let fade = max(item.life / max(item.maxLife, 0.001), 0)
                item.entity.scale *= (0.998 + 0.002 * fade)
            }
            if item.kind == .shockwave {
                let fade = max(item.life / max(item.maxLife, 0.001), 0)
                item.entity.scale.y = 1
                _ = fade
            }
            if item.kind == .scorch {
                let fade = max(item.life / max(item.maxLife, 0.001), 0)
                let base = item.entity.scale.x > 0.9 ? Float(1) : Float(0.78)
                item.entity.scale = SIMD3<Float>(base, 1, base) * (0.92 + 0.08 * fade)
            }
            if item.life <= 0 {
                item.active = false
                item.entity.isEnabled = false
                if item.blastID != 0 {
                    let stillLive = pool.contains { $0.active && $0.blastID == item.blastID }
                    if !stillLive {
                        liveBlastIDs.removeAll { $0 == item.blastID }
                    }
                    item.blastID = 0
                }
            }
        }
    }

    var pooledCount: Int { pool.count }
    var activeCount: Int { pool.filter(\.active).count }
    var activeKinds: Set<EffectKind> { Set(pool.filter(\.active).map(\.kind)) }

    private func spawnMuzzleStar(at position: SIMD3<Float>, direction: SIMD3<Float>) {
        for angle: Float in [0, .pi / 3, -.pi / 3] {
            guard let item = acquire(.muzzleStar) else { return }
            item.entity.position = position
            item.entity.scale = SIMD3<Float>(repeating: 1)
            let tip = position + simd_normalize(direction) * 0.012
            item.entity.look(at: tip, from: position, relativeTo: anchor)
            item.entity.orientation *= simd_quatf(angle: angle, axis: simd_normalize(direction))
            item.velocity = .zero
            item.life = 0.045
            item.maxLife = 0.045
            item.grow = 0
            activate(item)
        }
    }

    var activeBlastCount: Int { liveBlastIDs.count }

    func stressBlasts(_ count: Int) -> (pooled: Int, children: Int, peakActive: Int, peakBlasts: Int) {
        var peakActive = 0
        var peakBlasts = 0
        let baseline = pooledCount
        for index in 0..<count {
            spawnBombBlast(at: SIMD3<Float>(Float(index % 5) * 0.01, 0, 0))
            for _ in 0..<2 { update(dt: 0.05) }
            peakActive = max(peakActive, activeCount)
            peakBlasts = max(peakBlasts, liveBlastIDs.count)
        }
        return (baseline, anchor?.children.count ?? 0, peakActive, peakBlasts)
    }

    private func spawnLayeredBlast(at position: SIMD3<Float>, scale: Float) {
        recycleOldestBlastIfNeeded()
        let blastID = nextBlastID
        nextBlastID += 1
        liveBlastIDs.append(blastID)
        var layers = 0
        spawnFlash(at: position + SIMD3<Float>(0, 0.016, 0))
        layers += 1

        if let ring = acquire(.shockwave) {
            ring.entity.position = SIMD3<Float>(position.x, 0.0016, position.z)
            ring.entity.scale = SIMD3<Float>(repeating: 0.70 * scale)
            ring.velocity = .zero
            ring.life = 0.32
            ring.maxLife = 0.32
            ring.grow = 6.2 * scale
            ring.blastID = blastID
            activate(ring)
            layers += 1
        }

        let puffCount = scale > 0.85 ? 10 : 8
        for i in 0..<puffCount {
            guard let fire = acquire(.fireball) else { break }
            let angle = Float(i) / Float(puffCount) * (.pi * 2)
            fire.entity.position = position + SIMD3<Float>(cos(angle) * 0.010 * scale, 0.016 * scale, sin(angle) * 0.010 * scale)
            fire.entity.scale = SIMD3<Float>(repeating: Float.random(in: 0.85...1.25) * scale)
            fire.velocity = SIMD3<Float>(cos(angle) * 0.028, 0.070 + Float(i) * 0.003, sin(angle) * 0.028)
            fire.life = Float.random(in: 0.36...0.62)
            fire.maxLife = fire.life
            fire.grow = 2.4 * scale
            if let fireYellow {
                fire.entity.model?.materials = [fireYellow]
            }
            fire.spin = Float.random(in: -4...4)
            fire.blastID = blastID
            activate(fire)
        }
        layers += 1

        for i in 0..<10 {
            guard let smoke = acquire(.darkSmoke) else { break }
            smoke.entity.position = position + SIMD3<Float>(
                Float.random(in: -0.016...0.016),
                0.020 + Float(i) * 0.008,
                Float.random(in: -0.016...0.016)
            )
            smoke.entity.scale = SIMD3<Float>(repeating: 0.85 * scale)
            smoke.velocity = SIMD3<Float>(Float.random(in: -0.016...0.016), 0.048 + Float(i) * 0.004, Float.random(in: -0.016...0.016))
            smoke.life = Float.random(in: 1.6...2.2)
            smoke.maxLife = smoke.life
            smoke.grow = 0.09
            smoke.spin = Float.random(in: -1.6...1.6)
            smoke.blastID = blastID
            activate(smoke)
        }
        layers += 1

        for _ in 0..<16 {
            guard let streak = acquire(.sparkStreak) else { break }
            var raw = SIMD3<Float>(Float.random(in: -1...1), Float.random(in: 0.35...1.0), Float.random(in: -1...1))
            if simd_length(raw) < 0.001 { raw = SIMD3<Float>(0, 1, 0) }
            let dir = simd_normalize(raw)
            streak.entity.position = position + SIMD3<Float>(0, 0.010, 0)
            streak.entity.scale = SIMD3<Float>(repeating: 1)
            streak.velocity = dir * Float.random(in: 0.22...0.48)
            streak.life = Float.random(in: 0.32...0.62)
            streak.maxLife = streak.life
            streak.grow = 0
            streak.blastID = blastID
            activate(streak)
        }
        for _ in 0..<8 {
            guard let speck = acquire(.debris) else { break }
            speck.entity.position = position + SIMD3<Float>(0, 0.008, 0)
            speck.entity.scale = SIMD3<Float>(repeating: Float.random(in: 0.8...1.4))
            speck.velocity = SIMD3<Float>(
                Float.random(in: -0.18...0.18),
                Float.random(in: 0.10...0.26),
                Float.random(in: -0.18...0.18)
            )
            speck.life = Float.random(in: 0.45...0.90)
            speck.maxLife = speck.life
            speck.grow = 0
            speck.blastID = blastID
            activate(speck)
        }
        layers += 1
        lastBlastLayerCount = layers
    }

    private func recycleOldestBlastIfNeeded() {
        guard liveBlastIDs.count >= maxConcurrentBlasts, let oldest = liveBlastIDs.first else { return }
        for item in pool where item.blastID == oldest {
            item.active = false
            item.entity.isEnabled = false
            item.blastID = 0
        }
        liveBlastIDs.removeFirst()
    }

    private func recycleOldestScorchIfNeeded() {
        let active = pool.filter { $0.kind == .scorch && $0.active }
        guard active.count >= maxScorch else { return }
        if let oldest = active.min(by: { $0.life < $1.life }) {
            oldest.active = false
            oldest.entity.isEnabled = false
        }
    }

    private func makeFireball() -> PooledEffect {
        meshAllocationCount += 1
        let entity = ModelEntity(
            mesh: MeshFactory.sphere(radius: 0.014),
            materials: [fireYellow ?? BattleAssetCache.unlit(key: "fire-yellow", color: UIColor(red: 1.0, green: 0.94, blue: 0.42, alpha: 1), opacity: 0.92)]
        )
        entity.isEnabled = false
        return PooledEffect(entity: entity, kind: .fireball)
    }

    private func make(_ kind: EffectKind, mesh: MeshResource, color: UIColor, opacity: Float) -> PooledEffect {
        let key = "fx-\(kind)-\(opacity)"
        meshAllocationCount += 1
        let material = BattleAssetCache.unlit(key: key, color: color, opacity: opacity)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.isEnabled = false
        return PooledEffect(entity: entity, kind: kind)
    }

    private func acquire(_ kind: EffectKind) -> PooledEffect? {
        pool.first { $0.kind == kind && !$0.active }
    }

    private func activate(_ item: PooledEffect) {
        item.active = true
        item.entity.isEnabled = true
    }
}
