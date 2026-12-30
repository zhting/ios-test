import AVFoundation
import CoreGraphics
import Foundation

enum Woman360SelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true
        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        guard let url = Woman360FrameCache.bundledURL() else {
            check("woman360 video bundled", false)
            return (false, details)
        }
        check("woman360 video bundled", true)

        do {
            let keyed = try Woman360FrameCache.decodeKeyedFrame(url: url, index: 0)
            check("frame 0 decodes and keys", keyed.width > 0 && keyed.height > 0)
            let stats = Woman360FrameCache.alphaStats(of: keyed)
            details.append(String(format: "opaque %.3f transparent %.3f", stats.opaque, stats.transparent))
            check("opaque ratio stays between 10% and 55%", stats.opaque >= 0.10 && stats.opaque <= 0.55)
            check("transparent ratio exceeds 40%", stats.transparent > 0.40)
            check("keyed frame keeps visible alpha", stats.opaque > 0.10)
        } catch {
            check("frame 0 decodes and keys", false)
            check("opaque ratio stays between 10% and 55%", false)
            check("transparent ratio exceeds 40%", false)
            check("keyed frame keeps visible alpha", false)
        }

        check("front azimuth is 0", abs(Woman360ChromaKey.azimuthDegrees(forwardXZ: SIMD2(0, 1), toCameraXZ: SIMD2(0, 1))) < 0.1)
        check("right azimuth is 90", abs(Woman360ChromaKey.azimuthDegrees(forwardXZ: SIMD2(0, 1), toCameraXZ: SIMD2(-1, 0)) - 90) < 0.2)
        check("back azimuth is 180", abs(Woman360ChromaKey.azimuthDegrees(forwardXZ: SIMD2(0, 1), toCameraXZ: SIMD2(0, -1)) - 180) < 0.2)
        check("left azimuth is 270", abs(Woman360ChromaKey.azimuthDegrees(forwardXZ: SIMD2(0, 1), toCameraXZ: SIMD2(1, 0)) - 270) < 0.2)
        return (passed, details)
    }
}
