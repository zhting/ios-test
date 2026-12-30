import RealityKit
import UIKit
import simd

@MainActor
enum MeshFactory {
    static func box(size: SIMD3<Float>, cornerRadius: Float = 0) -> MeshResource {
        let safe = SIMD3<Float>(
            max(size.x, 0.0004),
            max(size.y, 0.0004),
            max(size.z, 0.0004)
        )
        let minDim = min(safe.x, min(safe.y, safe.z))
        let radius: Float
        if minDim < 0.0022 {
            radius = 0
        } else {
            radius = min(max(cornerRadius, 0), minDim * 0.42)
        }
        let key = String(format: "box-%.5f-%.5f-%.5f-%.5f", safe.x, safe.y, safe.z, radius)
        return BattleAssetCache.mesh(key) {
            MeshResource.generateBox(size: safe, cornerRadius: radius)
        }
    }

    static func sphere(radius: Float) -> MeshResource {
        let safe = max(radius, 0.0004)
        let key = String(format: "sphere-%.5f", safe)
        return BattleAssetCache.mesh(key) {
            MeshResource.generateSphere(radius: safe)
        }
    }

    static func plane(width: Float, depth: Float, cornerRadius: Float = 0) -> MeshResource {
        let safeW = max(width, 0.0008)
        let safeD = max(depth, 0.0008)
        let minDim = min(safeW, safeD)
        let radius: Float
        if minDim < 0.01 {
            radius = 0
        } else {
            radius = min(max(cornerRadius, 0), minDim * 0.35)
        }
        let key = String(format: "plane-%.5f-%.5f-%.5f", safeW, safeD, radius)
        return BattleAssetCache.mesh(key) {
            MeshResource.generatePlane(width: safeW, depth: safeD, cornerRadius: radius)
        }
    }

    static func cylinder(height: Float, radius: Float, sides: Int = 12) -> MeshResource {
        let safeH = max(height, 0.0004)
        let safeR = max(radius, 0.0003)
        let key = String(format: "cyl-%.5f-%.5f-%d", safeH, safeR, sides)
        return BattleAssetCache.mesh(key) {
            if #available(iOS 18.0, *) {
                return MeshResource.generateCylinder(height: safeH, radius: safeR)
            }
            return makeCylinder(height: safeH, radius: safeR, sides: sides)
        }
    }

    static func cone(height: Float, radius: Float, sides: Int = 12) -> MeshResource {
        let safeH = max(height, 0.0004)
        let safeR = max(radius, 0.0003)
        let key = String(format: "cone-%.5f-%.5f-%d", safeH, safeR, sides)
        return BattleAssetCache.mesh(key) {
            makeCone(height: safeH, radius: safeR, sides: sides)
        }
    }

    static func annulus(innerRadius: Float, outerRadius: Float, segments: Int = 28) -> MeshResource {
        let inner = max(innerRadius, 0.0004)
        let outer = max(outerRadius, inner + 0.0004)
        let key = String(format: "annulus-%.5f-%.5f-%d", inner, outer, segments)
        return BattleAssetCache.mesh(key) {
            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var indices: [UInt32] = []

            for i in 0...segments {
                let t = Float(i) / Float(segments) * (.pi * 2)
                let c = cos(t)
                let s = sin(t)
                positions.append(SIMD3<Float>(c * inner, 0, s * inner))
                positions.append(SIMD3<Float>(c * outer, 0, s * outer))
                normals.append(SIMD3<Float>(0, 1, 0))
                normals.append(SIMD3<Float>(0, 1, 0))
            }

            for i in 0..<segments {
                let i0 = UInt32(i * 2)
                let i1 = i0 + 1
                let i2 = i0 + 2
                let i3 = i0 + 3
                indices.append(contentsOf: [i0, i1, i2, i1, i3, i2])
                indices.append(contentsOf: [i0, i2, i1, i1, i2, i3])
            }

            return mesh(name: "annulus", positions: positions, normals: normals, indices: indices)
                ?? MeshResource.generatePlane(width: outer * 2, depth: outer * 2, cornerRadius: 0)
        }
    }

    private static func makeCylinder(height: Float, radius: Float, sides: Int) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let half = height * 0.5
        let sides = max(sides, 8)

        for i in 0...sides {
            let t = Float(i) / Float(sides) * (.pi * 2)
            let c = cos(t)
            let s = sin(t)
            let n = SIMD3<Float>(c, 0, s)
            positions.append(SIMD3<Float>(c * radius, -half, s * radius))
            positions.append(SIMD3<Float>(c * radius, half, s * radius))
            normals.append(n)
            normals.append(n)
        }
        for i in 0..<sides {
            let i0 = UInt32(i * 2)
            indices.append(contentsOf: [i0, i0 + 2, i0 + 1, i0 + 1, i0 + 2, i0 + 3])
        }

        let topCenter = UInt32(positions.count)
        positions.append(SIMD3<Float>(0, half, 0))
        normals.append(SIMD3<Float>(0, 1, 0))
        let topRing = UInt32(positions.count)
        for i in 0...sides {
            let t = Float(i) / Float(sides) * (.pi * 2)
            positions.append(SIMD3<Float>(cos(t) * radius, half, sin(t) * radius))
            normals.append(SIMD3<Float>(0, 1, 0))
        }
        for i in 0..<sides {
            indices.append(contentsOf: [topCenter, topRing + UInt32(i), topRing + UInt32(i + 1)])
        }

        let botCenter = UInt32(positions.count)
        positions.append(SIMD3<Float>(0, -half, 0))
        normals.append(SIMD3<Float>(0, -1, 0))
        let botRing = UInt32(positions.count)
        for i in 0...sides {
            let t = Float(i) / Float(sides) * (.pi * 2)
            positions.append(SIMD3<Float>(cos(t) * radius, -half, sin(t) * radius))
            normals.append(SIMD3<Float>(0, -1, 0))
        }
        for i in 0..<sides {
            indices.append(contentsOf: [botCenter, botRing + UInt32(i + 1), botRing + UInt32(i)])
        }

        return mesh(name: "cylinder", positions: positions, normals: normals, indices: indices)
            ?? MeshResource.generateBox(size: SIMD3<Float>(radius * 2, height, radius * 2), cornerRadius: 0)
    }

    private static func makeCone(height: Float, radius: Float, sides: Int) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let sides = max(sides, 8)
        let apex = SIMD3<Float>(0, 0, 0)
        let slope = simd_normalize(SIMD3<Float>(height, radius, 0))

        positions.append(apex)
        normals.append(SIMD3<Float>(0, 1, 0))
        let ringStart = UInt32(positions.count)
        for i in 0...sides {
            let t = Float(i) / Float(sides) * (.pi * 2)
            let c = cos(t)
            let s = sin(t)
            positions.append(SIMD3<Float>(c * radius, -height, s * radius))
            normals.append(simd_normalize(SIMD3<Float>(c * slope.x, slope.y, s * slope.x)))
        }
        for i in 0..<sides {
            indices.append(contentsOf: [0, ringStart + UInt32(i), ringStart + UInt32(i + 1)])
        }

        let botCenter = UInt32(positions.count)
        positions.append(SIMD3<Float>(0, -height, 0))
        normals.append(SIMD3<Float>(0, -1, 0))
        let botRing = UInt32(positions.count)
        for i in 0...sides {
            let t = Float(i) / Float(sides) * (.pi * 2)
            positions.append(SIMD3<Float>(cos(t) * radius, -height, sin(t) * radius))
            normals.append(SIMD3<Float>(0, -1, 0))
        }
        for i in 0..<sides {
            indices.append(contentsOf: [botCenter, botRing + UInt32(i + 1), botRing + UInt32(i)])
        }

        return mesh(name: "cone", positions: positions, normals: normals, indices: indices)
            ?? MeshResource.generateBox(size: SIMD3<Float>(radius * 2, height, radius * 2), cornerRadius: 0)
    }

    private static func mesh(
        name: String,
        positions: [SIMD3<Float>],
        normals: [SIMD3<Float>],
        indices: [UInt32]
    ) -> MeshResource? {
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

enum MaterialFactory {
    static func pbr(
        _ color: UIColor,
        roughness: Float = 0.55,
        metallic: Float = 0.05,
        emissive: UIColor? = nil,
        emissiveIntensity: Float = 0,
        opacity: Float = 1
    ) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color)
        material.roughness = .init(floatLiteral: roughness)
        material.metallic = .init(floatLiteral: metallic)
        if let emissive {
            material.emissiveColor = .init(color: emissive)
            material.emissiveIntensity = emissiveIntensity
        }
        if opacity < 0.999 {
            material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        }
        return material
    }

    static func unlit(_ color: UIColor) -> UnlitMaterial {
        UnlitMaterial(color: color)
    }

    static func transparentUnlit(_ color: UIColor, opacity: Float) -> UnlitMaterial {
        var material = UnlitMaterial()
        material.color = .init(tint: color.withAlphaComponent(CGFloat(opacity)))
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }

}
