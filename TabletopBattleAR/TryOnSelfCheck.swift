import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import UIKit

struct TryOnSelfCheckReport {
    var passed: Bool
    var details: [String]
}

enum TryOnSelfCheck {
    static func run() -> TryOnSelfCheckReport {
        var details: [String] = []
        var failures: [String] = []

        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { failures.append(name) }
        }

        TryOnOutfitFactory.releaseCache()
        TryOnOutfitFactory.preloadAll()
        check("five outfit sets cached", TryOnOutfitFactory.cachedCount() == 5)

        for outfit in TryOnOutfit.allCases {
            let textures = TryOnOutfitFactory.textures(for: outfit)
            let torsoOK = textures.torso.width >= 512 && textures.torso.height >= 512 && hasAlpha(textures.torso) && opaqueCount(textures.torso) > 800
            check("\(outfit.title) torso texture", torsoOK)
            if outfit.hasSleeves {
                let left = textures.leftSleeve
                let right = textures.rightSleeve
                let sleevesOK = left != nil && right != nil
                    && (left?.width ?? 0) > 0 && (right?.height ?? 0) > 0
                    && hasAlpha(left!) && hasAlpha(right!)
                    && opaqueCount(left!) > 200 && opaqueCount(right!) > 200
                check("\(outfit.title) sleeve textures separated", sleevesOK)
            } else {
                check("\(outfit.title) stays sleeveless", textures.leftSleeve == nil && textures.rightSleeve == nil)
            }
        }

        let full = TryOnPoseSolver.solve(TryOnPoseSolver.syntheticFullTorso(), fitScale: 1, sleeved: true)
        check("full-torso quad is finite", full?.torso.isFinite == true)
        check("full-torso sleeves are finite", full?.leftSleeve?.upper.isFinite == true && full?.rightSleeve?.lower?.isFinite == true)
        check("full-torso keeps detected hips", full?.hipsEstimated == false)

        let close = TryOnPoseSolver.solve(TryOnPoseSolver.syntheticCloseUp(), fitScale: 1.1, sleeved: true)
        check("close-up estimates hips from shoulders", close?.hipsEstimated == true)
        check("close-up quad is finite", close?.torso.isFinite == true)
        check("close-up sleeves are finite", close?.leftSleeve?.upper.isFinite == true && close?.rightSleeve?.upper.isFinite == true)
        if let close {
            let shoulderWidth: CGFloat = 220
            let expectedHipY = 340 + shoulderWidth * TryOnPoseSolver.hipDropFactor
            let hipY = (close.torso.bottomLeft.y + close.torso.bottomRight.y) * 0.5
            details.append("close-up hipY \(hipY) expected~\(expectedHipY)")
            check("close-up hip line sits below the neck", hipY > 500 && hipY < 780)
        }

        let compositor = TryOnCompositor()
        let camera = solidImage(width: 240, height: 320, color: UIColor(red: 0.20, green: 0.45, blue: 0.30, alpha: 1))
        let mask = personMask(width: 240, height: 320)
        check("self-check camera and mask stay at 1x pixel size", camera.width == 240 && camera.height == 320 && mask.width == 240 && mask.height == 320)
        var pose = TryOnPoseSolver.syntheticFullTorso(imageSize: CGSize(width: 240, height: 320))
        scalePose(&pose, to: CGSize(width: 240, height: 320), from: CGSize(width: 720, height: 1280))
        let solution = TryOnPoseSolver.solve(pose, fitScale: 1, sleeved: true)
        let output = compositor.composite(
            camera: CIImage(cgImage: camera),
            mask: mask,
            solution: solution,
            outfit: .suit,
            showOriginal: false,
            fitScale: 1
        )
        check("composite produces an image", output != nil)
        if let output {
            let outside = pixel(output, x: 4, y: 4)
            let cameraPixel = pixel(camera, x: 4, y: 4)
            check("pixels outside the person mask stay original", colorClose(outside, cameraPixel, tolerance: 18))
            let face = pixel(output, x: 120, y: 62)
            check("face exclusion keeps the original face pixels", colorClose(face, cameraPixel, tolerance: 28))
            let torso = pixel(output, x: 120, y: 150)
            check("torso receives the warped garment", !colorClose(torso, cameraPixel, tolerance: 12))
        }

        let before = compositor.outstandingBuffers
        for _ in 0..<30 {
            _ = compositor.composite(
                camera: CIImage(cgImage: camera),
                mask: mask,
                solution: solution,
                outfit: .hoodie,
                showOriginal: false,
                fitScale: 1
            )
        }
        check("30-frame compositing releases every buffer", compositor.outstandingBuffers == 0 && before == 0)
        check("outfit cache stays bounded after compositing", TryOnOutfitFactory.cachedCount() == 5)
        compositor.reset()

        return TryOnSelfCheckReport(passed: failures.isEmpty, details: details)
    }

    static func makePreviewImage(outfit: TryOnOutfit, showOriginal: Bool, fitScale: CGFloat) -> CGImage? {
        var pose = TryOnPoseSolver.syntheticFullTorso(imageSize: CGSize(width: 360, height: 640))
        scalePose(&pose, to: CGSize(width: 360, height: 640), from: CGSize(width: 720, height: 1280))
        let camera = previewPerson(pose: pose, width: 360, height: 640)
        let mask = previewMask(pose: pose, width: 360, height: 640)
        let solution = TryOnPoseSolver.solve(pose, fitScale: fitScale, sleeved: outfit.hasSleeves)
        return TryOnCompositor().composite(
            camera: CIImage(cgImage: camera),
            mask: mask,
            solution: solution,
            outfit: outfit,
            showOriginal: showOriginal,
            fitScale: 1
        )
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast:
            return true
        default:
            return false
        }
    }

    private static func opaqueCount(_ image: CGImage) -> Int {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bpp = max(image.bitsPerPixel / 8, 1)
        var count = 0
        let step = max(image.width / 64, 1)
        for y in stride(from: 0, to: image.height, by: step) {
            for x in stride(from: 0, to: image.width, by: step) {
                let offset = (y * image.bytesPerRow) + x * bpp
                let alpha = bpp >= 4 ? bytes[offset + 3] : 255
                if alpha > 24 { count += 1 }
            }
        }
        return count
    }

    private static func previewPerson(pose: TryOnPose, width: Int, height: Int) -> CGImage {
        let renderer = pixelRenderer(width: width, height: height)
        return renderer.image { ctx in
            UIColor(red: 0.18, green: 0.22, blue: 0.24, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            drawPerson(pose: pose, fill: UIColor(red: 0.78, green: 0.62, blue: 0.50, alpha: 1), in: ctx.cgContext)
        }.cgImage!
    }

    private static func previewMask(pose: TryOnPose, width: Int, height: Int) -> CGImage {
        let renderer = pixelRenderer(width: width, height: height)
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            drawPerson(pose: pose, fill: .white, in: ctx.cgContext)
        }.cgImage!
    }

    private static func drawPerson(pose: TryOnPose, fill: UIColor, in cg: CGContext) {
        fill.setFill()
        fill.setStroke()
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        let shoulderWidth = hypot(
            (pose.rightShoulder?.point.x ?? 0) - (pose.leftShoulder?.point.x ?? 0),
            (pose.rightShoulder?.point.y ?? 0) - (pose.leftShoulder?.point.y ?? 0)
        )
        if let nose = pose.nose?.point {
            let radius = max(shoulderWidth * 0.28, 16)
            cg.fillEllipse(in: CGRect(x: nose.x - radius, y: nose.y - radius * 1.15, width: radius * 2, height: radius * 2.3))
        }
        if let neck = pose.neck?.point, let nose = pose.nose?.point {
            cg.setLineWidth(max(shoulderWidth * 0.16, 10))
            cg.move(to: nose)
            cg.addLine(to: neck)
            cg.strokePath()
        }
        if let leftShoulder = pose.leftShoulder?.point,
           let rightShoulder = pose.rightShoulder?.point,
           let leftHip = pose.leftHip?.point,
           let rightHip = pose.rightHip?.point {
            cg.move(to: leftShoulder)
            cg.addLine(to: rightShoulder)
            cg.addLine(to: rightHip)
            cg.addLine(to: leftHip)
            cg.closePath()
            cg.fillPath()
        }
        cg.setLineWidth(max(shoulderWidth * 0.14, 10))
        strokeLimb(cg, pose.leftShoulder?.point, pose.leftElbow?.point, pose.leftWrist?.point)
        strokeLimb(cg, pose.rightShoulder?.point, pose.rightElbow?.point, pose.rightWrist?.point)
    }

    private static func strokeLimb(_ cg: CGContext, _ shoulder: CGPoint?, _ elbow: CGPoint?, _ wrist: CGPoint?) {
        guard let shoulder, let elbow else { return }
        cg.move(to: shoulder)
        cg.addLine(to: elbow)
        if let wrist { cg.addLine(to: wrist) }
        cg.strokePath()
    }

    private static func pixelRenderer(width: Int, height: Int) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
    }

    private static func solidImage(width: Int, height: Int, color: UIColor) -> CGImage {
        let renderer = pixelRenderer(width: width, height: height)
        return renderer.image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }.cgImage!
    }

    private static func personMask(width: Int, height: Int) -> CGImage {
        let renderer = pixelRenderer(width: width, height: height)
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: CGFloat(width) * 0.28, y: CGFloat(height) * 0.12, width: CGFloat(width) * 0.44, height: CGFloat(height) * 0.22))
            ctx.fill(CGRect(x: CGFloat(width) * 0.30, y: CGFloat(height) * 0.28, width: CGFloat(width) * 0.40, height: CGFloat(height) * 0.46))
            ctx.fill(CGRect(x: CGFloat(width) * 0.18, y: CGFloat(height) * 0.32, width: CGFloat(width) * 0.16, height: CGFloat(height) * 0.28))
            ctx.fill(CGRect(x: CGFloat(width) * 0.66, y: CGFloat(height) * 0.32, width: CGFloat(width) * 0.16, height: CGFloat(height) * 0.28))
        }.cgImage!
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drew = pixel.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(
                image,
                in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height)
            )
            return true
        }
        guard drew else { return (0, 0, 0) }
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private static func colorClose(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int), tolerance: Int) -> Bool {
        abs(a.r - b.r) <= tolerance && abs(a.g - b.g) <= tolerance && abs(a.b - b.b) <= tolerance
    }

    private static func scalePose(_ pose: inout TryOnPose, to: CGSize, from: CGSize) {
        let sx = to.width / from.width
        let sy = to.height / from.height
        func scale(_ joint: inout TryOnJoint?) {
            guard var value = joint else { return }
            value.point = CGPoint(x: value.point.x * sx, y: value.point.y * sy)
            joint = value
        }
        scale(&pose.nose)
        scale(&pose.neck)
        scale(&pose.leftShoulder)
        scale(&pose.rightShoulder)
        scale(&pose.leftElbow)
        scale(&pose.rightElbow)
        scale(&pose.leftWrist)
        scale(&pose.rightWrist)
        scale(&pose.root)
        scale(&pose.leftHip)
        scale(&pose.rightHip)
        pose.imageSize = to
    }
}
