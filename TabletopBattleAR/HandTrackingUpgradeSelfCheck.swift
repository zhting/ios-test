import CoreGraphics
import CoreVideo
import Foundation
import simd

enum HandTrackingUpgradeSelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true
        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        check("mediapipe model bundled", MediaPipeHandLandmarker.modelBundled)

        let viewport = CGSize(width: 390, height: 844)
        let topLeft = HandInteractionTracker.portraitViewPoint(vision: SIMD2<Float>(0, 1), viewport: viewport)
        let center = HandInteractionTracker.portraitViewPoint(vision: SIMD2<Float>(0.5, 0.5), viewport: viewport)
        let bottomRight = HandInteractionTracker.portraitViewPoint(vision: SIMD2<Float>(1, 0), viewport: viewport)
        check("portrait top-left maps to view origin", abs(topLeft.x) < 0.6 && abs(topLeft.y) < 0.6)
        check("portrait center maps to view center", abs(center.x - 195) < 0.6 && abs(center.y - 422) < 0.6)
        check("portrait bottom-right maps to view corner", abs(bottomRight.x - 390) < 0.6 && abs(bottomRight.y - 844) < 0.6)
        let left = HandInteractionTracker.portraitViewPoint(vision: SIMD2<Float>(0.30, 0.50), viewport: viewport)
        let right = HandInteractionTracker.portraitViewPoint(vision: SIMD2<Float>(0.70, 0.50), viewport: viewport)
        let swipeVx = Float((right.x - left.x) / viewport.width) / 0.20
        check("left-to-right swipe velocity is positive", swipeVx > 0.35)

        if let yuv = HandInteractionTracker.make420fPixelBuffer() {
            check("420f buffer format", CVPixelBufferGetPixelFormatType(yuv) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
            check("mediapipe rejects ARKit 420f", HandInteractionTracker.mediaPipeRejects420f(yuv))
            let ingested = HandInteractionTracker.ingestVision(
                pixelBuffer: yuv,
                viewport: viewport,
                displayTransform: HandInteractionTracker.portraitStandInTransform
            )
            check("420f copy keeps pixel format", ingested.copiedFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
            check("vision ingest has zero pixel-format errors", ingested.visionError == nil)
            check("blank 420f frame reports no hand", ingested.sample.detected == false)
        } else {
            check("420f buffer format", false)
            check("mediapipe rejects ARKit 420f", false)
            check("420f copy keeps pixel format", false)
            check("vision ingest has zero pixel-format errors", false)
            check("blank 420f frame reports no hand", false)
        }

        var still = OneEuroFilter1D(minCutoff: 1.0, beta: 0.02, dCutoff: 1.0)
        var stillValues: [Float] = []
        for i in 0..<24 {
            let noisy: Float = 10 + (i % 2 == 0 ? 0.04 : -0.04)
            stillValues.append(still.filter(noisy, timestamp: Float(i) / 60))
        }
        let stillSpan = (stillValues.suffix(8).max() ?? 0) - (stillValues.suffix(8).min() ?? 0)
        check("one euro still jitter low", stillSpan < 0.05)

        var fast = OneEuroFilter1D(minCutoff: 1.0, beta: 0.4, dCutoff: 1.0)
        _ = fast.filter(0, timestamp: 0)
        let afterJump = fast.filter(10, timestamp: 1.0 / 60.0)
        check("one euro tracks fast jump", afterJump > 4.5)

        let pinch = HandWorldPoseLibrary.pinch()
        let palm = HandWorldPoseLibrary.openPalm()
        let point = HandWorldPoseLibrary.pointing()
        check("3d pinch ratio", pinch.pinchRatio < 0.36)
        check("3d classify pinch", HandGestureClassifier.classifyWorld(pinch, pinchEngaged: true) == .pinch)
        check("3d classify open palm", HandGestureClassifier.classifyWorld(palm, pinchEngaged: false) == .openPalm)
        check("3d classify pointing", HandGestureClassifier.classifyWorld(point, pinchEngaged: false) == .point)
        check("3d open palm helper", HandGestureClassifier.isOpenPalmWorld(palm))
        check("3d pointing helper", HandGestureClassifier.isPointingWorld(point))

        var pinchHold = PinchHysteresis()
        check("grace keeps pinch on brief miss", {
            _ = pinchHold.update(ratio: 0.22)
            return pinchHold.update(ratio: nil, dt: 0.08) == true
        }())
        check("grace releases after window", pinchHold.update(ratio: nil, dt: 0.20) == false)

        let oriented = HandInteractionTracker.orientedPoint(SIMD2<Float>(0.25, 0.80), space: .mediaPipeTopLeft)
        check("mediapipe keeps top-left coords", abs(oriented.x - 0.25) < 0.0001 && abs(oriented.y - 0.80) < 0.0001)
        let captured = HandInteractionTracker.capturedNormalized(fromOrientedTopLeft: SIMD2<Float>(0.25, 0.80))
        check("portrait to captured mapping", abs(captured.x - 0.80) < 0.0001 && abs(captured.y - 0.75) < 0.0001)
        let screen = HandInteractionTracker.viewPoint(
            oriented: SIMD2<Float>(0.25, 0.80),
            transform: .identity,
            viewport: CGSize(width: 100, height: 200)
        )
        check("screen mapping uses captured coords", abs(screen.x - 80) < 0.01 && abs(screen.y - 150) < 0.01)
        check("open palm faces camera", palm.palmFacesCamera)

        let lidar = LiDARSwipeSelfCheck.run()
        details.append(contentsOf: lidar.details)
        if !lidar.passed { passed = false }

        return (passed, details)
    }
}
