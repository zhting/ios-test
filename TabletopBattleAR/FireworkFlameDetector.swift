import CoreGraphics
import CoreVideo
import Foundation
import simd

struct FlameSample {
    var width: Int
    var height: Int
    var luma: [UInt8]
    var cb: [UInt8]
    var cr: [UInt8]
}

struct FlameDetection {
    var detected = false
    /// Normalized point in captured image space (0...1, top-left origin)
    var capturedPoint = SIMD2<Float>(0.5, 0.5)
    /// Projected portrait view point
    var screenPoint: CGPoint?
    var confidence: Float = 0
    var clusterPixels = 0
    var flickerEnergy: Float = 0
}

/// Real-time lighter/candle flame detector operating directly on ARKit `420f`
/// Y + CbCr planes using brightness, warm orange-yellow chromaticity, compact
/// cluster size (rejecting ceiling lamps / white walls), and temporal flicker.
struct FireworkFlameDetector {
    static let sampleWidth = 96
    static let sampleHeight = 72

    private var previousLuma: [UInt8]?
    private var smoothPoint: SIMD2<Float>?
    private var flickerEMA: Float = 0
    private var activeStreak = 0

    mutating func reset() {
        previousLuma = nil
        smoothPoint = nil
        flickerEMA = 0
        activeStreak = 0
    }

    mutating func update(
        sample: FlameSample,
        displayTransform: CGAffineTransform,
        viewportSize: CGSize
    ) -> FlameDetection {
        defer { previousLuma = sample.luma }

        let w = sample.width
        let h = sample.height
        guard w > 4, h > 4, sample.luma.count == w * h, sample.cb.count == w * h, sample.cr.count == w * h else {
            return FlameDetection()
        }

        // 1. Identify candidate flame pixels: bright core OR intensely warm glowing halo
        var mask = [UInt8](repeating: 0, count: w * h)
        var candidateCount = 0
        for i in 0..<(w * h) {
            let y = Int(sample.luma[i])
            let cb = Int(sample.cb[i])
            let cr = Int(sample.cr[i])
            // Warm flame core (very bright with warm bias) or orange-gold outer flame
            let warmHalo = y >= 185 && cr >= 146 && cb <= 114 && (cr - cb) >= 36
            let brightCore = y >= 238 && cr >= 130 && cb <= 124
            if warmHalo || brightCore {
                mask[i] = warmHalo ? 2 : 1
                candidateCount += 1
            }
        }

        // Reject blown-out scenes / large bright windows
        let maxTotalCandidates = Int(Float(w * h) * 0.14)
        guard candidateCount >= 4, candidateCount <= maxTotalCandidates else {
            decayState()
            return FlameDetection()
        }

        // 2. Connected-component search for the most flame-like compact cluster
        var visited = [Bool](repeating: false, count: w * h)
        var bestScore: Float = 0
        var bestCX: Float = 0.5
        var bestCY: Float = 0.5
        var bestCount = 0
        var bestFlicker: Float = 0
        var queue = [Int]()
        queue.reserveCapacity(128)

        for start in 0..<(w * h) where mask[start] > 0 && !visited[start] {
            queue.removeAll(keepingCapacity: true)
            queue.append(start)
            visited[start] = true

            var head = 0
            var sumX: Float = 0
            var sumY: Float = 0
            var warmPixels = 0
            var corePixels = 0
            var diffSum: Float = 0
            var minX = w
            var maxX = 0
            var minY = h
            var maxY = 0

            while head < queue.count {
                let idx = queue[head]
                head += 1
                let px = idx % w
                let py = idx / w
                sumX += Float(px)
                sumY += Float(py)
                minX = min(minX, px)
                maxX = max(maxX, px)
                minY = min(minY, py)
                maxY = max(maxY, py)
                if mask[idx] == 2 {
                    warmPixels += 1
                } else {
                    corePixels += 1
                }
                if let prev = previousLuma, prev.count == sample.luma.count {
                    diffSum += abs(Float(sample.luma[idx]) - Float(prev[idx]))
                }

                // 4-neighbor expansion
                if px > 0 {
                    let n = idx - 1
                    if mask[n] > 0 && !visited[n] { visited[n] = true; queue.append(n) }
                }
                if px + 1 < w {
                    let n = idx + 1
                    if mask[n] > 0 && !visited[n] { visited[n] = true; queue.append(n) }
                }
                if py > 0 {
                    let n = idx - w
                    if mask[n] > 0 && !visited[n] { visited[n] = true; queue.append(n) }
                }
                if py + 1 < h {
                    let n = idx + w
                    if mask[n] > 0 && !visited[n] { visited[n] = true; queue.append(n) }
                }
            }

            let count = queue.count
            // Lighter flame at 0.25m..1.2m typically spans 5..360 downsampled pixels
            guard count >= 5, count <= 380 else { continue }
            // Must contain genuinely warm orange/gold rim (prevents neutral white LEDs / bulbs)
            guard warmPixels >= 3 else { continue }

            let bboxW = max(1, maxX - minX + 1)
            let bboxH = max(1, maxY - minY + 1)
            let fillRatio = Float(count) / Float(bboxW * bboxH)
            guard fillRatio >= 0.25 else { continue }

            let avgFlicker = diffSum / Float(count)
            let warmRatio = Float(warmPixels) / Float(count)
            let coreBonus: Float = corePixels > 0 ? 1.35 : 0.85
            let flickerBonus: Float = 1.0 + min(avgFlicker / 18.0, 1.4)
            let score = warmRatio * coreBonus * flickerBonus * min(Float(count) / 14.0, 2.2)

            if score > bestScore {
                bestScore = score
                bestCX = (sumX / Float(count)) / Float(w)
                bestCY = (sumY / Float(count)) / Float(h)
                bestCount = count
                bestFlicker = avgFlicker
            }
        }

        guard bestScore >= 0.52 else {
            decayState()
            return FlameDetection()
        }

        flickerEMA = flickerEMA * 0.65 + bestFlicker * 0.35
        activeStreak = min(activeStreak + 1, 10)
        // Require either a solid warm-core flame or brief temporal persistence (2 frames)
        let confirmed = activeStreak >= 2 || (bestScore >= 1.15 && bestCount >= 9)
        guard confirmed else {
            return FlameDetection()
        }

        let rawPt = SIMD2<Float>(bestCX, bestCY)
        if let prev = smoothPoint, simd_length(rawPt - prev) < 0.28 {
            smoothPoint = prev * 0.45 + rawPt * 0.55
        } else {
            smoothPoint = rawPt
        }
        let finalPt = smoothPoint ?? rawPt

        var result = FlameDetection()
        result.detected = true
        result.capturedPoint = finalPt
        result.confidence = min(1.0, bestScore / 1.8)
        result.clusterPixels = bestCount
        result.flickerEnergy = flickerEMA

        if viewportSize.width > 1, viewportSize.height > 1 {
            let normView = CGPoint(x: CGFloat(finalPt.x), y: CGFloat(finalPt.y)).applying(displayTransform)
            result.screenPoint = CGPoint(x: normView.x * viewportSize.width, y: normView.y * viewportSize.height)
        }
        return result
    }

    private mutating func decayState() {
        activeStreak = max(0, activeStreak - 1)
        flickerEMA *= 0.7
        if activeStreak == 0 {
            smoothPoint = nil
        }
    }

    /// Downsamples an ARKit `420f` bi-planar YCbCr buffer into a compact 96×72 sample.
    static func downsample420f(pixelBuffer: CVPixelBuffer) -> FlameSample? {
        guard CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let yW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let yH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let uvW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        guard yW > 0, yH > 0, uvW > 0, uvH > 0,
              let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else {
            return nil
        }

        let yStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
        let yBytes = yBase.assumingMemoryBound(to: UInt8.self)
        let uvBytes = uvBase.assumingMemoryBound(to: UInt8.self)

        let outW = sampleWidth
        let outH = sampleHeight
        var luma = [UInt8](repeating: 0, count: outW * outH)
        var cb = [UInt8](repeating: 128, count: outW * outH)
        var cr = [UInt8](repeating: 128, count: outW * outH)

        for row in 0..<outH {
            let srcY = min((row * yH) / outH, yH - 1)
            let srcUVY = min((row * uvH) / outH, uvH - 1)
            let yRowPtr = yBytes.advanced(by: srcY * yStride)
            let uvRowPtr = uvBytes.advanced(by: srcUVY * uvStride)
            let dstRowOffset = row * outW

            for col in 0..<outW {
                let srcX = min((col * yW) / outW, yW - 1)
                let srcUVX = min((col * uvW) / outW, uvW - 1)
                luma[dstRowOffset + col] = yRowPtr[srcX]
                // Bi-planar 420f stores interleaved Cb, Cr bytes in plane 1
                let uvIdx = srcUVX * 2
                cb[dstRowOffset + col] = uvRowPtr[uvIdx]
                cr[dstRowOffset + col] = uvRowPtr[uvIdx + 1]
            }
        }
        return FlameSample(width: outW, height: outH, luma: luma, cb: cb, cr: cr)
    }

    /// Synthetic sample generator for unit/smoke verification.
    static func syntheticSample(
        flameCenter: SIMD2<Float>?,
        radius: Int = 5,
        flickerPhase: Int = 0,
        brightWhiteWall: Bool = false
    ) -> FlameSample {
        let w = sampleWidth
        let h = sampleHeight
        let bgY: UInt8 = brightWhiteWall ? 250 : 48
        var luma = [UInt8](repeating: bgY, count: w * h)
        var cb = [UInt8](repeating: 128, count: w * h)
        var cr = [UInt8](repeating: 128, count: w * h)

        if let center = flameCenter {
            let cx = Int(center.x * Float(w))
            let cy = Int(center.y * Float(h))
            for dy in -radius...radius {
                for dx in -radius...radius {
                    let x = cx + dx
                    let y = cy + dy
                    guard x >= 0, y >= 0, x < w, y < h else { continue }
                    let dist = sqrt(Float(dx * dx + dy * dy))
                    guard dist <= Float(radius) else { continue }
                    let idx = y * w + x
                    if dist <= Float(radius) * 0.45 {
                        luma[idx] = UInt8(245 + (flickerPhase % 2) * 8)
                        cb[idx] = 104
                        cr[idx] = 148
                    } else {
                        luma[idx] = UInt8(206 + ((flickerPhase + dx) % 2) * 18)
                        cb[idx] = 86
                        cr[idx] = 176
                    }
                }
            }
        }
        return FlameSample(width: w, height: h, luma: luma, cb: cb, cr: cr)
    }
}
