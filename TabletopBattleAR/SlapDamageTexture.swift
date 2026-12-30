import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import simd

struct SlapDamageState: Equatable {
    var viewerLeftHits = 0
    var viewerRightHits = 0
    var viewerLeftFlush: Float = 0
    var viewerRightFlush: Float = 0
    var viewerLeftBlood: Float = 0
    var viewerRightBlood: Float = 0
    var totalSlaps = 0
    var injuryLevel: Float = 0
    var weltCount = 0
    var scratchCount = 0
    var bruise: Float = 0
    var blackEye: Float = 0
    var noseBlood: Float = 0
    var bandaid = false

    var isClean: Bool {
        totalSlaps == 0
            && viewerLeftFlush == 0
            && viewerRightFlush == 0
            && viewerLeftBlood == 0
            && viewerRightBlood == 0
            && injuryLevel == 0
            && weltCount == 0
            && scratchCount == 0
            && bruise == 0
            && blackEye == 0
            && noseBlood == 0
            && !bandaid
    }

    mutating func register(cheek: SlapCheek, force: SlapForceTier) {
        totalSlaps += 1
        let gain: Float
        switch force {
        case .light: gain = 0.34
        case .medium: gain = 0.48
        case .heavy: gain = 0.72
        }
        if cheek == .viewerLeft {
            viewerLeftHits += 1
            viewerLeftFlush = min(1, viewerLeftFlush + gain)
        } else {
            viewerRightHits += 1
            viewerRightFlush = min(1, viewerRightFlush + gain)
        }
        let struckHits = cheek == .viewerLeft ? viewerLeftHits : viewerRightHits
        if force == .heavy || struckHits >= 2 || totalSlaps >= 3 {
            let bloodGain: Float = force == .heavy ? 0.42 : 0.22
            if cheek == .viewerLeft {
                viewerLeftBlood = min(1, max(viewerLeftBlood, 0.28) + bloodGain)
            } else {
                viewerRightBlood = min(1, max(viewerRightBlood, 0.28) + bloodGain)
            }
        }
        if viewerLeftBlood > 0 {
            viewerLeftBlood = min(1, viewerLeftBlood + 0.08)
        }
        if viewerRightBlood > 0 {
            viewerRightBlood = min(1, viewerRightBlood + 0.08)
        }

        injuryLevel += force == .heavy ? 1.35 : (force == .medium ? 1.10 : 1.0)
        weltCount += 1
        scratchCount += force == .light ? 1 : 2
        bruise = min(1, bruise + (force == .heavy ? 0.16 : 0.09))
        if totalSlaps >= 4 {
            blackEye = min(1, blackEye + 0.12)
        }
        if totalSlaps >= 6 {
            noseBlood = min(1, noseBlood + 0.14)
        }
        if totalSlaps >= 10 {
            bandaid = true
            bruise = min(1, bruise + 0.06)
        }
        if totalSlaps >= 15 {
            blackEye = min(1, blackEye + 0.10)
            scratchCount += 1
        }
        if totalSlaps >= 20 {
            weltCount += 1
            noseBlood = min(1, noseBlood + 0.08)
        }
    }
}

/// UV landmarks measured from slap_bust.usdz skin vertices.
/// USD v runs upward from the bottom of m004_head_color.jpg.
enum SlapHeadUV {
    /// Viewer-left cheek is the character's right cheek, 3D ~(-0.0228, 0.178, 0.0555).
    static let viewerLeftCheek = SIMD2<Float>(0.4160, 0.6583)
    /// Viewer-right cheek is the character's left cheek, 3D ~(0.0228, 0.178, 0.0555).
    static let viewerRightCheek = SIMD2<Float>(0.5846, 0.6583)
    static let viewerLeftMouth = SIMD2<Float>(0.4355, 0.5903)
    static let viewerRightMouth = SIMD2<Float>(0.5609, 0.5968)
    static let chin = SIMD2<Float>(0.5003, 0.4747)
    static let nose = SIMD2<Float>(0.5010, 0.6120)
    static let viewerLeftEye = SIMD2<Float>(0.4380, 0.7050)
    static let viewerRightEye = SIMD2<Float>(0.5620, 0.7050)
    static let brow = SIMD2<Float>(0.5000, 0.7480)
}

enum SlapDamageTexture {
    static let resourceName = "m004_head_color"

    static func bundledURL() -> URL? {
        Bundle.main.url(forResource: resourceName, withExtension: "jpg")
    }

    static func loadOriginalImage() -> CGImage? {
        guard let url = bundledURL(),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Composites blush and blood onto a copy of the original head texture.
    /// Safe to call off the main thread.
    static func composite(state: SlapDamageState, original: CGImage) -> CGImage? {
        let width = original.width
        let height = original.height
        guard width > 8, height > 8 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(original, in: CGRect(x: 0, y: 0, width: width, height: height))
        if state.isClean {
            return context.makeImage()
        }

        paintCheek(
            context: context,
            uv: SlapHeadUV.viewerLeftCheek,
            flush: state.viewerLeftFlush,
            hits: state.viewerLeftHits,
            width: width,
            height: height,
            mirrored: false
        )
        paintCheek(
            context: context,
            uv: SlapHeadUV.viewerRightCheek,
            flush: state.viewerRightFlush,
            hits: state.viewerRightHits,
            width: width,
            height: height,
            mirrored: true
        )
        paintBlood(
            context: context,
            mouth: SlapHeadUV.viewerLeftMouth,
            amount: state.viewerLeftBlood,
            width: width,
            height: height,
            towardCenter: 1
        )
        paintBlood(
            context: context,
            mouth: SlapHeadUV.viewerRightMouth,
            amount: state.viewerRightBlood,
            width: width,
            height: height,
            towardCenter: -1
        )
        if !state.isClean {
            paintProgressiveInjuries(context: context, state: state, width: width, height: height)
        }
        return context.makeImage()
    }

    static func injurySignature(state: SlapDamageState, original: CGImage) -> Float {
        guard let image = composite(state: state, original: original) else { return 0 }
        let samples = [
            SlapHeadUV.viewerLeftCheek,
            SlapHeadUV.viewerRightCheek,
            SlapHeadUV.viewerLeftMouth,
            SlapHeadUV.nose,
            SlapHeadUV.viewerLeftEye
        ]
        var score: Float = 0
        for uv in samples {
            if let pixel = pixel(in: image, uv: uv) {
                score += Float(Int(pixel.r) - Int(pixel.g)) + Float(pixel.r) * 0.15
            }
        }
        return score + state.injuryLevel * 8
    }

    static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func pixel(in image: CGImage, uv: SIMD2<Float>) -> (r: UInt8, g: UInt8, b: UInt8)? {
        let width = image.width
        let height = image.height
        let x = min(max(Int((uv.x * Float(width)).rounded()), 0), width - 1)
        // CGImage rows start at the top; USD v starts at the bottom.
        let y = min(max(Int(((1 - uv.y) * Float(height)).rounded()), 0), height - 1)
        guard let data = image.dataProvider?.data else { return nil }
        let ptr = CFDataGetBytePtr(data)
        let bytesPerRow = image.bytesPerRow
        let bpp = max(image.bitsPerPixel / 8, 1)
        guard let ptr, bpp >= 3 else { return nil }
        let offset = y * bytesPerRow + x * bpp
        return (ptr[offset], ptr[offset + 1], ptr[offset + 2])
    }

    private static func paintCheek(
        context: CGContext,
        uv: SIMD2<Float>,
        flush: Float,
        hits: Int,
        width: Int,
        height: Int,
        mirrored: Bool
    ) {
        guard flush > 0.01 else { return }
        let center = point(uv, width: width, height: height)
        let radius = CGFloat(width) * (0.034 + CGFloat(flush) * 0.012)
        let heavy = hits >= 3 || flush > 0.7
        context.saveGState()
        context.setBlendMode(heavy ? .multiply : .softLight)
        let colors: [CGColor]
        if heavy {
            colors = [
                CGColor(red: 0.72, green: 0.16, blue: 0.18, alpha: CGFloat(0.55 + flush * 0.25)),
                CGColor(red: 0.62, green: 0.22, blue: 0.28, alpha: CGFloat(0.28 + flush * 0.15)),
                CGColor(red: 0.55, green: 0.28, blue: 0.32, alpha: 0)
            ]
        } else {
            colors = [
                CGColor(red: 0.86, green: 0.38, blue: 0.36, alpha: CGFloat(0.42 + flush * 0.28)),
                CGColor(red: 0.90, green: 0.48, blue: 0.42, alpha: CGFloat(0.18 + flush * 0.12)),
                CGColor(red: 0.92, green: 0.55, blue: 0.48, alpha: 0)
            ]
        }
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.55, 1]) {
            context.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: radius,
                options: [.drawsAfterEndLocation]
            )
        }
        if heavy {
            context.setBlendMode(.multiply)
            context.setStrokeColor(CGColor(red: 0.55, green: 0.12, blue: 0.16, alpha: 0.28))
            context.setLineWidth(CGFloat(width) * 0.0045)
            context.setLineCap(.round)
            let sign: CGFloat = mirrored ? -1 : 1
            for finger in 0..<3 {
                let path = CGMutablePath()
                let y0 = center.y + CGFloat(finger - 1) * radius * 0.28
                path.move(to: CGPoint(x: center.x - sign * radius * 0.55, y: y0 + radius * 0.08))
                path.addQuadCurve(
                    to: CGPoint(x: center.x + sign * radius * 0.42, y: y0 - radius * 0.05),
                    control: CGPoint(x: center.x, y: y0 + radius * 0.16)
                )
                context.addPath(path)
                context.strokePath()
            }
            // Faint bruise undertone, still feathered into the skin.
            context.setBlendMode(.softLight)
            context.setFillColor(CGColor(red: 0.42, green: 0.22, blue: 0.38, alpha: 0.16))
            context.fillEllipse(in: CGRect(x: center.x - radius * 0.35, y: center.y - radius * 0.28, width: radius * 0.7, height: radius * 0.5))
        }
        context.restoreGState()
    }

    private static func paintBlood(
        context: CGContext,
        mouth: SIMD2<Float>,
        amount: Float,
        width: Int,
        height: Int,
        towardCenter: CGFloat
    ) {
        guard amount > 0.02 else { return }
        let start = point(mouth, width: width, height: height)
        let drop = CGFloat(height) * (0.018 + CGFloat(amount) * 0.055)
        let end = CGPoint(
            x: start.x + towardCenter * CGFloat(width) * 0.012,
            y: start.y - drop
        )
        let control = CGPoint(
            x: start.x + towardCenter * CGFloat(width) * 0.006,
            y: start.y - drop * 0.45
        )
        context.saveGState()
        context.setBlendMode(.multiply)
        context.setLineCap(.round)
        context.setStrokeColor(CGColor(red: 0.45, green: 0.05, blue: 0.07, alpha: 0.28))
        context.setLineWidth(CGFloat(width) * (0.006 + CGFloat(amount) * 0.003))
        let outer = CGMutablePath()
        outer.move(to: start)
        outer.addQuadCurve(to: end, control: control)
        context.addPath(outer)
        context.strokePath()

        context.setStrokeColor(CGColor(red: 0.38, green: 0.02, blue: 0.04, alpha: 0.82))
        context.setLineWidth(CGFloat(width) * (0.0024 + CGFloat(amount) * 0.0016))
        let core = CGMutablePath()
        core.move(to: start)
        core.addQuadCurve(to: end, control: control)
        context.addPath(core)
        context.strokePath()
        context.restoreGState()
    }

    private static func paintProgressiveInjuries(
        context: CGContext,
        state: SlapDamageState,
        width: Int,
        height: Int
    ) {
        context.saveGState()
        let left = point(SlapHeadUV.viewerLeftCheek, width: width, height: height)
        let right = point(SlapHeadUV.viewerRightCheek, width: width, height: height)
        context.setBlendMode(.multiply)
        context.setStrokeColor(CGColor(red: 0.62, green: 0.10, blue: 0.12, alpha: 0.55))
        context.setLineWidth(CGFloat(width) * 0.0038)
        context.setLineCap(.round)
        for index in 0..<min(state.weltCount, 12) {
            let cheek = index % 2 == 0 ? left : right
            let sign: CGFloat = index % 2 == 0 ? 1 : -1
            let y = cheek.y + CGFloat((index % 4) - 1) * CGFloat(height) * 0.008
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cheek.x - sign * CGFloat(width) * 0.018, y: y))
            path.addLine(to: CGPoint(x: cheek.x + sign * CGFloat(width) * 0.016, y: y + CGFloat(height) * 0.004))
            context.addPath(path)
            context.strokePath()
        }

        context.setStrokeColor(CGColor(red: 0.48, green: 0.08, blue: 0.10, alpha: 0.70))
        context.setLineWidth(CGFloat(width) * 0.0022)
        for index in 0..<min(state.scratchCount, 16) {
            let origin = index % 2 == 0 ? left : right
            let path = CGMutablePath()
            let ox = origin.x + CGFloat((index % 5) - 2) * CGFloat(width) * 0.006
            let oy = origin.y + CGFloat((index % 3) - 1) * CGFloat(height) * 0.010
            path.move(to: CGPoint(x: ox, y: oy))
            path.addLine(to: CGPoint(x: ox + CGFloat(width) * 0.012, y: oy - CGFloat(height) * 0.016))
            context.addPath(path)
            context.strokePath()
        }

        if state.bruise > 0.02 {
            context.setBlendMode(.softLight)
            context.setFillColor(CGColor(red: 0.38, green: 0.16, blue: 0.42, alpha: CGFloat(0.18 + state.bruise * 0.28)))
            let radius = CGFloat(width) * (0.028 + CGFloat(state.bruise) * 0.012)
            context.fillEllipse(in: CGRect(x: left.x - radius, y: left.y - radius * 0.7, width: radius * 2, height: radius * 1.4))
            context.fillEllipse(in: CGRect(x: right.x - radius, y: right.y - radius * 0.7, width: radius * 2, height: radius * 1.4))
        }

        if state.blackEye > 0.02 {
            context.setBlendMode(.multiply)
            context.setFillColor(CGColor(red: 0.22, green: 0.12, blue: 0.28, alpha: CGFloat(0.22 + state.blackEye * 0.40)))
            let eyeL = point(SlapHeadUV.viewerLeftEye, width: width, height: height)
            let eyeR = point(SlapHeadUV.viewerRightEye, width: width, height: height)
            let ew = CGFloat(width) * 0.028
            let eh = CGFloat(height) * 0.016
            context.fillEllipse(in: CGRect(x: eyeL.x - ew, y: eyeL.y - eh, width: ew * 2, height: eh * 2))
            if state.totalSlaps >= 8 {
                context.fillEllipse(in: CGRect(x: eyeR.x - ew, y: eyeR.y - eh, width: ew * 2, height: eh * 2))
            }
        }

        if state.noseBlood > 0.02 {
            paintBlood(
                context: context,
                mouth: SlapHeadUV.nose,
                amount: state.noseBlood,
                width: width,
                height: height,
                towardCenter: 0.2
            )
        }

        if state.bandaid {
            let brow = point(SlapHeadUV.brow, width: width, height: height)
            context.setBlendMode(.normal)
            context.setFillColor(CGColor(red: 0.86, green: 0.74, blue: 0.58, alpha: 0.88))
            context.fill(CGRect(x: brow.x - CGFloat(width) * 0.028, y: brow.y - CGFloat(height) * 0.008, width: CGFloat(width) * 0.056, height: CGFloat(height) * 0.016))
        }
        context.restoreGState()
    }

    private static func point(_ uv: SIMD2<Float>, width: Int, height: Int) -> CGPoint {
        CGPoint(x: CGFloat(uv.x) * CGFloat(width), y: CGFloat(uv.y) * CGFloat(height))
    }
}
