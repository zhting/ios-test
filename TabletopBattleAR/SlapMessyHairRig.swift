import RealityKit
import UIKit
import simd

/// Loose hair tufts parented to the head anchor. Hidden until slaps knock strands free.
@MainActor
final class SlapMessyHairRig {
    let root = Entity()
    private var tufts: [Tuft] = []

    private struct Tuft {
        var entity: ModelEntity
        var rest: simd_quatf
        var appearAt: Int
        var side: Float
        var angle: Float = 0
        var velocity: Float = 0
    }

    init() {
        root.name = "slapMessyHair"
        let specs: [(SIMD3<Float>, Float, Int, Float, UIColor)] = [
            (SIMD3<Float>(-0.028, 0.086, 0.048), -0.7, 1, -1, Self.pepper),
            (SIMD3<Float>(-0.046, 0.070, 0.028), -1.1, 1, -1, Self.salt),
            (SIMD3<Float>(-0.018, 0.094, 0.040), -0.35, 2, -1, Self.brown),
            (SIMD3<Float>(0.028, 0.086, 0.048), 0.7, 1, 1, Self.pepper),
            (SIMD3<Float>(0.046, 0.070, 0.028), 1.1, 1, 1, Self.salt),
            (SIMD3<Float>(0.018, 0.094, 0.040), 0.35, 2, 1, Self.brown),
            (SIMD3<Float>(-0.012, 0.108, 0.030), -0.2, 3, -1, Self.salt),
            (SIMD3<Float>(0.012, 0.108, 0.030), 0.2, 3, 1, Self.pepper),
            (SIMD3<Float>(0.000, 0.122, 0.012), 0.05, 4, 0, Self.brown),
            (SIMD3<Float>(-0.034, 0.112, 0.008), -0.8, 4, -1, Self.salt),
            (SIMD3<Float>(0.034, 0.112, 0.008), 0.8, 5, 1, Self.pepper),
            (SIMD3<Float>(0.000, 0.128, -0.004), 0.15, 5, 0, Self.brown),
            (SIMD3<Float>(-0.020, 0.100, 0.020), -0.45, 6, -1, Self.pepper),
            (SIMD3<Float>(0.020, 0.100, 0.020), 0.45, 6, 1, Self.salt)
        ]
        for (index, spec) in specs.enumerated() {
            let strand = ModelEntity(
                mesh: Self.strandMesh(curve: spec.1),
                materials: [MaterialFactory.unlit(spec.4)]
            )
            strand.name = "messyHair\(index)"
            strand.position = spec.0
            strand.scale = .zero
            strand.isEnabled = false
            root.addChild(strand)
            tufts.append(
                Tuft(
                    entity: strand,
                    rest: simd_quatf(angle: spec.1 * 0.15, axis: SIMD3<Float>(0, 0, 1)),
                    appearAt: spec.2,
                    side: spec.3
                )
            )
        }
    }

    var visibleTuftCount: Int {
        tufts.filter { $0.entity.isEnabled && $0.entity.scale.x > 0.01 }.count
    }

    func apply(totalSlaps: Int, whippedSide: Float, headYawVelocity: Float, dt: Float) {
        for index in tufts.indices {
            let visible = totalSlaps >= tufts[index].appearAt
                && (tufts[index].side == 0 || whippedSide == 0 || tufts[index].side == whippedSide || totalSlaps >= 3)
            if !visible {
                tufts[index].entity.isEnabled = false
                tufts[index].entity.scale = .zero
                tufts[index].angle = 0
                tufts[index].velocity = 0
                continue
            }
            let looseness = min(1, Float(totalSlaps - tufts[index].appearAt + 1) / 3)
            tufts[index].entity.isEnabled = true
            tufts[index].entity.scale = SIMD3<Float>(repeating: 0.55 + looseness * 0.7)
            tufts[index].velocity += headYawVelocity * 0.55
            tufts[index].velocity += (-28 * tufts[index].angle - 6.5 * tufts[index].velocity) * dt
            tufts[index].angle += tufts[index].velocity * dt
            tufts[index].angle = min(max(tufts[index].angle, -0.55), 0.55)
            let wobble = simd_quatf(angle: tufts[index].angle, axis: SIMD3<Float>(0.2, 0, 1))
            tufts[index].entity.orientation = tufts[index].rest * wobble
        }
    }

    func reset() {
        for index in tufts.indices {
            tufts[index].entity.isEnabled = false
            tufts[index].entity.scale = .zero
            tufts[index].angle = 0
            tufts[index].velocity = 0
            tufts[index].entity.orientation = tufts[index].rest
        }
    }

    private static let salt = UIColor(red: 0.74, green: 0.72, blue: 0.68, alpha: 1)
    private static let pepper = UIColor(red: 0.46, green: 0.40, blue: 0.36, alpha: 1)
    private static let brown = UIColor(red: 0.38, green: 0.30, blue: 0.26, alpha: 1)

    private static func strandMesh(curve: Float) -> MeshResource {
        let key = String(format: "messy-strand-%.2f", curve)
        return BattleAssetCache.mesh(key) {
            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var indices: [UInt32] = []
            let segments = 6
            for i in 0...segments {
                let t = Float(i) / Float(segments)
                let width = 0.0034 * (1 - t) + 0.0005
                let y = t * 0.028
                let x = sin(t * 1.4) * curve * 0.012
                let z = t * 0.006
                positions.append(SIMD3<Float>(x - width, y, z))
                positions.append(SIMD3<Float>(x + width, y, z))
                normals.append(SIMD3<Float>(0, 0, 1))
                normals.append(SIMD3<Float>(0, 0, 1))
            }
            for i in 0..<segments {
                let base = UInt32(i * 2)
                indices.append(contentsOf: [base, base + 1, base + 2, base + 1, base + 3, base + 2])
            }
            var descriptor = MeshDescriptor(name: key)
            descriptor.positions = MeshBuffers.Positions(positions)
            descriptor.normals = MeshBuffers.Normals(normals)
            descriptor.primitives = .triangles(indices)
            return (try? MeshResource.generate(from: [descriptor])) ?? MeshResource.generatePlane(width: 0.004, depth: 0.02)
        }
    }
}
