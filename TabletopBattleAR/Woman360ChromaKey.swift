import CoreGraphics
import Foundation
import simd

/// Green-screen keyer tuned for the studio orbit clip:
/// top ≈ RGB(0,140,64), floor ≈ RGB(0,190,110), plus a darker floor shadow.
enum Woman360ChromaKey {
    static let outputWidth = 480
    static let outputHeight = 854

    static func keyAndDespill(image: CGImage) -> CGImage? {
        let width = outputWidth
        let height = outputHeight
        var src = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &src,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var keyed = [UInt8](repeating: 0, count: width * height * 4)
        var alpha = [Float](repeating: 0, count: width * height)

        for i in 0..<(width * height) {
            let o = i * 4
            let r = src[o]
            let g = src[o + 1]
            let b = src[o + 2]
            let sample = keySample(r: r, g: g, b: b)
            keyed[o] = sample.r
            keyed[o + 1] = sample.g
            keyed[o + 2] = sample.b
            alpha[i] = sample.a
        }

        let feathered = featherAlpha(alpha, width: width, height: height)
        recoverEdgeColors(&keyed, alpha: feathered, width: width, height: height)
        for i in 0..<(width * height) {
            let a = feathered[i]
            let o = i * 4
            if a < 0.012 {
                keyed[o] = 0
                keyed[o + 1] = 0
                keyed[o + 2] = 0
                keyed[o + 3] = 0
                continue
            }
            let r = keyed[o]
            var g = keyed[o + 1]
            let b = keyed[o + 2]
            if a < 0.992 {
                let maxRB = max(r, b)
                if g > maxRB {
                    g = maxRB
                }
            }
            let af = a
            keyed[o] = UInt8(max(0, min(255, Int((Float(r) * af).rounded()))))
            keyed[o + 1] = UInt8(max(0, min(255, Int((Float(g) * af).rounded()))))
            keyed[o + 2] = UInt8(max(0, min(255, Int((Float(b) * af).rounded()))))
            keyed[o + 3] = UInt8(max(0, min(255, Int((af * 255).rounded()))))
        }

        alignFeetToBottom(&keyed, width: width, height: height)
        return makePremultipliedImage(bytes: keyed, width: width, height: height)
    }

    static func azimuthDegrees(forwardXZ: SIMD2<Float>, toCameraXZ: SIMD2<Float>) -> Float {
        let forwardLen = simdLength(forwardXZ)
        let camLen = simdLength(toCameraXZ)
        guard forwardLen > 0.0001, camLen > 0.0001 else { return 0 }
        let fx = forwardXZ.x / forwardLen
        let fz = forwardXZ.y / forwardLen
        let tx = toCameraXZ.x / camLen
        let tz = toCameraXZ.y / camLen
        // Right-hand +90° around +Y sends +Z to -X, which is her right when she faces +Z.
        let herRightX = -fz
        let herRightZ = fx
        let sinTerm = tx * herRightX + tz * herRightZ
        let cosTerm = tx * fx + tz * fz
        var degrees = atan2(sinTerm, cosTerm) * 180 / Float.pi
        if degrees < 0 { degrees += 360 }
        if degrees >= 360 { degrees -= 360 }
        return degrees
    }

    static func wrapDegrees(_ value: Float) -> Float {
        var wrapped = value.truncatingRemainder(dividingBy: 360)
        if wrapped < 0 { wrapped += 360 }
        return wrapped
    }

    static func frameIndex(forDegrees degrees: Float, frameCount: Int) -> Int {
        guard frameCount > 0 else { return 0 }
        let wrapped = wrapDegrees(degrees)
        let raw = Int((wrapped / 360 * Float(frameCount)).rounded())
        return raw % frameCount
    }

    private static func keySample(r: UInt8, g: UInt8, b: UInt8) -> (r: UInt8, g: UInt8, b: UInt8, a: Float) {
        let rf = Float(r) / 255
        let gf = Float(g) / 255
        let bf = Float(b) / 255
        let excess = gf - max(rf, bf)
        let hsv = rgbToHSV(rf, gf, bf)
        let hueDist = min(abs(hsv.h - 120), 360 - abs(hsv.h - 120))
        let greenHue = hueDist < 44 && hsv.s > 0.15 && gf > rf + 0.015 && gf > bf + 0.015

        var score = excess
        if greenHue {
            score = max(score, 0.52 * hsv.s + 0.48 * max(excess, 0) + 0.10 * max(0, 1 - hueDist / 44) * hsv.s)
            if hsv.v < 0.48 {
                score = max(score, hsv.s * max(0, 1 - hueDist / 52) * 0.58)
            }
        }

        let keyed = smoothstep(0.032, 0.138, score)
        var alpha = 1 - keyed

        var outG = g
        if alpha > 0.01, alpha < 0.995 || excess > 0.008 {
            let maxRB = max(r, b)
            if outG > maxRB {
                outG = maxRB
            }
        }
        if alpha < 0.02 {
            alpha = 0
        }
        return (r, outG, b, alpha)
    }

    private static func featherAlpha(_ alpha: [Float], width: Int, height: Int) -> [Float] {
        var out = alpha
        for y in 0..<height {
            for x in 0..<width {
                var sum: Float = 0
                var weight: Float = 0
                for oy in -1...1 {
                    let yy = y + oy
                    if yy < 0 || yy >= height { continue }
                    for ox in -1...1 {
                        let xx = x + ox
                        if xx < 0 || xx >= width { continue }
                        let w: Float = (ox == 0 && oy == 0) ? 2.4 : 1
                        sum += alpha[yy * width + xx] * w
                        weight += w
                    }
                }
                out[y * width + x] = sum / max(weight, 0.0001)
            }
        }
        return out
    }

    private static func recoverEdgeColors(_ bytes: inout [UInt8], alpha: [Float], width: Int, height: Int) {
        let original = bytes
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let a = alpha[i]
                if a < 0.012 || a >= 0.98 { continue }
                var bestA: Float = a
                var best = i
                for oy in -2...2 {
                    let yy = y + oy
                    if yy < 0 || yy >= height { continue }
                    for ox in -2...2 {
                        let xx = x + ox
                        if xx < 0 || xx >= width { continue }
                        let ni = yy * width + xx
                        if alpha[ni] > bestA {
                            bestA = alpha[ni]
                            best = ni
                        }
                    }
                }
                if best != i, bestA >= 0.98 {
                    let src = best * 4
                    let dst = i * 4
                    bytes[dst] = original[src]
                    bytes[dst + 1] = original[src + 1]
                    bytes[dst + 2] = original[src + 2]
                }
            }
        }
    }

    private static func alignFeetToBottom(_ bytes: inout [UInt8], width: Int, height: Int) {
        var lowest = -1
        for y in stride(from: height - 1, through: 0, by: -1) {
            var opaque = 0
            for x in 0..<width {
                if bytes[(y * width + x) * 4 + 3] > 28 {
                    opaque += 1
                    if opaque >= 3 { break }
                }
            }
            if opaque >= 3 {
                lowest = y
                break
            }
        }
        guard lowest >= 0 else { return }
        let target = height - 3
        let shift = target - lowest
        guard shift != 0 else { return }

        var shifted = [UInt8](repeating: 0, count: bytes.count)
        for y in 0..<height {
            let srcY = y - shift
            if srcY < 0 || srcY >= height { continue }
            let dst = y * width * 4
            let src = srcY * width * 4
            shifted.replaceSubrange(dst..<(dst + width * 4), with: bytes[src..<(src + width * 4)])
        }
        bytes = shifted
    }

    private static func makePremultipliedImage(bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private static func rgbToHSV(_ r: Float, _ g: Float, _ b: Float) -> (h: Float, s: Float, v: Float) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        var hue: Float = 0
        if delta > 0.00001 {
            if maxC == r {
                hue = 60 * (((g - b) / delta).truncatingRemainder(dividingBy: 6))
            } else if maxC == g {
                hue = 60 * (((b - r) / delta) + 2)
            } else {
                hue = 60 * (((r - g) / delta) + 4)
            }
        }
        if hue < 0 { hue += 360 }
        let sat: Float = maxC > 0.00001 ? delta / maxC : 0
        return (hue, sat, maxC)
    }

    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    private static func simdLength(_ v: SIMD2<Float>) -> Float {
        sqrt(v.x * v.x + v.y * v.y)
    }
}
