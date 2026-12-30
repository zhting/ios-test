import CoreGraphics
import Foundation
import simd

enum HoloTab: Int, CaseIterable, Identifiable {
    case watch = 0
    case motion = 1
    case scan = 2

    var id: Int { rawValue }

    var indexLabel: String {
        switch self {
        case .watch: return "01"
        case .motion: return "02"
        case .scan: return "03"
        }
    }

    var title: String {
        switch self {
        case .watch: return "WATCH"
        case .motion: return "MOTION"
        case .scan: return "SCAN"
        }
    }

    var chineseTitle: String {
        switch self {
        case .watch: return "全息视界"
        case .motion: return "姿态遥测"
        case .scan: return "手部点云"
        }
    }

    func next() -> HoloTab {
        HoloTab(rawValue: (rawValue + 1) % HoloTab.allCases.count) ?? .watch
    }
}

enum HoloChannelVisualKind: String, CaseIterable {
    case circuit
    case depths
    case stadium
    case summit
    case concert
    case orbit
}

struct HoloVideoChannel: Identifiable, Equatable {
    let id: Int
    let title: String
    let category: String
    let subtitle: String
    let badge: String
    let isLive: Bool
    let tagText: String
    let viewersText: String
    let durationText: String
    let visual: HoloChannelVisualKind

    static let catalog: [HoloVideoChannel] = [
        HoloVideoChannel(
            id: 0,
            title: "NIGHT CIRCUIT",
            category: "MOTORSPORT",
            subtitle: "128.2K WATCHING",
            badge: "LIVE",
            isLive: true,
            tagText: "PPV $9.99",
            viewersText: "128.2K",
            durationText: "LIVE",
            visual: .circuit
        ),
        HoloVideoChannel(
            id: 1,
            title: "BLUE DEPTHS",
            category: "DOCUMENTARY",
            subtitle: "1h 42m / 4K",
            badge: "PREVIEW",
            isLive: false,
            tagText: "RENT $3.99",
            viewersText: "84.6K",
            durationText: "01:42",
            visual: .depths
        ),
        HoloVideoChannel(
            id: 2,
            title: "CITY FINAL",
            category: "FOOTBALL",
            subtitle: "414.5K WATCHING",
            badge: "LIVE",
            isLive: true,
            tagText: "PPV $14.99",
            viewersText: "414.5K",
            durationText: "LIVE",
            visual: .stadium
        ),
        HoloVideoChannel(
            id: 3,
            title: "SUMMIT LINE",
            category: "ADVENTURE",
            subtitle: "1h 18m / 4K",
            badge: "PREVIEW",
            isLive: false,
            tagText: "RENT $4.99",
            viewersText: "62.1K",
            durationText: "01:18",
            visual: .summit
        ),
        HoloVideoChannel(
            id: 4,
            title: "MAINSTAGE",
            category: "CONCERT",
            subtitle: "89.3K WATCHING",
            badge: "LIVE",
            isLive: true,
            tagText: "PPV $12.99",
            viewersText: "89.3K",
            durationText: "LIVE",
            visual: .concert
        ),
        HoloVideoChannel(
            id: 5,
            title: "DEEP ORBIT",
            category: "SPACE",
            subtitle: "LIVE FEED / 4K",
            badge: "LIVE",
            isLive: true,
            tagText: "FREE",
            viewersText: "205.8K",
            durationText: "LIVE",
            visual: .orbit
        )
    ]
}

enum HoloHandPoseKind: String, Equatable {
    case none
    case openPalm
    case victory
    case pinch
    case fist
    case point
    case other

    var chineseLabel: String {
        switch self {
        case .none: return "未检测到手"
        case .openPalm: return "张掌 · 展开投影"
        case .victory: return "比耶 · 切换标签"
        case .pinch: return "捏合 · 空间投屏"
        case .fist: return "握拳 · 收起投影"
        case .point: return "指向 · 浏览操控"
        case .other: return "已追踪"
        }
    }
}

enum HoloGestureCommand: Equatable {
    case deploy
    case retract
    case nextChannel
    case previousChannel
    case cycleTab
    case castCurrent
}

struct HoloMotionTelemetry: Equatable {
    var tiltDeg: Float = 0
    var rollDeg: Float = 0
    var turnDeg: Float = 0
    var angularSpeedDegPerSec: Float = 0
    var levelScore: Float = 98.0
    var waveHistory: [Float] = Array(repeating: 0.15, count: 36)
}

struct HoloRenderSnapshot {
    var tab: HoloTab
    var selectedChannelIndex: Int
    var castedChannelIndex: Int?
    var deployProgress: Float
    var tabTransitionFlash: Float
    var castPulse: Float
    var elapsedTime: Float
    var frameNumber: Int
    var tracked: Bool
    var pinnedInSpace: Bool
    var activePose: HoloHandPoseKind
    var telemetry: HoloMotionTelemetry
    var scanPointsCount: Int
    var scanSweepProgress: Float
    var liveJoints: HandJoints2D?
    var attachOnLeftEdge: Bool
}

enum HoloHandPoseClassifier {
    static func classify(_ joints: HandJoints2D, pinchEngaged: Bool) -> HoloHandPoseKind {
        if pinchEngaged || joints.pinchRatio < 0.35 {
            // Distinguish pinch from a tight fist by checking middle/ring/little extension or thumb-index proximity
            if isFist(joints) {
                return .fist
            }
            return .pinch
        }
        if isFist(joints) {
            return .fist
        }
        if isVictory(joints) {
            return .victory
        }
        if HandGestureClassifier.isPointing(joints) {
            return .point
        }
        if HandGestureClassifier.isOpenPalm(joints) {
            return .openPalm
        }
        return .other
    }

    static func isVictory(_ joints: HandJoints2D) -> Bool {
        guard joints.pinchRatio >= 0.36 else { return false }
        let indexExt = HandGestureClassifier.isExtended(tip: joints.indexTip, joint: joints.indexMCP, wrist: joints.wrist)
        let middleExt = HandGestureClassifier.isExtended(tip: joints.middleTip, joint: joints.middleMCP, wrist: joints.wrist)
        let ringCurled = HandGestureClassifier.isCurled(tip: joints.ringTip, joint: joints.ringMCP, wrist: joints.wrist)
        let littleCurled = HandGestureClassifier.isCurled(tip: joints.littleTip, joint: joints.littleMCP, wrist: joints.wrist)
        let spread = simd_length(joints.indexTip - joints.middleTip) > joints.handSize * 0.24
        return indexExt && middleExt && ringCurled && littleCurled && spread
    }

    static func isFist(_ joints: HandJoints2D) -> Bool {
        let indexCurled = HandGestureClassifier.isCurled(tip: joints.indexTip, joint: joints.indexMCP, wrist: joints.wrist)
        let middleCurled = HandGestureClassifier.isCurled(tip: joints.middleTip, joint: joints.middleMCP, wrist: joints.wrist)
        let ringCurled = HandGestureClassifier.isCurled(tip: joints.ringTip, joint: joints.ringMCP, wrist: joints.wrist)
        let littleCurled = HandGestureClassifier.isCurled(tip: joints.littleTip, joint: joints.littleMCP, wrist: joints.wrist)
        return indexCurled && middleCurled && ringCurled && littleCurled
    }

    /// Estimates palm roll, tilt, and turn angles (in degrees) from 2D Vision landmarks
    /// and optional 3D camera-space hand vectors so the holographic screen tilts with the hand.
    static func estimateAngles(
        joints: HandJoints2D,
        palmWorld: SIMD3<Float>?,
        indexWorld: SIMD3<Float>?,
        thumbWorld: SIMD3<Float>?
    ) -> (tilt: Float, roll: Float, turn: Float) {
        // Vision coordinates are bottom-left origin; upright hand has middleMCP above wrist.
        let upVec = joints.middleMCP - joints.wrist
        let upLen = max(simd_length(upVec), 0.0001)
        let rollRad = atan2(upVec.x, upVec.y)
        let rollDeg = clamp(-rollRad * 180 / .pi, min: -68, max: 68)

        let widthVec = joints.littleMCP - joints.indexMCP
        let palmWidth = simd_length(widthVec)
        let aspect = palmWidth / upLen
        // Foreshortening of palm width gives a smooth yaw/turn proxy even without 3D world joints.
        let thumbSide: Float = joints.thumbTip.x < joints.littleMCP.x ? 1 : -1
        var turnDeg = clamp((0.62 - aspect) * 95 * thumbSide, min: -55, max: 55)

        var tiltDeg: Float = clamp((0.26 - upLen) * 140, min: -48, max: 48)
        if let palmWorld, let indexWorld, let thumbWorld {
            let forward = indexWorld - palmWorld
            let across = thumbWorld - palmWorld
            let fLen = simd_length(forward)
            if fLen > 0.015 {
                let fNorm = forward / fLen
                tiltDeg = clamp(asin(clamp(fNorm.z, min: -0.95, max: 0.95)) * 180 / .pi, min: -52, max: 52)
            }
            let aLen = simd_length(across)
            if aLen > 0.015 {
                let aNorm = across / aLen
                let worldTurn = clamp(asin(clamp(aNorm.z, min: -0.95, max: 0.95)) * 180 / .pi, min: -58, max: 58)
                turnDeg = turnDeg * 0.35 + worldTurn * 0.65
            }
        }
        return (tiltDeg, rollDeg, turnDeg)
    }

    static func victoryPose() -> HandJoints2D {
        HandJoints2D(
            wrist: SIMD2<Float>(0.50, 0.18),
            thumbTip: SIMD2<Float>(0.42, 0.31),
            thumbMP: SIMD2<Float>(0.44, 0.26),
            indexTip: SIMD2<Float>(0.44, 0.56),
            indexMCP: SIMD2<Float>(0.46, 0.35),
            middleTip: SIMD2<Float>(0.55, 0.57),
            middleMCP: SIMD2<Float>(0.51, 0.35),
            ringTip: SIMD2<Float>(0.55, 0.29),
            ringMCP: SIMD2<Float>(0.55, 0.34),
            littleTip: SIMD2<Float>(0.58, 0.27),
            littleMCP: SIMD2<Float>(0.59, 0.32)
        )
    }

    static func fistPose() -> HandJoints2D {
        HandJoints2D(
            wrist: SIMD2<Float>(0.50, 0.18),
            thumbTip: SIMD2<Float>(0.46, 0.31),
            thumbMP: SIMD2<Float>(0.44, 0.26),
            indexTip: SIMD2<Float>(0.47, 0.31),
            indexMCP: SIMD2<Float>(0.46, 0.34),
            middleTip: SIMD2<Float>(0.50, 0.31),
            middleMCP: SIMD2<Float>(0.50, 0.35),
            ringTip: SIMD2<Float>(0.54, 0.30),
            ringMCP: SIMD2<Float>(0.54, 0.34),
            littleTip: SIMD2<Float>(0.57, 0.29),
            littleMCP: SIMD2<Float>(0.58, 0.32)
        )
    }

    private static func clamp(_ v: Float, min lo: Float, max hi: Float) -> Float {
        Swift.min(Swift.max(v, lo), hi)
    }
}

/// Stateful gesture recognizer translating Vision hand poses and palm sweeps into
/// holographic remote commands (deploy, retract, swipe channel, cycle tab, cast).
struct HoloGestureEngine {
    private(set) var deployed = false
    private(set) var currentPose: HoloHandPoseKind = .none
    private(set) var telemetry = HoloMotionTelemetry()

    private var victoryHold: Float = 0
    private var fistHold: Float = 0
    private var openHold: Float = 0
    private var pinchLatched = false
    private var victoryLatched = false
    private var missingClock: Float = 0

    private var tabCooldown: Float = 0
    private var swipeCooldown: Float = 0
    private var castCooldown: Float = 0

    private var swipeOriginX: Float?
    private var swipeOriginTime: Float = 0
    private var clock: Float = 0

    private var smoothTilt: Float = 0
    private var smoothRoll: Float = 0
    private var smoothTurn: Float = 0
    private var prevTilt: Float = 0
    private var prevRoll: Float = 0
    private var prevTurn: Float = 0
    private var waveClock: Float = 0

    mutating func reset() {
        deployed = false
        currentPose = .none
        telemetry = HoloMotionTelemetry()
        victoryHold = 0
        fistHold = 0
        openHold = 0
        pinchLatched = false
        victoryLatched = false
        missingClock = 0
        tabCooldown = 0
        swipeCooldown = 0
        castCooldown = 0
        swipeOriginX = nil
        swipeOriginTime = 0
        clock = 0
        smoothTilt = 0
        smoothRoll = 0
        smoothTurn = 0
        prevTilt = 0
        prevRoll = 0
        prevTurn = 0
        waveClock = 0
    }

    mutating func forceDeployed(_ on: Bool) {
        deployed = on
        missingClock = 0
        fistHold = 0
        openHold = 0
    }

    mutating func update(
        sample: TrackedHandSample,
        viewport: CGSize,
        dt rawDt: Float,
        pinnedInSpace: Bool
    ) -> [HoloGestureCommand] {
        let dt = rawDt.isFinite ? min(max(rawDt, 0.001), 0.08) : 0.016
        clock += dt
        tabCooldown = max(0, tabCooldown - dt)
        swipeCooldown = max(0, swipeCooldown - dt)
        castCooldown = max(0, castCooldown - dt)

        var commands: [HoloGestureCommand] = []

        guard sample.detected, let joints = sample.joints2D else {
            currentPose = .none
            victoryHold = 0
            fistHold = 0
            openHold = 0
            pinchLatched = false
            victoryLatched = false
            swipeOriginX = nil
            missingClock += dt
            if deployed && !pinnedInSpace && missingClock >= 0.85 {
                deployed = false
                commands.append(.retract)
            }
            decayTelemetry(dt: dt)
            return commands
        }

        missingClock = 0
        let pose = HoloHandPoseClassifier.classify(joints, pinchEngaged: sample.pinchHeld)
        currentPose = pose

        updateTelemetry(joints: joints, sample: sample, dt: dt)

        // 1. Deploy when hand opens or appears steadily
        if !deployed {
            if pose == .openPalm || pose == .point || pose == .victory {
                openHold += dt
                if openHold >= 0.14 {
                    deployed = true
                    openHold = 0
                    commands.append(.deploy)
                }
            } else {
                openHold = max(0, openHold - dt * 1.5)
            }
        } else {
            // 2. Retract when fist is held steadily
            if pose == .fist {
                fistHold += dt
                if fistHold >= 0.36 {
                    deployed = false
                    fistHold = 0
                    commands.append(.retract)
                    return commands
                }
            } else {
                fistHold = max(0, fistHold - dt * 2.0)
            }

            // 3. Cycle tabs with Victory (two fingers) hold
            if pose == .victory {
                victoryHold += dt
                if !victoryLatched, victoryHold >= 0.24, tabCooldown <= 0 {
                    victoryLatched = true
                    tabCooldown = 0.72
                    commands.append(.cycleTab)
                }
            } else {
                victoryHold = 0
                victoryLatched = false
            }

            // 4. Pinch to Cast
            if pose == .pinch {
                if !pinchLatched, castCooldown <= 0 {
                    pinchLatched = true
                    castCooldown = 0.85
                    commands.append(.castCurrent)
                }
            } else {
                pinchLatched = false
            }

            // 5. Horizontal swipe detection to browse channels
            if (pose == .openPalm || pose == .point || pose == .other),
               let palmPt = sample.palmScreen ?? sample.cursorScreen,
               viewport.width > 1 {
                let normX = Float(palmPt.x / viewport.width)
                if let originX = swipeOriginX {
                    let dx = normX - originX
                    let elapsed = max(clock - swipeOriginTime, 0.001)
                    let vx = dx / elapsed
                    if swipeCooldown <= 0, abs(dx) >= 0.13, abs(vx) >= 0.55 {
                        commands.append(dx > 0 ? .nextChannel : .previousChannel)
                        swipeCooldown = 0.52
                        swipeOriginX = normX
                        swipeOriginTime = clock
                    } else if elapsed > 0.36 {
                        swipeOriginX = normX
                        swipeOriginTime = clock
                    }
                } else {
                    swipeOriginX = normX
                    swipeOriginTime = clock
                }
            } else {
                swipeOriginX = nil
            }
        }

        return commands
    }

    private mutating func updateTelemetry(joints: HandJoints2D, sample: TrackedHandSample, dt: Float) {
        let angles = HoloHandPoseClassifier.estimateAngles(
            joints: joints,
            palmWorld: sample.palmWorld,
            indexWorld: sample.indexWorld,
            thumbWorld: sample.thumbWorld
        )
        let alpha = min(1, dt * 11)
        smoothTilt += (angles.tilt - smoothTilt) * alpha
        smoothRoll += (angles.roll - smoothRoll) * alpha
        smoothTurn += (angles.turn - smoothTurn) * alpha

        let dTilt = (smoothTilt - prevTilt) / dt
        let dRoll = (smoothRoll - prevRoll) / dt
        let dTurn = (smoothTurn - prevTurn) / dt
        prevTilt = smoothTilt
        prevRoll = smoothRoll
        prevTurn = smoothTurn

        let speed = min(sqrt(dTilt * dTilt + dRoll * dRoll + dTurn * dTurn), 360)
        telemetry.tiltDeg = smoothTilt
        telemetry.rollDeg = smoothRoll
        telemetry.turnDeg = smoothTurn
        telemetry.angularSpeedDegPerSec += (speed - telemetry.angularSpeedDegPerSec) * min(1, dt * 8)

        let tiltPenalty = (abs(smoothTilt) + abs(smoothRoll)) * 0.65
        telemetry.levelScore = max(12.0, min(99.9, 99.6 - tiltPenalty))

        waveClock += dt
        if waveClock >= 0.045 {
            waveClock = 0
            let normalized = min(max(telemetry.angularSpeedDegPerSec / 180.0, 0.06), 1.0)
            telemetry.waveHistory.removeFirst()
            telemetry.waveHistory.append(normalized)
        }
    }

    private mutating func decayTelemetry(dt: Float) {
        let factor = max(0, 1 - dt * 3.5)
        telemetry.angularSpeedDegPerSec *= factor
        waveClock += dt
        if waveClock >= 0.06 {
            waveClock = 0
            telemetry.waveHistory.removeFirst()
            telemetry.waveHistory.append(0.08)
        }
    }
}
