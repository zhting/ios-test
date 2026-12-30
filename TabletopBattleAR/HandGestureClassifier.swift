import Foundation
import simd

enum HandGestureKind: String {
    case none
    case pinch
    case openPalm
    case point
    case other
}

struct HandJoints2D {
    var wrist: SIMD2<Float>
    var thumbTip: SIMD2<Float>
    var thumbMP: SIMD2<Float>
    var indexTip: SIMD2<Float>
    var indexMCP: SIMD2<Float>
    var middleTip: SIMD2<Float>
    var middleMCP: SIMD2<Float>
    var ringTip: SIMD2<Float>
    var ringMCP: SIMD2<Float>
    var littleTip: SIMD2<Float>
    var littleMCP: SIMD2<Float>

    var thumbIP: SIMD2<Float> { (thumbMP + thumbTip) * 0.5 }
    var indexPIP: SIMD2<Float> { (indexMCP + indexTip) * 0.5 }
    var middlePIP: SIMD2<Float> { (middleMCP + middleTip) * 0.5 }
    var ringPIP: SIMD2<Float> { (ringMCP + ringTip) * 0.5 }
    var littlePIP: SIMD2<Float> { (littleMCP + littleTip) * 0.5 }

    var palmCenter: SIMD2<Float> {
        (wrist + indexMCP + middleMCP + ringMCP) / 4
    }

    var pinchMidpoint: SIMD2<Float> {
        (thumbTip + indexTip) / 2
    }

    var handSize: Float {
        max(simd_length(middleMCP - wrist), 0.0001)
    }

    var pinchRatio: Float {
        simd_length(thumbTip - indexTip) / handSize
    }
}

/// Scale-normalized pinch with hysteresis. Missing ratios keep the last engaged state
/// so a brief occlusion does not immediately count as a release.
struct PinchHysteresis {
    var engaged = false
    let engageThreshold: Float = 0.36
    let releaseThreshold: Float = 0.52
    var graceWindow: Float = 0.18
    private var missingTime: Float = 0

    mutating func reset() {
        engaged = false
        missingTime = 0
    }

    mutating func update(ratio: Float?, dt: Float = 0) -> Bool {
        guard let ratio, ratio.isFinite else {
            missingTime += max(dt, 0)
            if engaged, missingTime > graceWindow {
                engaged = false
            }
            return engaged
        }
        missingTime = 0
        if engaged {
            if ratio > releaseThreshold {
                engaged = false
            }
        } else if ratio < engageThreshold {
            engaged = true
        }
        return engaged
    }
}

enum HandGestureClassifier {
    static func classify(_ joints: HandJoints2D, pinchEngaged: Bool) -> HandGestureKind {
        if pinchEngaged || joints.pinchRatio < 0.36 {
            return .pinch
        }
        if isPointing(joints) {
            return .point
        }
        if isOpenPalm(joints) {
            return .openPalm
        }
        return .other
    }

    static func isOpenPalm(_ joints: HandJoints2D) -> Bool {
        guard joints.pinchRatio >= 0.36 else { return false }
        return isExtended(tip: joints.thumbTip, joint: joints.thumbMP, wrist: joints.wrist)
            && isExtended(tip: joints.indexTip, joint: joints.indexMCP, wrist: joints.wrist)
            && isExtended(tip: joints.middleTip, joint: joints.middleMCP, wrist: joints.wrist)
            && isExtended(tip: joints.ringTip, joint: joints.ringMCP, wrist: joints.wrist)
            && isExtended(tip: joints.littleTip, joint: joints.littleMCP, wrist: joints.wrist)
    }

    static func isPointing(_ joints: HandJoints2D) -> Bool {
        guard joints.pinchRatio >= 0.36 else { return false }
        let indexExtended = isExtended(tip: joints.indexTip, joint: joints.indexMCP, wrist: joints.wrist)
        let middleCurled = isCurled(tip: joints.middleTip, joint: joints.middleMCP, wrist: joints.wrist)
        let ringCurled = isCurled(tip: joints.ringTip, joint: joints.ringMCP, wrist: joints.wrist)
        let littleCurled = isCurled(tip: joints.littleTip, joint: joints.littleMCP, wrist: joints.wrist)
        return indexExtended && middleCurled && ringCurled && littleCurled
    }

    static func isExtended(tip: SIMD2<Float>, joint: SIMD2<Float>, wrist: SIMD2<Float>) -> Bool {
        simd_length(tip - wrist) > simd_length(joint - wrist) * 1.12
    }

    static func isCurled(tip: SIMD2<Float>, joint: SIMD2<Float>, wrist: SIMD2<Float>) -> Bool {
        simd_length(tip - wrist) < simd_length(joint - wrist) * 1.18
    }

    static func classifyWorld(
        _ joints: HandWorldJoints,
        pinchEngaged: Bool,
        imageJoints: HandJoints2D? = nil
    ) -> HandGestureKind {
        if pinchEngaged || joints.pinchRatio < 0.38 {
            return .pinch
        }
        if isPointingWorld(joints) {
            return .point
        }
        if isOpenPalmWorld(joints, imageJoints: imageJoints) {
            return .openPalm
        }
        return .other
    }

    static func isOpenPalmWorld(_ joints: HandWorldJoints, imageJoints: HandJoints2D? = nil) -> Bool {
        guard joints.pinchRatio >= 0.38 else { return false }
        guard joints.palmWidth > joints.palmSpan * 0.42 else { return false }
        guard joints.palmFacesCamera else { return false }
        if let imageJoints {
            let projectedWidth = simd_length(imageJoints.indexMCP - imageJoints.littleMCP)
            guard projectedWidth > imageJoints.handSize * 0.34 else { return false }
        }
        let fingers = [
            (HandWorldJoints.indexTip, HandWorldJoints.indexMCP),
            (HandWorldJoints.middleTip, HandWorldJoints.middleMCP),
            (HandWorldJoints.ringTip, HandWorldJoints.ringMCP),
            (HandWorldJoints.littleTip, HandWorldJoints.littleMCP)
        ]
        return fingers.allSatisfy { joints.extensionRatio(tip: $0.0, mcp: $0.1) > 1.28 }
    }

    static func isPointingWorld(_ joints: HandWorldJoints) -> Bool {
        guard joints.pinchRatio >= 0.38 else { return false }
        let indexExtended = joints.extensionRatio(tip: HandWorldJoints.indexTip, mcp: HandWorldJoints.indexMCP) > 1.28
        let middleCurled = joints.extensionRatio(tip: HandWorldJoints.middleTip, mcp: HandWorldJoints.middleMCP) < 1.22
        let ringCurled = joints.extensionRatio(tip: HandWorldJoints.ringTip, mcp: HandWorldJoints.ringMCP) < 1.22
        let littleCurled = joints.extensionRatio(tip: HandWorldJoints.littleTip, mcp: HandWorldJoints.littleMCP) < 1.22
        return indexExtended && middleCurled && ringCurled && littleCurled
    }
}

enum HandPoseLibrary {
    static func pinch() -> HandJoints2D {
        HandJoints2D(
            wrist: SIMD2<Float>(0.50, 0.20),
            thumbTip: SIMD2<Float>(0.49, 0.46),
            thumbMP: SIMD2<Float>(0.46, 0.34),
            indexTip: SIMD2<Float>(0.51, 0.47),
            indexMCP: SIMD2<Float>(0.50, 0.36),
            middleTip: SIMD2<Float>(0.56, 0.40),
            middleMCP: SIMD2<Float>(0.54, 0.34),
            ringTip: SIMD2<Float>(0.60, 0.38),
            ringMCP: SIMD2<Float>(0.57, 0.33),
            littleTip: SIMD2<Float>(0.63, 0.36),
            littleMCP: SIMD2<Float>(0.60, 0.32)
        )
    }

    static func openPalm() -> HandJoints2D {
        HandJoints2D(
            wrist: SIMD2<Float>(0.50, 0.18),
            thumbTip: SIMD2<Float>(0.34, 0.40),
            thumbMP: SIMD2<Float>(0.40, 0.30),
            indexTip: SIMD2<Float>(0.44, 0.52),
            indexMCP: SIMD2<Float>(0.46, 0.34),
            middleTip: SIMD2<Float>(0.50, 0.56),
            middleMCP: SIMD2<Float>(0.50, 0.35),
            ringTip: SIMD2<Float>(0.56, 0.53),
            ringMCP: SIMD2<Float>(0.54, 0.34),
            littleTip: SIMD2<Float>(0.62, 0.48),
            littleMCP: SIMD2<Float>(0.58, 0.32)
        )
    }

    static func pointing() -> HandJoints2D {
        HandJoints2D(
            wrist: SIMD2<Float>(0.50, 0.18),
            thumbTip: SIMD2<Float>(0.42, 0.30),
            thumbMP: SIMD2<Float>(0.44, 0.26),
            indexTip: SIMD2<Float>(0.50, 0.56),
            indexMCP: SIMD2<Float>(0.50, 0.34),
            middleTip: SIMD2<Float>(0.53, 0.28),
            middleMCP: SIMD2<Float>(0.54, 0.34),
            ringTip: SIMD2<Float>(0.56, 0.27),
            ringMCP: SIMD2<Float>(0.57, 0.33),
            littleTip: SIMD2<Float>(0.59, 0.26),
            littleMCP: SIMD2<Float>(0.60, 0.31)
        )
    }
}
