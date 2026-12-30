import Foundation
import simd

/// MediaPipe 21-point world landmarks in meters, origin near the hand center.
struct HandWorldJoints {
    var points: [SIMD3<Float>]

    static let wrist = 0
    static let thumbTip = 4
    static let indexMCP = 5
    static let indexTip = 8
    static let middleMCP = 9
    static let middleTip = 12
    static let ringMCP = 13
    static let ringTip = 16
    static let littleMCP = 17
    static let littleTip = 20

    init?(points: [SIMD3<Float>]) {
        guard points.count >= 21 else { return nil }
        self.points = Array(points.prefix(21))
    }

    subscript(_ index: Int) -> SIMD3<Float> { points[index] }

    var palmSpan: Float {
        max(simd_length(self[Self.middleMCP] - self[Self.wrist]), 0.0001)
    }

    var palmWidth: Float {
        simd_length(self[Self.indexMCP] - self[Self.littleMCP])
    }

    var pinchDistance: Float {
        simd_length(self[Self.thumbTip] - self[Self.indexTip])
    }

    var pinchRatio: Float {
        pinchDistance / palmSpan
    }

    func extensionRatio(tip: Int, mcp: Int) -> Float {
        let tipDist = simd_length(self[tip] - self[Self.wrist])
        let mcpDist = max(simd_length(self[mcp] - self[Self.wrist]), 0.0001)
        return tipDist / mcpDist
    }

    /// World landmarks are camera-aligned meters. A palm facing the camera has a
    /// normal dominated by Z; an edge-on palm does not.
    var palmFacesCamera: Bool {
        let across = self[Self.indexMCP] - self[Self.wrist]
        let down = self[Self.littleMCP] - self[Self.wrist]
        let normal = simd_cross(across, down)
        let length = simd_length(normal)
        guard length > 0.00001 else { return false }
        return abs(normal.z) / length > 0.42
    }
}

enum HandWorldPoseLibrary {
    static func pinch() -> HandWorldJoints {
        HandWorldJoints(points: pose(
            thumbTip: SIMD3<Float>(0.012, 0.046, 0.010),
            indexTip: SIMD3<Float>(0.016, 0.048, 0.012),
            middleTip: SIMD3<Float>(0.028, 0.030, 0.004),
            ringTip: SIMD3<Float>(0.034, 0.022, 0.000),
            littleTip: SIMD3<Float>(0.038, 0.016, -0.004)
        ))!
    }

    static func openPalm() -> HandWorldJoints {
        HandWorldJoints(points: pose(
            thumbTip: SIMD3<Float>(-0.046, 0.038, 0.008),
            indexTip: SIMD3<Float>(-0.018, 0.092, 0.004),
            middleTip: SIMD3<Float>(0.000, 0.100, 0.000),
            ringTip: SIMD3<Float>(0.018, 0.092, -0.002),
            littleTip: SIMD3<Float>(0.034, 0.078, -0.004)
        ))!
    }

    static func pointing() -> HandWorldJoints {
        HandWorldJoints(points: pose(
            thumbTip: SIMD3<Float>(-0.020, 0.028, 0.010),
            indexTip: SIMD3<Float>(-0.016, 0.094, 0.006),
            middleTip: SIMD3<Float>(0.010, 0.028, 0.002),
            ringTip: SIMD3<Float>(0.020, 0.022, 0.000),
            littleTip: SIMD3<Float>(0.028, 0.018, -0.002)
        ))!
    }

    private static func pose(
        thumbTip: SIMD3<Float>,
        indexTip: SIMD3<Float>,
        middleTip: SIMD3<Float>,
        ringTip: SIMD3<Float>,
        littleTip: SIMD3<Float>
    ) -> [SIMD3<Float>] {
        var points = Array(repeating: SIMD3<Float>.zero, count: 21)
        points[0] = SIMD3<Float>(0.000, 0.000, 0.000)
        points[1] = SIMD3<Float>(-0.018, 0.012, 0.006)
        points[2] = SIMD3<Float>(-0.028, 0.024, 0.008)
        points[3] = SIMD3<Float>(-0.034, 0.034, 0.010)
        points[4] = thumbTip
        points[5] = SIMD3<Float>(-0.016, 0.038, 0.004)
        points[6] = SIMD3<Float>(-0.017, 0.056, 0.004)
        points[7] = SIMD3<Float>(-0.017, 0.072, 0.004)
        points[8] = indexTip
        points[9] = SIMD3<Float>(0.000, 0.040, 0.000)
        points[10] = SIMD3<Float>(0.000, 0.060, 0.000)
        points[11] = SIMD3<Float>(0.000, 0.078, 0.000)
        points[12] = middleTip
        points[13] = SIMD3<Float>(0.016, 0.038, -0.002)
        points[14] = SIMD3<Float>(0.017, 0.054, -0.002)
        points[15] = SIMD3<Float>(0.018, 0.068, -0.002)
        points[16] = ringTip
        points[17] = SIMD3<Float>(0.030, 0.032, -0.004)
        points[18] = SIMD3<Float>(0.032, 0.046, -0.004)
        points[19] = SIMD3<Float>(0.033, 0.058, -0.004)
        points[20] = littleTip
        return points
    }
}
