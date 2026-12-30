import CoreGraphics
import Foundation
import Vision

struct TryOnJoint {
    var point: CGPoint
    var confidence: Float
}

struct TryOnPose {
    var nose: TryOnJoint?
    var neck: TryOnJoint?
    var leftShoulder: TryOnJoint?
    var rightShoulder: TryOnJoint?
    var leftElbow: TryOnJoint?
    var rightElbow: TryOnJoint?
    var leftWrist: TryOnJoint?
    var rightWrist: TryOnJoint?
    var root: TryOnJoint?
    var leftHip: TryOnJoint?
    var rightHip: TryOnJoint?
    var imageSize: CGSize
}

struct TryOnQuad {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    var points: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    var isFinite: Bool {
        points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
    }

    var center: CGPoint {
        CGPoint(
            x: (topLeft.x + topRight.x + bottomRight.x + bottomLeft.x) * 0.25,
            y: (topLeft.y + topRight.y + bottomRight.y + bottomLeft.y) * 0.25
        )
    }

    func scaled(by scale: CGFloat) -> TryOnQuad {
        let c = center
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: c.x + (p.x - c.x) * scale, y: c.y + (p.y - c.y) * scale)
        }
        return TryOnQuad(topLeft: map(topLeft), topRight: map(topRight), bottomRight: map(bottomRight), bottomLeft: map(bottomLeft))
    }
}

struct TryOnSleeveFit {
    var upper: TryOnQuad
    var lower: TryOnQuad?
}

struct TryOnPoseSolution {
    var torso: TryOnQuad
    var leftSleeve: TryOnSleeveFit?
    var rightSleeve: TryOnSleeveFit?
    var faceCenter: CGPoint
    var faceRadius: CGFloat
    var leftWrist: CGPoint?
    var rightWrist: CGPoint?
    var hipsEstimated: Bool
    var locked: Bool
}

enum TryOnPoseSolver {
    static let hipDropFactor: CGFloat = 1.35
    static let minConfidence: Float = 0.18

    static func pose(from observation: VNHumanBodyPoseObservation, imageSize: CGSize) -> TryOnPose {
        func joint(_ name: VNHumanBodyPoseObservation.JointName) -> TryOnJoint? {
            guard let point = try? observation.recognizedPoint(name), point.confidence >= minConfidence else { return nil }
            return TryOnJoint(
                point: CGPoint(x: point.location.x * imageSize.width, y: (1 - point.location.y) * imageSize.height),
                confidence: point.confidence
            )
        }
        return TryOnPose(
            nose: joint(.nose),
            neck: joint(.neck),
            leftShoulder: joint(.leftShoulder),
            rightShoulder: joint(.rightShoulder),
            leftElbow: joint(.leftElbow),
            rightElbow: joint(.rightElbow),
            leftWrist: joint(.leftWrist),
            rightWrist: joint(.rightWrist),
            root: joint(.root),
            leftHip: joint(.leftHip),
            rightHip: joint(.rightHip),
            imageSize: imageSize
        )
    }

    static func solve(_ pose: TryOnPose, fitScale: CGFloat, sleeved: Bool) -> TryOnPoseSolution? {
        guard let leftShoulder = pose.leftShoulder?.point,
              let rightShoulder = pose.rightShoulder?.point else { return nil }

        let neck = pose.neck?.point ?? CGPoint(
            x: (leftShoulder.x + rightShoulder.x) * 0.5,
            y: (leftShoulder.y + rightShoulder.y) * 0.5 - 8
        )
        let shoulderWidth = max(hypot(rightShoulder.x - leftShoulder.x, rightShoulder.y - leftShoulder.y), 24)
        let hipsEstimated = pose.leftHip == nil || pose.rightHip == nil
        let hipY: CGFloat
        let leftHip: CGPoint
        let rightHip: CGPoint
        if let lh = pose.leftHip?.point, let rh = pose.rightHip?.point {
            leftHip = lh
            rightHip = rh
            hipY = (lh.y + rh.y) * 0.5
        } else {
            hipY = neck.y + shoulderWidth * hipDropFactor
            let hipHalf = shoulderWidth * 0.42
            let midX = pose.root?.point.x ?? ((leftShoulder.x + rightShoulder.x) * 0.5)
            leftHip = CGPoint(x: midX - hipHalf, y: hipY)
            rightHip = CGPoint(x: midX + hipHalf, y: hipY)
        }

        var torso = TryOnQuad(
            topLeft: leftShoulder,
            topRight: rightShoulder,
            bottomRight: rightHip,
            bottomLeft: leftHip
        )
        torso = expandTorso(torso, neck: neck, scale: fitScale)
        guard torso.isFinite else { return nil }

        let leftSleeve = sleeved ? sleeveFit(
            shoulder: torso.topLeft,
            elbow: pose.leftElbow?.point,
            wrist: pose.leftWrist?.point,
            width: shoulderWidth * 0.34 * fitScale
        ) : nil
        let rightSleeve = sleeved ? sleeveFit(
            shoulder: torso.topRight,
            elbow: pose.rightElbow?.point,
            wrist: pose.rightWrist?.point,
            width: shoulderWidth * 0.34 * fitScale
        ) : nil

        let faceCenter = pose.nose?.point ?? CGPoint(x: neck.x, y: neck.y - shoulderWidth * 0.28)
        let faceRadius = shoulderWidth * 0.38
        let solution = TryOnPoseSolution(
            torso: torso,
            leftSleeve: leftSleeve,
            rightSleeve: rightSleeve,
            faceCenter: faceCenter,
            faceRadius: faceRadius,
            leftWrist: pose.leftWrist?.point,
            rightWrist: pose.rightWrist?.point,
            hipsEstimated: hipsEstimated,
            locked: true
        )
        guard solutionIsFinite(solution) else { return nil }
        return solution
    }

    static func ema(_ previous: TryOnPose?, current: TryOnPose, alpha: CGFloat = 0.38) -> TryOnPose {
        guard let previous else { return current }
        func blend(_ old: TryOnJoint?, _ new: TryOnJoint?) -> TryOnJoint? {
            guard let new else { return old }
            guard let old else { return new }
            return TryOnJoint(
                point: CGPoint(
                    x: old.point.x + (new.point.x - old.point.x) * alpha,
                    y: old.point.y + (new.point.y - old.point.y) * alpha
                ),
                confidence: new.confidence
            )
        }
        return TryOnPose(
            nose: blend(previous.nose, current.nose),
            neck: blend(previous.neck, current.neck),
            leftShoulder: blend(previous.leftShoulder, current.leftShoulder),
            rightShoulder: blend(previous.rightShoulder, current.rightShoulder),
            leftElbow: blend(previous.leftElbow, current.leftElbow),
            rightElbow: blend(previous.rightElbow, current.rightElbow),
            leftWrist: blend(previous.leftWrist, current.leftWrist),
            rightWrist: blend(previous.rightWrist, current.rightWrist),
            root: blend(previous.root, current.root),
            leftHip: blend(previous.leftHip, current.leftHip),
            rightHip: blend(previous.rightHip, current.rightHip),
            imageSize: current.imageSize
        )
    }

    static func syntheticFullTorso(imageSize: CGSize = CGSize(width: 720, height: 1280)) -> TryOnPose {
        func j(_ x: CGFloat, _ y: CGFloat) -> TryOnJoint { TryOnJoint(point: CGPoint(x: x, y: y), confidence: 0.95) }
        return TryOnPose(
            nose: j(360, 250),
            neck: j(360, 340),
            leftShoulder: j(250, 380),
            rightShoulder: j(470, 380),
            leftElbow: j(210, 520),
            rightElbow: j(510, 520),
            leftWrist: j(200, 660),
            rightWrist: j(520, 660),
            root: j(360, 640),
            leftHip: j(290, 640),
            rightHip: j(430, 640),
            imageSize: imageSize
        )
    }

    static func syntheticCloseUp(imageSize: CGSize = CGSize(width: 720, height: 1280)) -> TryOnPose {
        var pose = syntheticFullTorso(imageSize: imageSize)
        pose.leftHip = nil
        pose.rightHip = nil
        pose.root = nil
        pose.leftWrist = TryOnJoint(point: CGPoint(x: 220, y: 700), confidence: 0.9)
        pose.rightWrist = TryOnJoint(point: CGPoint(x: 500, y: 700), confidence: 0.9)
        return pose
    }

    private static func expandTorso(_ quad: TryOnQuad, neck: CGPoint, scale: CGFloat) -> TryOnQuad {
        var expanded = quad.scaled(by: max(0.85, min(scale, 1.25)) * 1.06)
        let lift = hypot(quad.topRight.x - quad.topLeft.x, quad.topRight.y - quad.topLeft.y) * 0.08
        expanded.topLeft.y -= lift
        expanded.topRight.y -= lift
        expanded.topLeft.x -= 6
        expanded.topRight.x += 6
        _ = neck
        return expanded
    }

    private static func sleeveFit(shoulder: CGPoint, elbow: CGPoint?, wrist: CGPoint?, width: CGFloat) -> TryOnSleeveFit? {
        let end = elbow ?? wrist
        guard let end else { return nil }
        let reach = CGPoint(
            x: shoulder.x + (end.x - shoulder.x) * 0.08,
            y: shoulder.y + (end.y - shoulder.y) * 0.08
        )
        let upperEnd: CGPoint
        if elbow != nil, wrist != nil {
            upperEnd = CGPoint(
                x: end.x + (end.x - shoulder.x) * 0.16,
                y: end.y + (end.y - shoulder.y) * 0.16
            )
        } else {
            upperEnd = end
        }
        let upper = segmentQuad(from: CGPoint(
            x: shoulder.x - (reach.x - shoulder.x),
            y: shoulder.y - (reach.y - shoulder.y)
        ), to: upperEnd, width: width)
        var lower: TryOnQuad?
        if let elbow, let wrist {
            let lowerStart = CGPoint(
                x: elbow.x - (wrist.x - elbow.x) * 0.16,
                y: elbow.y - (wrist.y - elbow.y) * 0.16
            )
            lower = segmentQuad(from: lowerStart, to: wrist, width: width * 0.90)
        }
        guard upper.isFinite, lower?.isFinite ?? true else { return nil }
        return TryOnSleeveFit(upper: upper, lower: lower)
    }

    private static func segmentQuad(from start: CGPoint, to end: CGPoint, width: CGFloat) -> TryOnQuad {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(hypot(dx, dy), 1)
        let nx = -dy / length * width * 0.5
        let ny = dx / length * width * 0.5
        return TryOnQuad(
            topLeft: CGPoint(x: start.x + nx, y: start.y + ny),
            topRight: CGPoint(x: start.x - nx, y: start.y - ny),
            bottomRight: CGPoint(x: end.x - nx, y: end.y - ny),
            bottomLeft: CGPoint(x: end.x + nx, y: end.y + ny)
        )
    }

    private static func solutionIsFinite(_ solution: TryOnPoseSolution) -> Bool {
        guard solution.torso.isFinite, solution.faceCenter.x.isFinite, solution.faceRadius.isFinite else { return false }
        if let left = solution.leftSleeve, !left.upper.isFinite { return false }
        if let right = solution.rightSleeve, !right.upper.isFinite { return false }
        if let lower = solution.leftSleeve?.lower, !lower.isFinite { return false }
        if let lower = solution.rightSleeve?.lower, !lower.isFinite { return false }
        return true
    }
}
