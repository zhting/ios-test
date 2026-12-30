import CoreGraphics
import CoreVideo
import Foundation
import simd

struct LumaFrameSample {
    var width: Int
    var height: Int
    var luma: [UInt8]
}

/// Camera-stable rescue for motion-blurred fast swipes that Vision drops.
struct FastSwipeRescueDetector {
    var cooldown: Float = 0.28
    var motionThreshold: Float = 18
    var handoffMotionThreshold: Float = 12
    var minArea: Int = 14
    var maxArea: Int = 520
    var maxAngularSpeed: Float = 0.90
    var maxLinearSpeed: Float = 0.35

    private var lastCX: Float?
    private var lastTime: TimeInterval?
    private var lastEnergy: Float = 0
    private var lastDirection: Float = 0
    private var cooldownLeft: Float = 0
    private var armed = true
    private var previousLuma: LumaFrameSample?

    mutating func reset() {
        lastCX = nil
        lastTime = nil
        lastEnergy = 0
        lastDirection = 0
        cooldownLeft = 0
        armed = true
        previousLuma = nil
    }

    mutating func tickCooldown(dt: Float) {
        cooldownLeft = max(0, cooldownLeft - dt)
    }

    var isCoolingDown: Bool { cooldownLeft > 0 }

    mutating func beginCooldown(_ duration: Float? = nil) {
        cooldownLeft = duration ?? cooldown
        armed = false
    }

    mutating func update(
        luma: LumaFrameSample,
        depth: DepthFrameSample?,
        roi: CGRect,
        bustDistance: Float,
        cameraAngularSpeed: Float,
        cameraLinearSpeed: Float,
        time: TimeInterval,
        visionHandoff: Bool,
        lastVisionVX: Float?,
        displayTransform: CGAffineTransform = .identity
    ) -> SlapEvent? {
        defer { previousLuma = luma }

        if cameraAngularSpeed > maxAngularSpeed || cameraLinearSpeed > maxLinearSpeed {
            lastCX = nil
            lastTime = nil
            lastEnergy = 0
            armed = true
            return nil
        }

        guard let previous = previousLuma,
              previous.width == luma.width,
              previous.height == luma.height,
              let motion = Self.motionCluster(
                current: luma,
                previous: previous,
                depth: depth,
                roi: roi,
                bustDistance: bustDistance,
                threshold: visionHandoff ? handoffMotionThreshold : motionThreshold,
                minArea: minArea,
                maxArea: maxArea
              ) else {
            if lastEnergy < 6 {
                armed = true
            }
            lastCX = nil
            lastTime = nil
            lastEnergy = 0
            return nil
        }

        let screen = CGPoint(x: CGFloat(motion.cx), y: CGFloat(motion.cy)).applying(displayTransform)
        let screenCX = Float(screen.x)
        defer {
            lastCX = screenCX
            lastTime = time
            lastEnergy = motion.energy
        }

        if motion.energy < lastEnergy * 0.45 || motion.energy < 7 {
            armed = true
        }
        guard cooldownLeft <= 0, armed else { return nil }
        guard let lastCX, let lastTime else { return nil }
        let dt = Float(max(time - lastTime, 0.001))
        var vx = (screenCX - lastCX) / dt
        if abs(vx) < 0.55, visionHandoff, let lastVisionVX, abs(lastVisionVX) >= 0.35 {
            vx = lastVisionVX
        }
        if lastDirection != 0, vx * lastDirection < 0, abs(vx) >= 0.45 {
            armed = true
        }
        lastDirection = vx
        guard abs(vx) >= (visionHandoff ? 0.70 : 0.95) else { return nil }

        let force: SlapForceTier = abs(vx) >= 2.2 || motion.area > 90 ? .heavy : .medium
        cooldownLeft = cooldown
        armed = false
        let factor = max(SlapSwipeDetector.speedFactor(for: vx), force == .heavy ? 0.86 : 0.62)
        if vx > 0 {
            return SlapEvent(direction: .leftToRight, force: force, cheek: .viewerLeft, speed: vx, speedFactor: factor)
        }
        return SlapEvent(direction: .rightToLeft, force: force, cheek: .viewerRight, speed: vx, speedFactor: factor)
    }

    static func motionCluster(
        current: LumaFrameSample,
        previous: LumaFrameSample,
        depth: DepthFrameSample?,
        roi: CGRect,
        bustDistance: Float,
        threshold: Float,
        minArea: Int,
        maxArea: Int
    ) -> (cx: Float, cy: Float, area: Int, energy: Float)? {
        let x0 = max(Int((roi.minX * CGFloat(current.width)).rounded(.down)), 0)
        let y0 = max(Int((roi.minY * CGFloat(current.height)).rounded(.down)), 0)
        let x1 = min(Int((roi.maxX * CGFloat(current.width)).rounded(.up)), current.width)
        let y1 = min(Int((roi.maxY * CGFloat(current.height)).rounded(.up)), current.height)
        guard x1 > x0, y1 > y0 else { return nil }

        var area = 0
        var sumX: Float = 0
        var sumY: Float = 0
        var energy: Float = 0
        let depthLimit = bustDistance - 0.10
        for y in y0..<y1 {
            for x in x0..<x1 {
                let index = y * current.width + x
                let delta = abs(Int(current.luma[index]) - Int(previous.luma[index]))
                guard Float(delta) >= threshold else { continue }
                if let depth, depth.depths.count >= depth.width * depth.height {
                    let dx = min(depth.width - 1, x * depth.width / max(current.width, 1))
                    let dy = min(depth.height - 1, y * depth.height / max(current.height, 1))
                    let value = depth.depths[dy * depth.width + dx]
                    guard value.isFinite, value > 0.12, value < depthLimit else { continue }
                }
                area += 1
                sumX += Float(x) + 0.5
                sumY += Float(y) + 0.5
                energy += Float(delta)
            }
        }
        guard area >= minArea, area <= maxArea else { return nil }
        return (
            (sumX / Float(area)) / Float(current.width),
            (sumY / Float(area)) / Float(current.height),
            area,
            energy / Float(max(area, 1))
        )
    }

    static func downsampleLuma(
        pixelBuffer: CVPixelBuffer,
        width: Int = 64,
        height: Int = 48
    ) -> LumaFrameSample? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let plane = CVPixelBufferGetPlaneCount(pixelBuffer) > 0
        let srcW = plane ? CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) : CVPixelBufferGetWidth(pixelBuffer)
        let srcH = plane ? CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) : CVPixelBufferGetHeight(pixelBuffer)
        guard srcW > 0, srcH > 0 else { return nil }
        let base: UnsafeMutableRawPointer?
        let bytesPerRow: Int
        if plane {
            base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)
            bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        } else {
            base = CVPixelBufferGetBaseAddress(pixelBuffer)
            bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        }
        guard let base else { return nil }
        var luma = [UInt8](repeating: 0, count: width * height)
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        for y in 0..<height {
            let srcY = min(srcH - 1, Int((Float(y) + 0.5) / Float(height) * Float(srcH)))
            let row = base.advanced(by: srcY * bytesPerRow)
            for x in 0..<width {
                let srcX = min(srcW - 1, Int((Float(x) + 0.5) / Float(width) * Float(srcW)))
                if format == kCVPixelFormatType_32BGRA {
                    luma[y * width + x] = row.assumingMemoryBound(to: UInt8.self)[srcX * 4 + 1]
                } else {
                    luma[y * width + x] = row.assumingMemoryBound(to: UInt8.self)[srcX]
                }
            }
        }
        return LumaFrameSample(width: width, height: height, luma: luma)
    }
}

enum FastSwipeRescueSelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true
        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        let roi = CGRect(x: 0.20, y: 0.18, width: 0.60, height: 0.58)
        var detector = FastSwipeRescueDetector()
        let stillA = frame(cx: 22, value: 40)
        let stillB = frame(cx: 22, value: 40)
        _ = detector.update(
            luma: stillA, depth: depthBlob(cx: 22), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.1, cameraLinearSpeed: 0.05, time: 1.00,
            visionHandoff: false, lastVisionVX: nil
        )
        let stationary = detector.update(
            luma: stillB, depth: depthBlob(cx: 22), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.1, cameraLinearSpeed: 0.05, time: 1.04,
            visionHandoff: false, lastVisionVX: nil
        )
        check("stationary frames never rescue-slap", stationary == nil)

        detector.reset()
        let left = frame(cx: 20, value: 210)
        let right = frame(cx: 42, value: 210)
        _ = detector.update(
            luma: stillA, depth: depthBlob(cx: 20), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.08, cameraLinearSpeed: 0.04, time: 2.00,
            visionHandoff: true, lastVisionVX: 1.4
        )
        _ = detector.update(
            luma: left, depth: depthBlob(cx: 20), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.08, cameraLinearSpeed: 0.04, time: 2.03,
            visionHandoff: true, lastVisionVX: 1.4
        )
        let fast = detector.update(
            luma: right, depth: depthBlob(cx: 42), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.08, cameraLinearSpeed: 0.04, time: 2.06,
            visionHandoff: true, lastVisionVX: 1.6
        )
        check("fast swipe rescue fires L->R", fast?.direction == .leftToRight)
        check("fast swipe rescue is heavy", fast?.force == .heavy)

        detector.reset()
        _ = detector.update(
            luma: stillA, depth: depthBlob(cx: 20), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 1.4, cameraLinearSpeed: 0.05, time: 3.00,
            visionHandoff: true, lastVisionVX: 1.8
        )
        _ = detector.update(
            luma: left, depth: depthBlob(cx: 20), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 1.4, cameraLinearSpeed: 0.05, time: 3.03,
            visionHandoff: true, lastVisionVX: 1.8
        )
        let shaking = detector.update(
            luma: right, depth: depthBlob(cx: 42), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 1.4, cameraLinearSpeed: 0.05, time: 3.06,
            visionHandoff: true, lastVisionVX: 1.8
        )
        check("camera rotation never phantom-slaps", shaking == nil)

        detector.reset()
        _ = detector.update(
            luma: stillA, depth: farDepth(), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.05, cameraLinearSpeed: 0.02, time: 4.00,
            visionHandoff: false, lastVisionVX: nil
        )
        _ = detector.update(
            luma: left, depth: farDepth(), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.05, cameraLinearSpeed: 0.02, time: 4.03,
            visionHandoff: false, lastVisionVX: nil
        )
        let background = detector.update(
            luma: right, depth: farDepth(), roi: roi, bustDistance: 0.45,
            cameraAngularSpeed: 0.05, cameraLinearSpeed: 0.02, time: 4.06,
            visionHandoff: false, lastVisionVX: nil
        )
        check("background depth never rescue-slaps", background == nil)

        return (passed, details)
    }

    private static func frame(cx: Int, value: UInt8) -> LumaFrameSample {
        let width = 64
        let height = 48
        var luma = [UInt8](repeating: 36, count: width * height)
        for y in 16..<34 {
            for x in max(cx - 5, 0)..<min(cx + 5, width) {
                luma[y * width + x] = value
            }
        }
        return LumaFrameSample(width: width, height: height, luma: luma)
    }

    private static func depthBlob(cx: Int) -> DepthFrameSample {
        let width = 64
        let height = 48
        var depths = [Float](repeating: 1.3, count: width * height)
        for y in 16..<34 {
            for x in max(cx - 5, 0)..<min(cx + 5, width) {
                depths[y * width + x] = 0.28
            }
        }
        return DepthFrameSample(width: width, height: height, depths: depths)
    }

    private static func farDepth() -> DepthFrameSample {
        DepthFrameSample(width: 64, height: 48, depths: [Float](repeating: 1.3, count: 64 * 48))
    }
}
