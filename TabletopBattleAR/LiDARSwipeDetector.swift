import CoreGraphics
import CoreVideo
import Foundation
import simd

struct DepthFrameSample {
    var width: Int
    var height: Int
    var depths: [Float]
}

/// Foreground depth swipe detector for motion-blurred slaps.
struct LiDARSwipeDetector {
    var cooldown: Float = 0.28
    var lightSpeed: Float = 1.15
    var mediumSpeed: Float = 2.10
    var heavySpeed: Float = 3.40
    var minArea: Int = 10
    var maxArea: Int = 420

    private var lastCX: Float?
    private var lastTime: TimeInterval?
    private var cooldownLeft: Float = 0

    mutating func reset() {
        lastCX = nil
        lastTime = nil
        cooldownLeft = 0
    }

    mutating func tickCooldown(dt: Float) {
        cooldownLeft = max(0, cooldownLeft - dt)
    }

    var isCoolingDown: Bool { cooldownLeft > 0 }

    mutating func beginCooldown(_ duration: Float? = nil) {
        cooldownLeft = duration ?? cooldown
    }

    mutating func update(
        sample: DepthFrameSample,
        roi: CGRect,
        bustDistance: Float,
        time: TimeInterval,
        displayTransform: CGAffineTransform = .identity
    ) -> SlapEvent? {
        guard sample.width > 1, sample.height > 1, sample.depths.count >= sample.width * sample.height else {
            lastCX = nil
            lastTime = nil
            return nil
        }
        guard let cluster = Self.foregroundCluster(
            sample: sample,
            roi: roi,
            bustDistance: bustDistance,
            minArea: minArea,
            maxArea: maxArea
        ) else {
            lastCX = nil
            lastTime = nil
            return nil
        }

        let screen = CGPoint(x: CGFloat(cluster.cx), y: CGFloat(cluster.cy)).applying(displayTransform)
        let screenCX = Float(screen.x)
        defer {
            lastCX = screenCX
            lastTime = time
        }
        guard cooldownLeft <= 0 else { return nil }
        guard let lastCX, let lastTime else { return nil }
        let dt = Float(max(time - lastTime, 0.001))
        let vx = (screenCX - lastCX) / dt
        return classify(vx: vx)
    }

    static func foregroundCluster(
        sample: DepthFrameSample,
        roi: CGRect,
        bustDistance: Float,
        minArea: Int,
        maxArea: Int
    ) -> (cx: Float, cy: Float, area: Int)? {
        let maxDepth = min(bustDistance + 0.12, 0.95)
        let minDepth: Float = 0.15
        let x0 = max(Int((roi.minX * CGFloat(sample.width)).rounded(.down)), 0)
        let y0 = max(Int((roi.minY * CGFloat(sample.height)).rounded(.down)), 0)
        let x1 = min(Int((roi.maxX * CGFloat(sample.width)).rounded(.up)), sample.width)
        let y1 = min(Int((roi.maxY * CGFloat(sample.height)).rounded(.up)), sample.height)
        guard x1 > x0, y1 > y0 else { return nil }

        var area = 0
        var sumX: Float = 0
        var sumY: Float = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let depth = sample.depths[y * sample.width + x]
                guard depth.isFinite, depth >= minDepth, depth <= maxDepth, depth < bustDistance + 0.12 else {
                    continue
                }
                area += 1
                sumX += Float(x) + 0.5
                sumY += Float(y) + 0.5
            }
        }
        guard area >= minArea, area <= maxArea else { return nil }
        let cx = (sumX / Float(area)) / Float(sample.width)
        let cy = (sumY / Float(area)) / Float(sample.height)
        return (cx, cy, area)
    }

    static func downsample(
        depthMap: CVPixelBuffer,
        width: Int = 64,
        height: Int = 48
    ) -> DepthFrameSample? {
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        let srcW = CVPixelBufferGetWidth(depthMap)
        let srcH = CVPixelBufferGetHeight(depthMap)
        guard srcW > 0, srcH > 0, let base = CVPixelBufferGetBaseAddress(depthMap) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(depthMap)
        var depths = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let srcY = min(srcH - 1, Int((Float(y) + 0.5) / Float(height) * Float(srcH)))
            let row = base.advanced(by: srcY * bytesPerRow).assumingMemoryBound(to: Float32.self)
            for x in 0..<width {
                let srcX = min(srcW - 1, Int((Float(x) + 0.5) / Float(width) * Float(srcW)))
                depths[y * width + x] = Float(row[srcX])
            }
        }
        return DepthFrameSample(width: width, height: height, depths: depths)
    }

    private mutating func classify(vx: Float) -> SlapEvent? {
        guard abs(vx) >= lightSpeed else { return nil }
        let force: SlapForceTier
        if abs(vx) >= heavySpeed {
            force = .heavy
        } else if abs(vx) >= mediumSpeed {
            force = .medium
        } else {
            force = .light
        }
        cooldownLeft = cooldown
        let factor = SlapSwipeDetector.speedFactor(for: vx)
        if vx > 0 {
            return SlapEvent(direction: .leftToRight, force: force, cheek: .viewerLeft, speed: vx, speedFactor: factor)
        }
        return SlapEvent(direction: .rightToLeft, force: force, cheek: .viewerRight, speed: vx, speedFactor: factor)
    }
}

enum LiDARSwipeSelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true
        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        let roi = CGRect(x: 0.25, y: 0.20, width: 0.50, height: 0.55)
        var detector = LiDARSwipeDetector()
        let left = blob(cx: 22, cy: 24, radius: 4, depth: 0.32)
        let right = blob(cx: 42, cy: 24, radius: 4, depth: 0.32)
        _ = detector.update(sample: left, roi: roi, bustDistance: 0.42, time: 1.00)
        let leftToRight = detector.update(sample: right, roi: roi, bustDistance: 0.42, time: 1.04)
        check("lidar L->R slap", leftToRight?.direction == .leftToRight && leftToRight?.cheek == .viewerLeft)

        let blocked = detector.update(sample: left, roi: roi, bustDistance: 0.42, time: 1.08)
        check("lidar cooldown blocks double fire", blocked == nil)

        detector.tickCooldown(dt: 0.29)
        _ = detector.update(sample: right, roi: roi, bustDistance: 0.42, time: 2.00)
        let rightToLeft = detector.update(sample: left, roi: roi, bustDistance: 0.42, time: 2.04)
        check("lidar R->L slap", rightToLeft?.direction == .rightToLeft && rightToLeft?.cheek == .viewerRight)

        detector.reset()
        let noiseA = blob(cx: 30, cy: 24, radius: 1, depth: 0.32)
        let noiseB = blob(cx: 34, cy: 24, radius: 1, depth: 0.32)
        _ = detector.update(sample: noiseA, roi: roi, bustDistance: 0.42, time: 3.00)
        let noise = detector.update(sample: noiseB, roi: roi, bustDistance: 0.42, time: 3.03)
        check("lidar rejects tiny noise", noise == nil)

        detector.reset()
        let farA = blob(cx: 22, cy: 24, radius: 4, depth: 0.80)
        let farB = blob(cx: 42, cy: 24, radius: 4, depth: 0.80)
        _ = detector.update(sample: farA, roi: roi, bustDistance: 0.42, time: 4.00)
        let far = detector.update(sample: farB, roi: roi, bustDistance: 0.42, time: 4.04)
        check("lidar rejects background depth", far == nil)

        detector.reset()
        // Portrait AR feed: screen X follows captured-image Y.
        let portrait = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1)
        let top = blob(cx: 32, cy: 16, radius: 4, depth: 0.32)
        let bottom = blob(cx: 32, cy: 34, radius: 4, depth: 0.32)
        _ = detector.update(sample: top, roi: roi, bustDistance: 0.42, time: 5.00, displayTransform: portrait)
        let portraitSwipe = detector.update(sample: bottom, roi: roi, bustDistance: 0.42, time: 5.04, displayTransform: portrait)
        check("lidar portrait screen L->R", portraitSwipe?.direction == .leftToRight)

        return (passed, details)
    }

    private static func blob(cx: Int, cy: Int, radius: Int, depth: Float) -> DepthFrameSample {
        let width = 64
        let height = 48
        var depths = [Float](repeating: 1.4, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let dx = x - cx
                let dy = y - cy
                if dx * dx + dy * dy <= radius * radius {
                    depths[y * width + x] = depth
                }
            }
        }
        return DepthFrameSample(width: width, height: height, depths: depths)
    }
}
