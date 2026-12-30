import CoreGraphics
import Foundation
import simd

enum DancerHandState: String {
    case roaming
    case carrying
    case perched
    case guiding
    case landing
}

enum HandHapticCue {
    case none
    case grab
    case release
}

struct HandInteractionObservation {
    var handDetected = false
    var gesture: HandGestureKind = .none
    var pinchHeld = false
    var pinchWorld: SIMD3<Float>?
    var palmWorld: SIMD3<Float>?
    var indexWorld: SIMD3<Float>?
    var pinchScreen: CGPoint?
    var palmScreen: CGPoint?
    var dancerBodyWorld = SIMD3<Float>(0, 0.10, 0)
    var dancerFeetWorld = SIMD3<Float>(0, 0, 0)
    var dancerBodyScreen: CGPoint?
    var pointTargetWorld: SIMD3<Float>?
}

struct HandInteractionOutput {
    var state: DancerHandState = .roaming
    var overridePose = false
    var feetWorld = SIMD3<Float>(0, 0, 0)
    var clip: DancerClipState = .idle
    var hint: String?
    var haptic: HandHapticCue = .none
    var showGuideRing = false
    var guideWorld: SIMD3<Float>?
    var shadowWorld = SIMD3<Float>(0, 0, 0)
    var shadowScale: Float = 1
    var arrivedAtGuide = false
}

/// Grab / carry / perch / point state machine. Kept independent of ARKit so the
/// smoke test can drive pinch hysteresis and drop transitions without a camera.
final class HandInteractionController {
    private(set) var state: DancerHandState = .roaming
    private var missingTime: Float = 0
    private var palmHoldTime: Float = 0
    private var landingTime: Float = 0
    private var landingFrom = SIMD3<Float>.zero
    private var landingTo = SIMD3<Float>.zero
    private var carriedFeet = SIMD3<Float>.zero
    private var lastPinch = SIMD3<Float>.zero
    private var lastPalm = SIMD3<Float>.zero
    private var guideTarget = SIMD3<Float>.zero
    private var surfaceY: Float = 0
    private let grace: Float = 0.22
    private let palmHoldRequired: Float = 0.45
    private let landingDuration: Float = 0.25

    func reset() {
        state = .roaming
        missingTime = 0
        palmHoldTime = 0
        landingTime = 0
        carriedFeet = .zero
        lastPinch = .zero
        lastPalm = .zero
        guideTarget = .zero
        surfaceY = 0
    }

    func tick(
        dt: Float,
        observation: HandInteractionObservation,
        currentFeet: SIMD3<Float>,
        landingResolver: (SIMD3<Float>) -> SIMD3<Float>
    ) -> HandInteractionOutput {
        var output = HandInteractionOutput()
        output.feetWorld = currentFeet
        output.shadowWorld = SIMD3<Float>(currentFeet.x, surfaceY, currentFeet.z)
        output.clip = .idle

        let handPresent = observation.handDetected
        if handPresent {
            missingTime = 0
        } else {
            missingTime += dt
        }
        let handAvailable = handPresent || missingTime < grace

        switch state {
        case .roaming:
            output = tickRoaming(
                dt: dt,
                observation: observation,
                currentFeet: currentFeet,
                handAvailable: handAvailable,
                landingResolver: landingResolver
            )
        case .carrying:
            output = tickCarrying(
                observation: observation,
                handAvailable: handAvailable,
                landingResolver: landingResolver
            )
        case .perched:
            output = tickPerched(
                observation: observation,
                handAvailable: handAvailable,
                landingResolver: landingResolver
            )
        case .guiding:
            output = tickGuiding(
                observation: observation,
                currentFeet: currentFeet,
                handAvailable: handAvailable,
                landingResolver: landingResolver
            )
        case .landing:
            output = tickLanding(dt: dt, currentFeet: currentFeet)
        }

        output.state = state
        output.shadowWorld = SIMD3<Float>(output.feetWorld.x, surfaceY, output.feetWorld.z)
        let altitude = max(output.feetWorld.y - surfaceY, 0)
        output.shadowScale = max(0.38, 1 - altitude * 2.4)
        return output
    }

    private func tickRoaming(
        dt: Float,
        observation: HandInteractionObservation,
        currentFeet: SIMD3<Float>,
        handAvailable: Bool,
        landingResolver: (SIMD3<Float>) -> SIMD3<Float>
    ) -> HandInteractionOutput {
        var output = HandInteractionOutput()
        output.feetWorld = currentFeet
        surfaceY = currentFeet.y

        if handAvailable, observation.pinchHeld, canGrab(observation) {
            state = .carrying
            lastPinch = observation.pinchWorld ?? observation.dancerBodyWorld
            carriedFeet = currentFeet
            output.overridePose = true
            output.clip = .idle
            output.hint = "已捏起舞姬 · 松手放下"
            output.haptic = .grab
            output.feetWorld = carryFeet(from: lastPinch, previous: currentFeet, previousPinch: lastPinch)
            return output
        }

        if handAvailable, observation.gesture == .openPalm, nearDancer(observation, palm: true) {
            palmHoldTime += dt
            if palmHoldTime >= palmHoldRequired {
                state = .perched
                lastPalm = observation.palmWorld ?? observation.dancerFeetWorld
                output.overridePose = true
                output.clip = .dance
                output.hint = "掌心托举中"
                output.feetWorld = lastPalm
                return output
            }
        } else {
            palmHoldTime = 0
        }

        if handAvailable, observation.gesture == .point, let target = observation.pointTargetWorld {
            state = .guiding
            guideTarget = target
            output.overridePose = false
            output.showGuideRing = true
            output.guideWorld = target
            output.hint = "前往指引位置"
            return output
        }

        return output
    }

    private func tickCarrying(
        observation: HandInteractionObservation,
        handAvailable: Bool,
        landingResolver: (SIMD3<Float>) -> SIMD3<Float>
    ) -> HandInteractionOutput {
        var output = HandInteractionOutput()
        output.overridePose = true
        output.clip = .idle
        output.hint = "已捏起舞姬 · 松手放下"

        let previousPinch = lastPinch
        if let pinch = observation.pinchWorld {
            lastPinch = pinch
        }
        carriedFeet = carryFeet(from: lastPinch, previous: carriedFeet, previousPinch: previousPinch)
        output.feetWorld = carriedFeet

        let released = !observation.pinchHeld && (observation.handDetected || missingTime >= grace)
        let lost = !handAvailable
        if released || lost {
            let landing = landingResolver(carriedFeet)
            beginLanding(from: carriedFeet, to: landing)
            output.haptic = .release
            output.hint = nil
            output.feetWorld = carriedFeet
        }
        return output
    }

    private func tickPerched(
        observation: HandInteractionObservation,
        handAvailable: Bool,
        landingResolver: (SIMD3<Float>) -> SIMD3<Float>
    ) -> HandInteractionOutput {
        var output = HandInteractionOutput()
        output.overridePose = true
        output.clip = .dance
        output.hint = "掌心托举中"

        if let palm = observation.palmWorld {
            lastPalm = simd_mix(lastPalm, palm, SIMD3<Float>(repeating: 0.35))
        }
        output.feetWorld = lastPalm

        let pulledAway: Bool
        if let palm = observation.palmWorld {
            pulledAway = simd_length(palm - observation.dancerBodyWorld) > 0.28 && observation.gesture != .openPalm
        } else {
            pulledAway = false
        }
        let palmGone = observation.gesture != .openPalm && observation.handDetected
        if !handAvailable || palmGone || pulledAway {
            let landing = landingResolver(lastPalm)
            beginLanding(from: lastPalm, to: landing)
            output.haptic = .release
            output.hint = nil
        }
        return output
    }

    private func tickGuiding(
        observation: HandInteractionObservation,
        currentFeet: SIMD3<Float>,
        handAvailable: Bool,
        landingResolver: (SIMD3<Float>) -> SIMD3<Float>
    ) -> HandInteractionOutput {
        var output = HandInteractionOutput()
        output.feetWorld = currentFeet
        output.showGuideRing = true
        output.guideWorld = guideTarget
        output.hint = "前往指引位置"

        if handAvailable, observation.pinchHeld, canGrab(observation) {
            state = .carrying
            lastPinch = observation.pinchWorld ?? observation.dancerBodyWorld
            carriedFeet = currentFeet
            output.overridePose = true
            output.clip = .idle
            output.showGuideRing = false
            output.hint = "已捏起舞姬 · 松手放下"
            output.haptic = .grab
            return output
        }

        if let target = observation.pointTargetWorld, observation.gesture == .point {
            guideTarget = simd_mix(guideTarget, target, SIMD3<Float>(repeating: 0.28))
            output.guideWorld = guideTarget
        }

        let remaining = simd_length(SIMD3<Float>(guideTarget.x - currentFeet.x, 0, guideTarget.z - currentFeet.z))
        if remaining < 0.028 {
            state = .roaming
            output.showGuideRing = false
            output.hint = nil
            output.arrivedAtGuide = true
            return output
        }

        if observation.gesture != .point && missingTime >= grace && remaining > 0.04 {
            // Keep walking to the last pointed spot even if the finger lowers.
        }
        _ = landingResolver
        return output
    }

    private func tickLanding(dt: Float, currentFeet: SIMD3<Float>) -> HandInteractionOutput {
        var output = HandInteractionOutput()
        output.overridePose = true
        output.clip = .idle
        landingTime += dt
        let t = min(max(landingTime / landingDuration, 0), 1)
        let eased = t * t * (3 - 2 * t)
        output.feetWorld = simd_mix(landingFrom, landingTo, SIMD3<Float>(repeating: eased))
        if t >= 1 {
            state = .roaming
            surfaceY = landingTo.y
            output.overridePose = false
            output.feetWorld = landingTo
            output.clip = .dance
        }
        _ = currentFeet
        return output
    }

    private func beginLanding(from: SIMD3<Float>, to: SIMD3<Float>) {
        state = .landing
        landingTime = 0
        landingFrom = from
        landingTo = to
        surfaceY = to.y
    }

    private func carryFeet(from pinch: SIMD3<Float>, previous: SIMD3<Float>, previousPinch: SIMD3<Float>) -> SIMD3<Float> {
        let velocity = pinch - previousPinch
        let sway = SIMD3<Float>(velocity.x, 0, velocity.z) * 0.18
        var target = pinch + sway
        target.y = pinch.y - 0.08
        if simd_length(previous) < 0.0001 {
            return target
        }
        return simd_mix(previous, target, SIMD3<Float>(repeating: 0.42))
    }

    private func canGrab(_ observation: HandInteractionObservation) -> Bool {
        if let pinch = observation.pinchWorld {
            let body = observation.dancerBodyWorld
            if simd_length(pinch - body) <= 0.16 {
                return true
            }
        }
        if let pinchScreen = observation.pinchScreen, let bodyScreen = observation.dancerBodyScreen {
            let dx = Float(pinchScreen.x - bodyScreen.x)
            let dy = Float(pinchScreen.y - bodyScreen.y)
            if hypot(dx, dy) <= 120 {
                return true
            }
        }
        return false
    }

    private func nearDancer(_ observation: HandInteractionObservation, palm: Bool) -> Bool {
        if palm, let palmWorld = observation.palmWorld {
            if simd_length(palmWorld - observation.dancerBodyWorld) <= 0.18 {
                return true
            }
        }
        if palm, let palmScreen = observation.palmScreen, let bodyScreen = observation.dancerBodyScreen {
            let dx = Float(palmScreen.x - bodyScreen.x)
            let dy = Float(palmScreen.y - bodyScreen.y)
            if hypot(dx, dy) <= 130 {
                return true
            }
        }
        return false
    }
}
