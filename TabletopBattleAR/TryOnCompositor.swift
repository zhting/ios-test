import CoreImage
import CoreVideo
import UIKit

final class TryOnCompositor {
    private let context: CIContext
    private(set) var outstandingBuffers = 0
    private(set) var renderedFrames = 0
    private var garmentCache: [TryOnOutfit: (torso: CIImage, left: CIImage?, right: CIImage?)] = [:]

    init() {
        context = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ])
        TryOnOutfitFactory.preloadAll()
    }

    func reset() {
        garmentCache.removeAll()
        outstandingBuffers = 0
        context.clearCaches()
    }

    func composite(
        camera: CIImage,
        mask: CGImage?,
        solution: TryOnPoseSolution?,
        outfit: TryOnOutfit,
        showOriginal: Bool,
        fitScale: CGFloat
    ) -> CGImage? {
        outstandingBuffers += 1
        defer {
            outstandingBuffers = max(0, outstandingBuffers - 1)
            renderedFrames += 1
        }

        let extent = camera.extent.integral
        guard extent.width > 2, extent.height > 2 else { return nil }
        if showOriginal || solution == nil {
            return context.createCGImage(camera, from: extent)
        }
        guard var solution else { return context.createCGImage(camera, from: extent) }
        if abs(fitScale - 1) > 0.001 {
            solution.torso = solution.torso.scaled(by: fitScale)
        }

        let garments = cachedGarments(for: outfit)
        var garmentLayer = CIImage(color: .clear).cropped(to: extent)

        if let left = garments.left, let fit = solution.leftSleeve {
            garmentLayer = warp(left, onto: fit.upper, imageHeight: extent.height).composited(over: garmentLayer)
            if let lower = fit.lower {
                garmentLayer = warp(left, onto: lower, imageHeight: extent.height).composited(over: garmentLayer)
            }
        }
        if let right = garments.right, let fit = solution.rightSleeve {
            garmentLayer = warp(right, onto: fit.upper, imageHeight: extent.height).composited(over: garmentLayer)
            if let lower = fit.lower {
                garmentLayer = warp(right, onto: lower, imageHeight: extent.height).composited(over: garmentLayer)
            }
        }
        garmentLayer = warp(garments.torso, onto: solution.torso, imageHeight: extent.height).composited(over: garmentLayer)

        let lighting = sampleLighting(camera: camera, torso: solution.torso, imageHeight: extent.height)
        garmentLayer = garmentLayer.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: lighting.r, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: lighting.g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: lighting.b, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])

        guard let garmentCG = context.createCGImage(garmentLayer.cropped(to: extent), from: extent),
              let cameraCG = context.createCGImage(camera, from: extent) else {
            return nil
        }
        return blend(camera: cameraCG, garment: garmentCG, mask: mask, solution: solution)
    }

    func compositePixelBuffer(
        _ pixelBuffer: CVPixelBuffer,
        maskBuffer: CVPixelBuffer?,
        solution: TryOnPoseSolution?,
        outfit: TryOnOutfit,
        showOriginal: Bool,
        fitScale: CGFloat
    ) -> CGImage? {
        let camera = CIImage(cvPixelBuffer: pixelBuffer)
        let mask = maskBuffer.flatMap { buffer -> CGImage? in
            let image = CIImage(cvPixelBuffer: buffer)
            return context.createCGImage(image, from: image.extent.integral)
        }
        return composite(
            camera: camera,
            mask: mask,
            solution: solution,
            outfit: outfit,
            showOriginal: showOriginal,
            fitScale: fitScale
        )
    }

    private func cachedGarments(for outfit: TryOnOutfit) -> (torso: CIImage, left: CIImage?, right: CIImage?) {
        if let cached = garmentCache[outfit] { return cached }
        let textures = TryOnOutfitFactory.textures(for: outfit)
        let made = (
            torso: CIImage(cgImage: textures.torso),
            left: textures.leftSleeve.map { CIImage(cgImage: $0) },
            right: textures.rightSleeve.map { CIImage(cgImage: $0) }
        )
        garmentCache[outfit] = made
        return made
    }

    private func warp(_ image: CIImage, onto quad: TryOnQuad, imageHeight: CGFloat) -> CIImage {
        func ci(_ point: CGPoint) -> CIVector {
            CIVector(x: point.x, y: imageHeight - point.y)
        }
        return image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": ci(quad.topLeft),
            "inputTopRight": ci(quad.topRight),
            "inputBottomRight": ci(quad.bottomRight),
            "inputBottomLeft": ci(quad.bottomLeft)
        ])
    }

    private func blend(camera: CGImage, garment: CGImage, mask: CGImage?, solution: TryOnPoseSolution) -> CGImage? {
        let width = camera.width
        let height = camera.height
        let bytesPerRow = width * 4
        var cameraPixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        var garmentPixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        var maskPixels = [UInt8](repeating: 255, count: height * bytesPerRow)
        guard draw(camera, into: &cameraPixels, width: width, height: height),
              draw(garment, into: &garmentPixels, width: width, height: height) else {
            return nil
        }
        if let mask {
            _ = draw(mask, into: &maskPixels, width: width, height: height)
            featherMask(&maskPixels, width: width, height: height)
        }

        var output = cameraPixels
        for y in 0..<height {
            for x in 0..<width {
                if excluded(x: x, y: y, solution: solution) { continue }
                let index = y * bytesPerRow + x * 4
                let maskValue = mask == nil ? 255 : max(Int(maskPixels[index]), Int(maskPixels[index + 1]), Int(maskPixels[index + 2]))
                let garmentAlpha = Int(garmentPixels[index + 3])
                let alpha = garmentAlpha * maskValue / 255
                if alpha < 8 { continue }
                let inverse = 255 - alpha
                output[index] = UInt8((Int(garmentPixels[index]) * alpha + Int(cameraPixels[index]) * inverse) / 255)
                output[index + 1] = UInt8((Int(garmentPixels[index + 1]) * alpha + Int(cameraPixels[index + 1]) * inverse) / 255)
                output[index + 2] = UInt8((Int(garmentPixels[index + 2]) * alpha + Int(cameraPixels[index + 2]) * inverse) / 255)
                output[index + 3] = 255
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(output) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func draw(_ image: CGImage, into pixels: inout [UInt8], width: Int, height: Int) -> Bool {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        return pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
    }

    private func featherMask(_ pixels: inout [UInt8], width: Int, height: Int) {
        guard width > 2, height > 2 else { return }
        var source = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                source[y * width + x] = max(pixels[index], pixels[index + 1], pixels[index + 2])
            }
        }
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                var sum = 0
                for oy in -1...1 {
                    for ox in -1...1 {
                        sum += Int(source[(y + oy) * width + (x + ox)])
                    }
                }
                let value = UInt8(sum / 9)
                let index = (y * width + x) * 4
                pixels[index] = value
                pixels[index + 1] = value
                pixels[index + 2] = value
                pixels[index + 3] = 255
            }
        }
    }

    private func excluded(x: Int, y: Int, solution: TryOnPoseSolution) -> Bool {
        let px = CGFloat(x) + 0.5
        let py = CGFloat(y) + 0.5
        let faceDX = (px - solution.faceCenter.x) / max(solution.faceRadius, 1)
        let faceDY = (py - solution.faceCenter.y) / max(solution.faceRadius * 1.15, 1)
        if faceDX * faceDX + faceDY * faceDY <= 1 { return true }
        let collarY = min(solution.torso.topLeft.y, solution.torso.topRight.y)
        let collarDX = (px - solution.faceCenter.x) / max(solution.faceRadius * 0.55, 1)
        let collarDY = (py - (collarY - solution.faceRadius * 0.15)) / max(solution.faceRadius * 0.42, 1)
        if collarDX * collarDX + collarDY * collarDY <= 1 { return true }
        for wrist in [solution.leftWrist, solution.rightWrist] {
            guard let wrist else { continue }
            let radius = solution.faceRadius * 0.42
            let dx = px - wrist.x
            let dy = py - wrist.y
            if dx * dx + dy * dy <= radius * radius { return true }
        }
        return false
    }

    private func sampleLighting(camera: CIImage, torso: TryOnQuad, imageHeight: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let center = torso.center
        let sampleRect = CGRect(x: center.x - 12, y: imageHeight - center.y - 12, width: 24, height: 24).intersection(camera.extent)
        guard sampleRect.width > 2, sampleRect.height > 2,
              let cgImage = context.createCGImage(camera, from: sampleRect),
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            return (1, 1, 1)
        }
        let bpp = max(cgImage.bitsPerPixel / 8, 1)
        var r = 0, g = 0, b = 0, count = 0
        let pixelCount = cgImage.width * cgImage.height
        for i in 0..<pixelCount {
            let o = i * bpp
            r += Int(bytes[o])
            g += Int(bytes[min(o + 1, CFDataGetLength(data) - 1)])
            b += Int(bytes[min(o + 2, CFDataGetLength(data) - 1)])
            count += 1
        }
        guard count > 0 else { return (1, 1, 1) }
        let mean = (CGFloat(r + g + b) / CGFloat(count * 3)) / 255
        let lift = max(0.72, min(1.18, 0.55 + mean * 0.8))
        let warm = CGFloat(r) / CGFloat(max(r + g + b, 1)) * 3
        return (
            lift * max(0.85, min(1.12, warm)),
            lift,
            lift * max(0.85, min(1.12, 2 - warm))
        )
    }
}
