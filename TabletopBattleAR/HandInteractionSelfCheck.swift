import CoreGraphics
import Foundation
import simd

enum HandInteractionSelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true

        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        var pinch = PinchHysteresis()
        check("pinch engages below 0.36", pinch.update(ratio: 0.30) == true)
        check("pinch holds through hysteresis", pinch.update(ratio: 0.44) == true)
        check("pinch releases above 0.52", pinch.update(ratio: 0.60) == false)
        check("pinch stays released inside band", pinch.update(ratio: 0.44) == false)

        let pinchPose = HandPoseLibrary.pinch()
        let palmPose = HandPoseLibrary.openPalm()
        let pointPose = HandPoseLibrary.pointing()
        check("classify pinch", HandGestureClassifier.classify(pinchPose, pinchEngaged: true) == .pinch)
        check("classify open palm", HandGestureClassifier.classify(palmPose, pinchEngaged: false) == .openPalm)
        check("classify pointing", HandGestureClassifier.classify(pointPose, pinchEngaged: false) == .point)
        check("open palm helper", HandGestureClassifier.isOpenPalm(palmPose))
        check("pointing helper", HandGestureClassifier.isPointing(pointPose))

        let controller = HandInteractionController()
        var feet = SIMD3<Float>(0, 0, 0)
        var observation = HandInteractionObservation()
        observation.handDetected = true
        observation.gesture = .pinch
        observation.pinchHeld = true
        observation.pinchWorld = SIMD3<Float>(0.02, 0.12, 0.01)
        observation.dancerBodyWorld = SIMD3<Float>(0, 0.10, 0)
        observation.dancerFeetWorld = feet
        observation.pinchScreen = CGPoint(x: 200, y: 400)
        observation.dancerBodyScreen = CGPoint(x: 210, y: 408)

        var output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: feet) { drop in
            SIMD3<Float>(drop.x, 0, drop.z)
        }
        check("grab starts carrying", output.state == .carrying && output.haptic == .grab)

        observation.pinchWorld = SIMD3<Float>(0.08, 0.18, -0.03)
        feet = output.feetWorld
        output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: feet) { drop in
            SIMD3<Float>(drop.x, 0, drop.z)
        }
        check("carry follows pinch", output.state == .carrying && output.overridePose)

        observation.pinchHeld = false
        observation.gesture = .other
        observation.handDetected = true
        output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: output.feetWorld) { drop in
            SIMD3<Float>(drop.x, 0.0, drop.z)
        }
        check("release starts landing", output.state == .landing && output.haptic == .release)

        for _ in 0..<20 {
            output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: output.feetWorld) { drop in
                SIMD3<Float>(drop.x, 0.0, drop.z)
            }
        }
        check("landing returns to roaming", output.state == .roaming)
        check("landed near table height", abs(output.feetWorld.y) < 0.02)

        controller.reset()
        observation = HandInteractionObservation()
        observation.handDetected = true
        observation.gesture = .openPalm
        observation.palmWorld = SIMD3<Float>(0.01, 0.11, 0.00)
        observation.dancerBodyWorld = SIMD3<Float>(0, 0.10, 0)
        observation.palmScreen = CGPoint(x: 180, y: 420)
        observation.dancerBodyScreen = CGPoint(x: 184, y: 418)
        for _ in 0..<30 {
            output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: SIMD3<Float>(0, 0, 0)) { drop in
                SIMD3<Float>(drop.x, 0, drop.z)
            }
        }
        check("open palm perch after hold", output.state == .perched)

        observation.handDetected = false
        observation.gesture = .none
        for _ in 0..<20 {
            output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: output.feetWorld) { drop in
                SIMD3<Float>(drop.x, 0, drop.z)
            }
        }
        check("perch drops after hand leaves", output.state == .landing || output.state == .roaming)

        controller.reset()
        observation = HandInteractionObservation()
        observation.handDetected = true
        observation.gesture = .point
        observation.pointTargetWorld = SIMD3<Float>(0.12, 0, -0.08)
        output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: SIMD3<Float>(0, 0, 0)) { drop in
            SIMD3<Float>(drop.x, 0, drop.z)
        }
        check("point starts guiding", output.state == .guiding && output.showGuideRing)

        controller.reset()
        observation = HandInteractionObservation()
        observation.handDetected = true
        observation.gesture = .pinch
        observation.pinchHeld = true
        observation.pinchWorld = SIMD3<Float>(1.4, 0.8, 1.2)
        observation.dancerBodyWorld = SIMD3<Float>(0, 0.10, 0)
        observation.pinchScreen = CGPoint(x: 200, y: 400)
        observation.dancerBodyScreen = CGPoint(x: 300, y: 430)
        output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: SIMD3<Float>(0, 0, 0)) { drop in
            SIMD3<Float>(drop.x, 0, drop.z)
        }
        check("screen pinch within 120 pt grabs dancer", output.state == .carrying)

        controller.reset()
        observation = HandInteractionObservation()
        observation.handDetected = true
        observation.gesture = .openPalm
        observation.palmWorld = SIMD3<Float>(1.4, 0.8, 1.2)
        observation.dancerBodyWorld = SIMD3<Float>(0, 0.10, 0)
        observation.palmScreen = CGPoint(x: 200, y: 400)
        observation.dancerBodyScreen = CGPoint(x: 310, y: 450)
        for _ in 0..<30 {
            output = controller.tick(dt: 1.0 / 60.0, observation: observation, currentFeet: SIMD3<Float>(0, 0, 0)) { drop in
                SIMD3<Float>(drop.x, 0, drop.z)
            }
        }
        check("screen open palm within 130 pt perches dancer", output.state == .perched)

        return (passed, details)
    }
}
