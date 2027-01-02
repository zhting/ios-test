import CoreGraphics
import Foundation
import RealityKit
import UIKit
import simd

/// Procedural 3D cartoon firework rockets (matching the crimson, violet, and cyan
/// painted festival rockets from the MR demo), glowing bottle rings, optional
/// translucent virtual glass bottles, and a pooled 3D spark / burst particle system.
@MainActor
enum FireworkRocketFactory {
    private static var bodyTextures: [FireworkStyle: TextureResource] = [:]

    static func makeBottleRing() -> ModelEntity {
        let ring = ModelEntity(
            mesh: MeshFactory.annulus(innerRadius: 0.017, outerRadius: 0.022),
            materials: [MaterialFactory.transparentUnlit(UIColor(red: 0.24, green: 0.96, blue: 0.72, alpha: 1), opacity: 0.88)]
        )
        ring.name = "bottleTargetRing"
        return ring
    }

    static func makeVirtualBottle(_ kind: FireworkBottleVisual) -> Entity {
        let root = Entity()
        root.name = "virtualBottle"
        let h = kind.height
        let r = kind.bodyRadius

        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: kind.tint)
        glass.roughness = .init(floatLiteral: 0.14)
        glass.metallic = .init(floatLiteral: 0.05)
        glass.blending = .transparent(opacity: .init(floatLiteral: kind == .clearTall ? 0.36 : 0.62))

        let bodyH = h * 0.60
        let body = ModelEntity(mesh: MeshFactory.cylinder(height: bodyH, radius: r), materials: [glass])
        body.position = SIMD3<Float>(0, bodyH * 0.5, 0)
        root.addChild(body)

        let shoulderH = h * 0.16
        let shoulder = ModelEntity(mesh: MeshFactory.cone(height: shoulderH * 1.5, radius: r), materials: [glass])
        shoulder.position = SIMD3<Float>(0, bodyH + shoulderH * 0.5, 0)
        root.addChild(shoulder)

        let neckH = h * 0.26
        let neck = ModelEntity(mesh: MeshFactory.cylinder(height: neckH, radius: r * 0.36), materials: [glass])
        neck.position = SIMD3<Float>(0, h - neckH * 0.5, 0)
        root.addChild(neck)

        let lip = ModelEntity(
            mesh: MeshFactory.cylinder(height: 0.010, radius: r * 0.43),
            materials: [MaterialFactory.transparentUnlit(kind.tint, opacity: 0.75)]
        )
        lip.position = SIMD3<Float>(0, h - 0.005, 0)
        root.addChild(lip)

        // Subtle label band around mid bottle
        var labelMat = SimpleMaterial()
        labelMat.color = .init(tint: UIColor(red: 0.90, green: 0.88, blue: 0.82, alpha: 0.82))
        labelMat.roughness = 0.75
        let label = ModelEntity(mesh: MeshFactory.cylinder(height: bodyH * 0.36, radius: r + 0.0006), materials: [labelMat])
        label.position = SIMD3<Float>(0, bodyH * 0.48, 0)
        root.addChild(label)

        // Ground contact shadow
        let shadow = SoldierFactory.makeShadowDisc(name: "bottleShadow", width: r * 2.8, depth: r * 2.8)
        shadow.position = SIMD3<Float>(0, 0.001, 0)
        root.addChild(shadow)

        return root
    }

    static func makeRocket(style: FireworkStyle) -> Entity {
        let root = Entity()
        root.name = "fireworkRocket"

        // Wooden guide stick dipping into the bottle neck
        let stick = ModelEntity(
            mesh: MeshFactory.cylinder(height: 0.145, radius: 0.0028),
            materials: [MaterialFactory.unlit(UIColor(red: 0.92, green: 0.70, blue: 0.36, alpha: 1))]
        )
        stick.name = "rocketStick"
        stick.position = SIMD3<Float>(0, 0.025, 0)
        root.addChild(stick)

        // Painted cylindrical rocket body
        let bodyRadius: Float = 0.024
        let bodyHeight: Float = 0.072
        let bodyMat = makePaintedBodyMaterial(style: style)
        let body = ModelEntity(mesh: MeshFactory.cylinder(height: bodyHeight, radius: bodyRadius), materials: [bodyMat])
        body.name = "rocketBody"
        body.position = SIMD3<Float>(0, 0.118, 0)
        root.addChild(body)

        // Bottom nozzle cap
        let nozzle = ModelEntity(
            mesh: MeshFactory.cylinder(height: 0.008, radius: bodyRadius * 0.82),
            materials: [MaterialFactory.unlit(UIColor(red: 0.96, green: 0.46, blue: 0.18, alpha: 1))]
        )
        nozzle.position = SIMD3<Float>(0, 0.080, 0)
        root.addChild(nozzle)

        // Conical nose cap with accent trim ring & bright tip bead
        let coneHeight: Float = 0.062
        let coneMat = MaterialFactory.unlit(style.primaryColor)
        let cone = ModelEntity(mesh: MeshFactory.cone(height: coneHeight, radius: bodyRadius * 1.18), materials: [coneMat])
        cone.name = "rocketCone"
        cone.position = SIMD3<Float>(0, 0.154 + coneHeight * 0.5, 0)
        root.addChild(cone)

        let brim = ModelEntity(
            mesh: MeshFactory.cylinder(height: 0.007, radius: bodyRadius * 1.21),
            materials: [MaterialFactory.unlit(style.accentColor)]
        )
        brim.position = SIMD3<Float>(0, 0.155, 0)
        root.addChild(brim)

        let tipCap = ModelEntity(
            mesh: MeshFactory.sphere(radius: 0.007),
            materials: [MaterialFactory.unlit(style.accentColor)]
        )
        tipCap.position = SIMD3<Float>(0, 0.154 + coneHeight - 0.002, 0)
        root.addChild(tipCap)

        // Side fuse cord protruding out to the right
        let fuseStem = ModelEntity(
            mesh: MeshFactory.cylinder(height: 0.036, radius: 0.0022),
            materials: [MaterialFactory.unlit(UIColor(red: 0.78, green: 0.68, blue: 0.54, alpha: 1))]
        )
        fuseStem.name = "rocketFuse"
        fuseStem.position = SIMD3<Float>(0.033, 0.090, 0.006)
        fuseStem.orientation = simd_quatf(angle: -.pi / 2.2, axis: SIMD3<Float>(0, 0, 1))
        root.addChild(fuseStem)

        // Glowing orange circular crosshair target at the fuse tip (just like the reference demo)
        let fuseTarget = Entity()
        fuseTarget.name = "fuseTarget"
        fuseTarget.position = SIMD3<Float>(0.054, 0.088, 0.012)

        let targetOrange = UIColor(red: 1.0, green: 0.58, blue: 0.14, alpha: 1)
        let outerRing = ModelEntity(
            mesh: MeshFactory.annulus(innerRadius: 0.011, outerRadius: 0.014),
            materials: [MaterialFactory.transparentUnlit(targetOrange, opacity: 0.92)]
        )
        outerRing.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        fuseTarget.addChild(outerRing)

        let halo = ModelEntity(
            mesh: MeshFactory.sphere(radius: 0.011),
            materials: [MaterialFactory.transparentUnlit(targetOrange, opacity: 0.28)]
        )
        fuseTarget.addChild(halo)

        let barH = ModelEntity(
            mesh: MeshFactory.box(size: SIMD3<Float>(0.016, 0.002, 0.002)),
            materials: [MaterialFactory.unlit(UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1))]
        )
        let barV = ModelEntity(
            mesh: MeshFactory.box(size: SIMD3<Float>(0.002, 0.016, 0.002)),
            materials: [MaterialFactory.unlit(UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1))]
        )
        fuseTarget.addChild(barH)
        fuseTarget.addChild(barV)
        root.addChild(fuseTarget)

        // Thruster exhaust glow sphere (hidden until launch)
        let thrustGlow = ModelEntity(
            mesh: MeshFactory.sphere(radius: 0.044),
            materials: [MaterialFactory.transparentUnlit(style.primaryColor, opacity: 0.58)]
        )
        thrustGlow.name = "thrustGlow"
        thrustGlow.position = SIMD3<Float>(0, 0.064, 0)
        thrustGlow.isEnabled = false
        root.addChild(thrustGlow)

        return root
    }

    static func makePaintedBodyCGImage(style: FireworkStyle) -> CGImage? {
        let w = 256
        let h = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { uiCtx in
            let ctx = uiCtx.cgContext
            ctx.setFillColor(style.primaryColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

            // Top & bottom festival accent stripes
            ctx.setFillColor(style.accentColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: 14))
            ctx.fill(CGRect(x: 0, y: h - 18, width: w, height: 18))

            // Dark decorative band with repeating 4-point star medallions
            ctx.setFillColor(UIColor(white: 0.12, alpha: 0.82).cgColor)
            ctx.fill(CGRect(x: 0, y: 34, width: w, height: 50))

            for i in 0..<4 {
                let cx = CGFloat(i) * 64 + 32
                let cy: CGFloat = 59
                ctx.setFillColor(style.accentColor.cgColor)
                let star = CGMutablePath()
                let outerR: CGFloat = 17
                let innerR: CGFloat = 5
                for p in 0..<8 {
                    let a = CGFloat(p) * .pi / 4
                    let r = p % 2 == 0 ? outerR : innerR
                    let pt = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
                    if p == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
                }
                star.closeSubpath()
                ctx.addPath(star)
                ctx.fillPath()
            }

            // Crisp white zigzag stripe along lower border
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(4)
            for x in stride(from: 0, to: w, by: 16) {
                ctx.move(to: CGPoint(x: CGFloat(x), y: 94))
                ctx.addLine(to: CGPoint(x: CGFloat(x + 8), y: 106))
                ctx.addLine(to: CGPoint(x: CGFloat(x + 16), y: 94))
            }
            ctx.strokePath()
        }.cgImage
    }

    private static func makePaintedBodyMaterial(style: FireworkStyle) -> UnlitMaterial {
        if let cached = bodyTextures[style] {
            var mat = UnlitMaterial()
            mat.color = .init(tint: .white, texture: .init(cached))
            return mat
        }
        if let cg = makePaintedBodyCGImage(style: style),
           let tex = try? TextureResource.generate(from: cg, withName: "fw-body-\(style.rawValue)", options: .init(semantic: .color)) {
            bodyTextures[style] = tex
            var mat = UnlitMaterial()
            mat.color = .init(tint: .white, texture: .init(tex))
            return mat
        }
        return MaterialFactory.unlit(style.primaryColor)
    }
}

/// Pooled 3D particle & flash system for fuse sparks, launch trails, and full-sky bursts.
@MainActor
final class FireworkEffectsSystem {
    private struct Particle {
        let entity: ModelEntity
        var active = false
        var velocity = SIMD3<Float>.zero
        var gravity: Float = 1.6
        var drag: Float = 1.2
        var age: Float = 0
        var lifetime: Float = 1.0
        var baseScale: Float = 1.0
        var twinklePhase: Float = 0
    }

    private struct FlashLight {
        let entity: ModelEntity
        let light: PointLight
        var active = false
        var age: Float = 0
        var lifetime: Float = 0.4
        var maxScale: Float = 0.35
    }

    private let root = Entity()
    private var particles: [Particle] = []
    private var cursor = 0
    private var flash: FlashLight?
    private var styleMaterials: [FireworkStyle: [UnlitMaterial]] = [:]
    private var sparkMaterials: [UnlitMaterial] = []

    var pooledCount: Int { particles.count }

    init(poolSize: Int = 220) {
        root.name = "fireworkEffectsRoot"
        prepareMaterials()
        let sphere = MeshFactory.sphere(radius: 0.011)
        particles.reserveCapacity(poolSize)
        for i in 0..<poolSize {
            let entity = ModelEntity(mesh: sphere, materials: [sparkMaterials[i % sparkMaterials.count]])
            entity.name = "fwP\(i)"
            entity.isEnabled = false
            root.addChild(entity)
            particles.append(Particle(entity: entity))
        }

        let core = ModelEntity(
            mesh: MeshFactory.sphere(radius: 0.08),
            materials: [MaterialFactory.transparentUnlit(UIColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1), opacity: 0.72)]
        )
        core.isEnabled = false
        let light = PointLight()
        light.light.intensity = 4200
        light.light.attenuationRadius = 2.6
        core.addChild(light)
        root.addChild(core)
        flash = FlashLight(entity: core, light: light)
    }

    func attach(to anchor: AnchorEntity) {
        if root.parent !== anchor {
            anchor.addChild(root)
        }
    }

    func reset() {
        for i in particles.indices {
            particles[i].active = false
            particles[i].entity.isEnabled = false
        }
        flash?.active = false
        flash?.entity.isEnabled = false
    }

    func spawnFuseSparks(at worldPos: SIMD3<Float>, count: Int = 3) {
        for _ in 0..<count {
            let vx = Float.random(in: -0.32...0.32)
            let vy = Float.random(in: 0.14...0.52)
            let vz = Float.random(in: -0.32...0.32)
            emit(
                at: worldPos,
                velocity: SIMD3<Float>(vx, vy, vz),
                material: sparkMaterials.randomElement() ?? sparkMaterials[0],
                scale: Float.random(in: 0.34...0.62),
                lifetime: Float.random(in: 0.22...0.42),
                gravity: 2.4,
                drag: 1.8
            )
        }
    }

    func spawnLaunchTrail(at worldPos: SIMD3<Float>, style: FireworkStyle) {
        let palette = styleMaterials[style] ?? sparkMaterials
        for i in 0..<4 {
            let mat = i == 0 ? sparkMaterials[0] : palette[i % palette.count]
            let vx = Float.random(in: -0.14...0.14)
            let vy = Float.random(in: -0.85 ... -0.25)
            let vz = Float.random(in: -0.14...0.14)
            emit(
                at: worldPos + SIMD3<Float>(Float.random(in: -0.01...0.01), -0.02, Float.random(in: -0.01...0.01)),
                velocity: SIMD3<Float>(vx, vy, vz),
                material: mat,
                scale: Float.random(in: 0.55...1.15),
                lifetime: Float.random(in: 0.35...0.68),
                gravity: 1.1,
                drag: 1.6
            )
        }
    }

    func spawnBurst(at worldPos: SIMD3<Float>, style: FireworkStyle) {
        let palette = styleMaterials[style] ?? sparkMaterials

        // Bright central flash + point light
        if var f = flash {
            f.active = true
            f.age = 0
            f.lifetime = 0.42
            f.maxScale = 2.6
            f.entity.position = worldPos
            f.entity.scale = SIMD3<Float>(repeating: 0.35)
            f.entity.isEnabled = true
            f.light.light.color = style.primaryColor
            f.light.light.intensity = 5200
            flash = f
        }

        let starCount = 78
        switch style.burstShape {
        case .chrysanthemum:
            for i in 0..<starCount {
                let dir = fibonacciSphereDirection(index: i, total: starCount)
                let speed = Float.random(in: 0.95...1.55)
                emit(
                    at: worldPos,
                    velocity: dir * speed,
                    material: palette[i % palette.count],
                    scale: Float.random(in: 0.85...1.55),
                    lifetime: Float.random(in: 1.05...1.55),
                    gravity: 0.92,
                    drag: 1.45
                )
            }

        case .doubleRing:
            // Inner bright white-gold sphere + wide tilted purple/pink ring
            for i in 0..<starCount {
                let isRing = i < 42
                let dir: SIMD3<Float>
                let speed: Float
                if isRing {
                    let a = (Float(i) / 42.0) * Float.pi * 2
                    dir = simd_normalize(SIMD3<Float>(cos(a), sin(a) * 0.42, sin(a) * 0.90))
                    speed = Float.random(in: 1.25...1.55)
                } else {
                    dir = fibonacciSphereDirection(index: i - 42, total: starCount - 42)
                    speed = Float.random(in: 0.60...0.95)
                }
                emit(
                    at: worldPos,
                    velocity: dir * speed,
                    material: palette[i % palette.count],
                    scale: isRing ? Float.random(in: 1.0...1.65) : Float.random(in: 0.7...1.15),
                    lifetime: Float.random(in: 1.10...1.65),
                    gravity: 0.85,
                    drag: 1.38
                )
            }

        case .willow:
            // High arcing cyan/gold drooping willow trails
            for i in 0..<starCount {
                var dir = fibonacciSphereDirection(index: i, total: starCount)
                dir.y = dir.y * 0.85 + 0.28
                let speed = Float.random(in: 0.85...1.45)
                emit(
                    at: worldPos,
                    velocity: simd_normalize(dir) * speed,
                    material: palette[i % palette.count],
                    scale: Float.random(in: 0.85...1.50),
                    lifetime: Float.random(in: 1.35...1.90),
                    gravity: 1.22,
                    drag: 1.18
                )
            }
        }
    }

    func update(dt rawDt: Float) {
        let dt = rawDt.isFinite ? min(max(rawDt, 0.001), 0.05) : 0.016

        for i in particles.indices where particles[i].active {
            particles[i].age += dt
            if particles[i].age >= particles[i].lifetime {
                particles[i].active = false
                particles[i].entity.isEnabled = false
                continue
            }
            let dragFactor = max(0, 1 - particles[i].drag * dt)
            particles[i].velocity *= dragFactor
            particles[i].velocity.y -= particles[i].gravity * dt
            particles[i].entity.position += particles[i].velocity * dt

            let lifeFrac = particles[i].age / particles[i].lifetime
            let twinkle = 0.72 + 0.35 * abs(sin(particles[i].age * 22 + particles[i].twinklePhase))
            let shrink = max(0.05, (1 - lifeFrac * lifeFrac) * twinkle)
            let s = particles[i].baseScale * shrink
            particles[i].entity.scale = SIMD3<Float>(repeating: s)
        }

        if var f = flash, f.active {
            f.age += dt
            if f.age >= f.lifetime {
                f.active = false
                f.entity.isEnabled = false
            } else {
                let p = f.age / f.lifetime
                let s = 0.35 + f.maxScale * sin(min(1, p * 2.2) * .pi * 0.5) * (1 - p * 0.65)
                f.entity.scale = SIMD3<Float>(repeating: max(0.05, s))
                f.light.light.intensity = max(0, 5200 * (1 - p))
            }
            flash = f
        }
    }

    var activeParticleCount: Int {
        particles.reduce(0) { $0 + ($1.active ? 1 : 0) }
    }

    private func emit(
        at position: SIMD3<Float>,
        velocity: SIMD3<Float>,
        material: UnlitMaterial,
        scale: Float,
        lifetime: Float,
        gravity: Float,
        drag: Float
    ) {
        let idx = cursor % particles.count
        cursor += 1
        particles[idx].active = true
        particles[idx].velocity = velocity
        particles[idx].gravity = gravity
        particles[idx].drag = drag
        particles[idx].age = 0
        particles[idx].lifetime = lifetime
        particles[idx].baseScale = scale
        particles[idx].twinklePhase = Float.random(in: 0...(.pi * 2))

        let entity = particles[idx].entity
        entity.position = position
        entity.scale = SIMD3<Float>(repeating: scale)
        entity.model?.materials = [material]
        entity.isEnabled = true
    }

    private func prepareMaterials() {
        sparkMaterials = [
            MaterialFactory.unlit(UIColor(red: 1.0, green: 0.92, blue: 0.58, alpha: 1)),
            MaterialFactory.unlit(UIColor(red: 1.0, green: 0.64, blue: 0.18, alpha: 1)),
            MaterialFactory.unlit(UIColor(red: 1.0, green: 0.98, blue: 0.92, alpha: 1))
        ]
        for style in FireworkStyle.allCases {
            styleMaterials[style] = style.burstPalette.map { MaterialFactory.unlit($0) }
        }
    }

    private func fibonacciSphereDirection(index: Int, total: Int) -> SIMD3<Float> {
        let n = max(total, 1)
        let goldenAngle = Float.pi * (3 - sqrt(5))
        let y = 1 - (Float(index) / Float(max(n - 1, 1))) * 2
        let r = sqrt(max(0, 1 - y * y))
        let theta = goldenAngle * Float(index)
        return SIMD3<Float>(cos(theta) * r, y, sin(theta) * r)
    }
}
