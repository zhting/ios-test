import Foundation
import UIKit
import simd

enum FireworkStyle: Int, CaseIterable, Identifiable {
    case crimsonGold = 0
    case violetStar = 1
    case cyanBurst = 2

    var id: Int { rawValue }

    var chineseName: String {
        switch self {
        case .crimsonGold: return "赤焰金菊"
        case .violetStar: return "紫韵星环"
        case .cyanBurst: return "碧空银柳"
        }
    }

    var primaryColor: UIColor {
        switch self {
        case .crimsonGold: return UIColor(red: 0.96, green: 0.22, blue: 0.24, alpha: 1)
        case .violetStar: return UIColor(red: 0.62, green: 0.28, blue: 0.96, alpha: 1)
        case .cyanBurst: return UIColor(red: 0.14, green: 0.80, blue: 0.94, alpha: 1)
        }
    }

    var accentColor: UIColor {
        switch self {
        case .crimsonGold: return UIColor(red: 1.0, green: 0.86, blue: 0.28, alpha: 1)
        case .violetStar: return UIColor(red: 1.0, green: 0.72, blue: 0.98, alpha: 1)
        case .cyanBurst: return UIColor(red: 0.98, green: 0.92, blue: 0.42, alpha: 1)
        }
    }

    var burstPalette: [UIColor] {
        switch self {
        case .crimsonGold:
            return [
                UIColor(red: 1.0, green: 0.24, blue: 0.24, alpha: 1),
                UIColor(red: 1.0, green: 0.78, blue: 0.26, alpha: 1),
                UIColor(red: 1.0, green: 0.96, blue: 0.86, alpha: 1)
            ]
        case .violetStar:
            return [
                UIColor(red: 0.76, green: 0.36, blue: 1.0, alpha: 1),
                UIColor(red: 0.98, green: 0.48, blue: 0.88, alpha: 1),
                UIColor(red: 0.98, green: 0.95, blue: 1.0, alpha: 1)
            ]
        case .cyanBurst:
            return [
                UIColor(red: 0.18, green: 0.92, blue: 1.0, alpha: 1),
                UIColor(red: 0.45, green: 1.0, blue: 0.78, alpha: 1),
                UIColor(red: 1.0, green: 0.95, blue: 0.62, alpha: 1)
            ]
        }
    }

    var burstShape: FireworkBurstShape {
        switch self {
        case .crimsonGold: return .chrysanthemum
        case .violetStar: return .doubleRing
        case .cyanBurst: return .willow
        }
    }
}

enum FireworkBurstShape {
    case chrysanthemum
    case doubleRing
    case willow
}

enum FireworkSlotPhase: Equatable {
    case emptyRing
    case ready
    case igniting(elapsed: Float)
    case launching(elapsed: Float)
    case cooldown(elapsed: Float)
}

enum FireworkBottleVisual: Int, CaseIterable {
    case clearTall = 0
    case amberShort = 1
    case greenMedium = 2

    var height: Float {
        switch self {
        case .clearTall: return 0.23
        case .amberShort: return 0.165
        case .greenMedium: return 0.195
        }
    }

    var bodyRadius: Float {
        switch self {
        case .clearTall: return 0.032
        case .amberShort: return 0.029
        case .greenMedium: return 0.031
        }
    }

    var tint: UIColor {
        switch self {
        case .clearTall: return UIColor(red: 0.86, green: 0.92, blue: 0.96, alpha: 1)
        case .amberShort: return UIColor(red: 0.36, green: 0.20, blue: 0.10, alpha: 1)
        case .greenMedium: return UIColor(red: 0.16, green: 0.38, blue: 0.20, alpha: 1)
        }
    }
}

/// Pure logic state for one bottle launcher slot (testable without ARKit).
struct FireworkSlotState {
    let id: Int
    var style: FireworkStyle
    var bottleMouthWorld: SIMD3<Float>
    var hasVirtualBottle: Bool
    var phase: FireworkSlotPhase = .emptyRing
    var rocketOffsetY: Float = 0
    var rocketVelocityY: Float = 0
    var launchDriftXZ = SIMD2<Float>.zero
    var rocketScale: Float = 1.0
    var fuseDuration: Float = 0.88
    var targetApexHeight: Float = 1.48

    mutating func loadRocket() -> Bool {
        guard case .emptyRing = phase else { return false }
        phase = .ready
        rocketOffsetY = 0
        rocketVelocityY = 0
        rocketScale = 0.2
        return true
    }

    mutating func ignite() -> Bool {
        guard case .ready = phase else { return false }
        phase = .igniting(elapsed: 0)
        return true
    }

    enum StepEvent: Equatable {
        case none
        case launched
        case exploded(worldPosition: SIMD3<Float>, style: FireworkStyle)
        case ringRestored
    }

    mutating func step(dt rawDt: Float) -> StepEvent {
        let dt = rawDt.isFinite ? min(max(rawDt, 0.001), 0.05) : 0.016
        switch phase {
        case .emptyRing:
            return .none

        case .ready:
            rocketScale = min(1.0, rocketScale + dt * 5.8)
            return .none

        case .igniting(let elapsed):
            rocketScale = 1.0
            let next = elapsed + dt
            if next >= fuseDuration {
                phase = .launching(elapsed: 0)
                rocketOffsetY = 0
                rocketVelocityY = 1.15
                let angle = Float(id) * 2.1 + 0.5
                launchDriftXZ = SIMD2<Float>(cos(angle) * 0.06, sin(angle) * 0.06)
                return .launched
            }
            phase = .igniting(elapsed: next)
            return .none

        case .launching(let elapsed):
            let next = elapsed + dt
            let accel: Float = next < 0.45 ? 3.2 : 0.6
            rocketVelocityY = min(rocketVelocityY + accel * dt, 2.85)
            rocketOffsetY += rocketVelocityY * dt
            if rocketOffsetY >= targetApexHeight || next >= 1.15 {
                let burstWorld = bottleMouthWorld + SIMD3<Float>(
                    launchDriftXZ.x * next,
                    rocketOffsetY + 0.14,
                    launchDriftXZ.y * next
                )
                phase = .cooldown(elapsed: 0)
                return .exploded(worldPosition: burstWorld, style: style)
            }
            phase = .launching(elapsed: next)
            return .none

        case .cooldown(let elapsed):
            let next = elapsed + dt
            if next >= 0.85 {
                phase = .emptyRing
                rocketOffsetY = 0
                rocketVelocityY = 0
                return .ringRestored
            }
            phase = .cooldown(elapsed: next)
            return .none
        }
    }

    var currentRocketWorldPosition: SIMD3<Float> {
        let elapsed: Float
        if case .launching(let t) = phase {
            elapsed = t
        } else {
            elapsed = 0
        }
        return bottleMouthWorld + SIMD3<Float>(
            launchDriftXZ.x * elapsed,
            rocketOffsetY,
            launchDriftXZ.y * elapsed
        )
    }

    /// World position of the side fuse target ring where flame / hand ignites the rocket.
    var fuseWorldPosition: SIMD3<Float> {
        bottleMouthWorld + SIMD3<Float>(0.054, 0.088, 0.012)
    }
}
