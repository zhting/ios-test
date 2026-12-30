import RealityKit
import UIKit
import simd

/// Shared mesh / material / texture cache so 8 soldiers and the VFX pool never
/// regenerate identical RealityKit resources.
@MainActor
enum BattleAssetCache {
    private static var meshes: [String: MeshResource] = [:]
    private static var pbrMaterials: [String: PhysicallyBasedMaterial] = [:]
    private static var unlitMaterials: [String: UnlitMaterial] = [:]
    private static var scorchTexture: TextureResource?
    private static var scorchReady = false
    private static var cachedScorchMaterial: UnlitMaterial?
    private static var shadowTexture: TextureResource?
    private static var shadowReady = false
    private static var cachedShadowMaterial: UnlitMaterial?
    private static var fireTexture: TextureResource?
    private static var fireReady = false
    private static var cachedFireMaterial: UnlitMaterial?

    static func mesh(_ key: String, make: () -> MeshResource) -> MeshResource {
        if let cached = meshes[key] { return cached }
        let created = make()
        meshes[key] = created
        return created
    }

    static func pbr(
        key: String,
        color: UIColor,
        roughness: Float = 0.55,
        metallic: Float = 0.05,
        emissive: UIColor? = nil,
        emissiveIntensity: Float = 0,
        opacity: Float = 1
    ) -> PhysicallyBasedMaterial {
        if let cached = pbrMaterials[key] { return cached }
        let created = MaterialFactory.pbr(
            color,
            roughness: roughness,
            metallic: metallic,
            emissive: emissive,
            emissiveIntensity: emissiveIntensity,
            opacity: opacity
        )
        pbrMaterials[key] = created
        return created
    }

    static func unlit(key: String, color: UIColor, opacity: Float = 1) -> UnlitMaterial {
        if let cached = unlitMaterials[key] { return cached }
        let created = opacity < 0.999
            ? MaterialFactory.transparentUnlit(color, opacity: opacity)
            : MaterialFactory.unlit(color)
        unlitMaterials[key] = created
        return created
    }

    static func scorchMaterial() -> UnlitMaterial {
        if let cachedScorchMaterial { return cachedScorchMaterial }
        if !scorchReady {
            scorchTexture = ScorchTextureFactory.makeTexture()
            scorchReady = true
        }
        let created: UnlitMaterial
        if let scorchTexture {
            var material = UnlitMaterial()
            material.color = .init(tint: .white, texture: .init(scorchTexture))
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
            created = material
        } else {
            created = unlit(
                key: "scorch-fallback",
                color: UIColor(red: 0.07, green: 0.05, blue: 0.035, alpha: 1),
                opacity: 0.62
            )
        }
        cachedScorchMaterial = created
        return created
    }

    static func contactShadowMaterial() -> UnlitMaterial {
        if let cachedShadowMaterial { return cachedShadowMaterial }
        if !shadowReady {
            shadowTexture = ContactShadowFactory.makeTexture()
            shadowReady = true
        }
        let created: UnlitMaterial
        if let shadowTexture {
            var material = UnlitMaterial()
            material.color = .init(tint: .white, texture: .init(shadowTexture))
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
            created = material
        } else {
            created = unlit(
                key: "contact-shadow-fallback",
                color: UIColor(white: 0.02, alpha: 1),
                opacity: 0.42
            )
        }
        cachedShadowMaterial = created
        return created
    }

    static func firePuffMaterial() -> UnlitMaterial {
        if let cachedFireMaterial { return cachedFireMaterial }
        if !fireReady {
            fireTexture = FirePuffTextureFactory.makeTexture()
            fireReady = true
        }
        let created: UnlitMaterial
        if let fireTexture {
            var material = UnlitMaterial()
            material.color = .init(tint: .white, texture: .init(fireTexture))
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
            created = material
        } else {
            created = unlit(
                key: "fire-fallback",
                color: UIColor(red: 1.0, green: 0.55, blue: 0.12, alpha: 1),
                opacity: 0.88
            )
        }
        cachedFireMaterial = created
        return created
    }

    static func resetForTests() {
        meshes.removeAll()
        pbrMaterials.removeAll()
        unlitMaterials.removeAll()
        scorchTexture = nil
        scorchReady = false
        cachedScorchMaterial = nil
        shadowTexture = nil
        shadowReady = false
        cachedShadowMaterial = nil
        fireTexture = nil
        fireReady = false
        cachedFireMaterial = nil
    }
}

enum FirePuffTextureFactory {
    static func makeCGImage() -> CGImage? {
        let size = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }
        let center = CGPoint(x: CGFloat(size) * 0.5, y: CGFloat(size) * 0.5)
        let colors = [
            UIColor(red: 1.0, green: 0.96, blue: 0.72, alpha: 0.95).cgColor,
            UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: 0.72).cgColor,
            UIColor(red: 0.45, green: 0.08, blue: 0.04, alpha: 0.0).cgColor
        ] as CFArray
        let locations: [CGFloat] = [0, 0.42, 1]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
            return nil
        }
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: CGFloat(size) * 0.5,
            options: [.drawsAfterEndLocation]
        )
        return context.makeImage()
    }

    @MainActor
    static func makeTexture() -> TextureResource? {
        guard let image = makeCGImage() else { return nil }
        return try? TextureResource.generate(from: image, options: .init(semantic: .color))
    }
}

enum ScorchTextureFactory {
    static func makeCGImage() -> CGImage? {
        let size = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }

        let center = CGPoint(x: CGFloat(size) * 0.5, y: CGFloat(size) * 0.5)
        let colors = [
            UIColor(red: 0.05, green: 0.04, blue: 0.03, alpha: 0.78).cgColor,
            UIColor(red: 0.10, green: 0.07, blue: 0.04, alpha: 0.42).cgColor,
            UIColor(red: 0.12, green: 0.09, blue: 0.06, alpha: 0.0).cgColor
        ] as CFArray
        let locations: [CGFloat] = [0, 0.55, 1]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
            return nil
        }
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: CGFloat(size) * 0.5,
            options: [.drawsAfterEndLocation]
        )
        return context.makeImage()
    }

    @MainActor
    static func makeTexture() -> TextureResource? {
        guard let image = makeCGImage() else { return nil }
        do {
            return try TextureResource.generate(from: image, options: .init(semantic: .color))
        } catch {
            return nil
        }
    }
}

enum ContactShadowFactory {
    static func makeCGImage() -> CGImage? {
        let size = 64
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }

        let center = CGPoint(x: CGFloat(size) * 0.5, y: CGFloat(size) * 0.5)
        let colors = [
            UIColor(white: 0.0, alpha: 0.55).cgColor,
            UIColor(white: 0.0, alpha: 0.22).cgColor,
            UIColor(white: 0.0, alpha: 0.0).cgColor
        ] as CFArray
        let locations: [CGFloat] = [0, 0.48, 1]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
            return nil
        }
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: CGFloat(size) * 0.5,
            options: [.drawsAfterEndLocation]
        )
        return context.makeImage()
    }

    @MainActor
    static func makeTexture() -> TextureResource? {
        guard let image = makeCGImage() else { return nil }
        do {
            return try TextureResource.generate(from: image, options: .init(semantic: .color))
        } catch {
            return nil
        }
    }
}
