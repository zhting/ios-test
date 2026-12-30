import CoreGraphics
import Foundation

enum SlapSwipeDirection: String {
    case leftToRight
    case rightToLeft
}

enum SlapForceTier: String {
    case light
    case medium
    case heavy

    var hudName: String {
        switch self {
        case .light: return "轻拍"
        case .medium: return "清脆一巴掌"
        case .heavy: return "暴击！"
        }
    }
}

enum SlapCheek {
    case viewerLeft
    case viewerRight
}

struct SlapEvent {
    var direction: SlapSwipeDirection
    var force: SlapForceTier
    var cheek: SlapCheek
    var speed: Float
    var speedFactor: Float
}

/// Detects moderate horizontal swipes through a generous face hit box.
struct SlapSwipeDetector {
    var cooldown: Float = 0.30
    var lightSpeed: Float = 0.35
    var mediumSpeed: Float = 1.20
    var heavySpeed: Float = 2.50

    private var lastPoint: CGPoint?
    private var lastTime: TimeInterval?
    private var lastMovingRight: Bool?
    private var cooldownLeft: Float = 0
    private var armed = true

    mutating func reset() {
        lastPoint = nil
        lastTime = nil
        lastMovingRight = nil
        cooldownLeft = 0
        armed = true
    }

    mutating func tickCooldown(dt: Float) {
        cooldownLeft = max(0, cooldownLeft - dt)
    }

    var isCoolingDown: Bool { cooldownLeft > 0 }

    mutating func beginCooldown() {
        cooldownLeft = cooldown
    }

    mutating func updateHand(
        palm: CGPoint?,
        viewport: CGSize,
        faceBox: CGRect,
        time: TimeInterval
    ) -> SlapEvent? {
        defer {
            lastPoint = palm
            lastTime = palm == nil ? nil : time
        }
        guard let palm else {
            lastPoint = nil
            lastTime = nil
            lastMovingRight = nil
            armed = true
            return nil
        }
        let zone = Self.generousFaceZone(faceBox: faceBox)
        if !zone.contains(palm) {
            armed = true
        }
        guard let lastPoint, let lastTime else { return nil }
        let dt = Float(max(time - lastTime, 0.001))
        let vx = Float((palm.x - lastPoint.x) / max(viewport.width, 1)) / dt
        let vy = Float((palm.y - lastPoint.y) / max(viewport.height, 1)) / dt
        let movingRight = vx >= 0
        if let lastMovingRight, lastMovingRight != movingRight, abs(vx) >= lightSpeed {
            armed = true
        }
        lastMovingRight = movingRight
        if abs(vx) < lightSpeed * 0.55 {
            armed = true
        }
        guard cooldownLeft <= 0, armed else { return nil }
        let entered = zone.contains(palm) || segmentHits(lastPoint, palm, zone)
        guard entered else { return nil }
        let event = classify(vx: vx, vy: vy)
        if event != nil {
            armed = false
        }
        return event
    }

    static func generousFaceZone(faceBox: CGRect) -> CGRect {
        CGRect(x: faceBox.midX - 150, y: faceBox.midY - 130, width: 300, height: 260)
    }

    static func cheekContactZone(faceBox: CGRect, movingRight: Bool) -> CGRect {
        _ = movingRight
        return generousFaceZone(faceBox: faceBox)
    }

    mutating func screenSwipe(dx: CGFloat, dy: CGFloat, speed: Float, hitFace: Bool) -> SlapEvent? {
        guard cooldownLeft <= 0, hitFace else { return nil }
        let vx: Float = dx >= 0 ? max(speed, lightSpeed) : -max(speed, lightSpeed)
        let vy = Float(dy) * 0.15
        return classify(vx: vx, vy: vy)
    }

    static func force(for speed: Float, light: Float = 0.35, medium: Float = 1.20, heavy: Float = 2.50) -> SlapForceTier? {
        let magnitude = abs(speed)
        if magnitude >= heavy { return .heavy }
        if magnitude >= medium { return .medium }
        if magnitude >= light { return .light }
        return nil
    }

    /// Continuous 0.25...1.0 factor from the measured swipe speed.
    /// A slow light tap sits near 0.25; a very fast slap reaches 1.0.
    static func speedFactor(for speed: Float) -> Float {
        let magnitude = abs(speed)
        let t = (magnitude - 0.55) / (3.40 - 0.55)
        return min(max(0.25 + t * 0.75, 0.25), 1.0)
    }

    private mutating func classify(vx: Float, vy: Float) -> SlapEvent? {
        guard abs(vx) > abs(vy) * 1.12 else { return nil }
        guard let force = Self.force(for: vx, light: lightSpeed, medium: mediumSpeed, heavy: heavySpeed) else {
            return nil
        }
        cooldownLeft = cooldown
        let factor = Self.speedFactor(for: vx)
        if vx > 0 {
            return SlapEvent(direction: .leftToRight, force: force, cheek: .viewerLeft, speed: vx, speedFactor: factor)
        }
        return SlapEvent(direction: .rightToLeft, force: force, cheek: .viewerRight, speed: vx, speedFactor: factor)
    }

    private func segmentHits(_ a: CGPoint, _ b: CGPoint, _ rect: CGRect) -> Bool {
        if rect.contains(a) || rect.contains(b) { return true }
        let samples = 6
        for i in 1..<samples {
            let t = CGFloat(i) / CGFloat(samples)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            if rect.contains(p) { return true }
        }
        return false
    }
}

struct SlapHeadSpring {
    var yaw: Float = 0
    var pitch: Float = 0
    var roll: Float = 0
    var yawVel: Float = 0
    var pitchVel: Float = 0
    var rollVel: Float = 0
    var stiffness: Float = 38
    var damping: Float = 6.4
    private(set) var targetYaw: Float = 0
    private(set) var targetRoll: Float = 0
    private(set) var targetPitch: Float = 0

    mutating func reset() {
        yaw = 0
        pitch = 0
        roll = 0
        yawVel = 0
        pitchVel = 0
        rollVel = 0
        targetYaw = 0
        targetRoll = 0
        targetPitch = 0
    }

    mutating func impulse(for event: SlapEvent) {
        let factor = min(max(event.speedFactor, 0.25), 1)
        // +Y yaw rotates the nose from +Z toward +X. A left-to-right slap
        // carries the face toward the viewer's right, so yaw is positive.
        let yawSign: Float = event.speed >= 0 ? 1 : -1
        targetYaw = yawSign * Self.radians(Self.lerpAnchors(factor, light: 21.5, medium: 48.5, heavy: 73))
        // Negative Z roll tilts the crown toward +X.
        targetRoll = -yawSign * Self.radians(Self.lerpAnchors(factor, light: 6, medium: 14, heavy: 22))
        // Negative X pitch lifts the chin.
        targetPitch = -Self.radians(Self.lerpAnchors(factor, light: 4, medium: 7.5, heavy: 12))
        let yawKick = abs(targetYaw) * 13.05
        // Replace velocity so a new opposite slap immediately reverses the whip.
        yawVel = (targetYaw >= 0 ? 1 : -1) * yawKick
        rollVel += (targetRoll >= 0 ? 1 : -1) * abs(targetRoll) * 13.2
        pitchVel += (targetPitch >= 0 ? 1 : -1) * abs(targetPitch) * 12.4
    }

    static func lerpAnchors(_ factor: Float, light: Float, medium: Float, heavy: Float) -> Float {
        let f = min(max(factor, 0.25), 1)
        if f <= 0.60 {
            let t = (f - 0.25) / 0.35
            return light + (medium - light) * t
        }
        let t = (f - 0.60) / 0.40
        return medium + (heavy - medium) * t
    }

    private static func radians(_ degrees: Float) -> Float {
        degrees * .pi / 180
    }

    mutating func tick(dt: Float) {
        yawVel += (-stiffness * yaw - damping * yawVel) * dt
        pitchVel += (-stiffness * pitch - damping * pitchVel) * dt
        rollVel += (-stiffness * 0.85 * roll - damping * rollVel) * dt
        yaw += yawVel * dt
        pitch += pitchVel * dt
        roll += rollVel * dt
        // Leave room above the 78° heavy whip so the peak is not clipped.
        yaw = min(max(yaw, -1.48), 1.48)
        pitch = min(max(pitch, -0.42), 0.42)
        roll = min(max(roll, -0.62), 0.62)
    }
}
