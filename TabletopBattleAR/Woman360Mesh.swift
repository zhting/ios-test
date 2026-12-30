import RealityKit
import simd

enum Woman360Mesh {
    static let planeHeight: Float = 0.28
    static let planeWidth: Float = 0.1575

    static func uprightCutout() -> MeshResource {
        // Vertical XY plane. generatePlane(width:height:) is the RealityKit upright overload.
        if #available(iOS 18.0, *) {
            return MeshResource.generatePlane(width: planeWidth, height: planeHeight)
        }
        var descriptor = MeshDescriptor(name: "woman360Cutout")
        let hw = planeWidth * 0.5
        descriptor.positions = MeshBuffers.Positions([
            SIMD3<Float>(-hw, -planeHeight * 0.5, 0),
            SIMD3<Float>(hw, -planeHeight * 0.5, 0),
            SIMD3<Float>(hw, planeHeight * 0.5, 0),
            SIMD3<Float>(-hw, planeHeight * 0.5, 0)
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
        return MeshResource.generatePlane(width: planeWidth, depth: planeHeight)
    }

    static func cutoutMaterial(texture: TextureResource) -> UnlitMaterial {
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        if #available(iOS 18.0, *) {
            material.faceCulling = .none
        }
        return material
    }
}
