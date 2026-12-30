import Foundation
import simd

enum DancerPlayMode: String {
    case auto
    case dance
    case walk

    var hudTitle: String {
        switch self {
        case .auto: return "自动"
        case .dance: return "独舞"
        case .walk: return "漫步"
        }
    }

    func next() -> DancerPlayMode {
        switch self {
        case .auto: return .dance
        case .dance: return .walk
        case .walk: return .auto
        }
    }
}

enum DancerClipState {
    case idle
    case walk
    case dance
}

/// Tabletop walk / dance director. Positions stay in the locked plane's local XZ.
struct HanfuDirector {
    var mode: DancerPlayMode = .auto
    var clip: DancerClipState = .idle
    var position = SIMD3<Float>(0, 0, 0)
    var facing = SIMD3<Float>(0, 0, 1)
    var phaseTime: Float = 0
    var phaseDuration: Float = 3
    var dancing = false
    var path: [SIMD3<Float>] = []
    var pathIndex = 0
    var danceAnchor = SIMD3<Float>(0, 0, 0)
    var swayTime: Float = 0

    let walkSpeed: Float = 0.072
    var surfaceY: Float = 0
    var guiding = false
    var guideTarget = SIMD3<Float>.zero

    mutating func reset() {
        mode = .auto
        clip = .idle
        position = .zero
        facing = SIMD3<Float>(0, 0, 1)
        phaseTime = 0
        phaseDuration = 3
        dancing = false
        path.removeAll()
        pathIndex = 0
        danceAnchor = .zero
        swayTime = 0
        surfaceY = 0
        guiding = false
        guideTarget = .zero
    }

    mutating func setMode(_ newMode: DancerPlayMode, grid: BattleGrid, tracker: TablePlaneTracker) {
        mode = newMode
        switch newMode {
        case .dance:
            beginDance()
        case .walk:
            beginWalk(grid: grid, tracker: tracker)
        case .auto:
            beginWalk(grid: grid, tracker: tracker)
        }
    }

    mutating func beginAfterSpawn(grid: BattleGrid, tracker: TablePlaneTracker) {
        position = grid.nearestFree(to: .zero)
        position.y = surfaceY
        setMode(mode, grid: grid, tracker: tracker)
    }

    mutating func beginGuide(to target: SIMD3<Float>, grid: BattleGrid, tracker: TablePlaneTracker) {
        guiding = true
        dancing = false
        clip = .walk
        guideTarget = SIMD3<Float>(target.x, surfaceY, target.z)
        path = grid.findPath(from: position, to: SIMD3<Float>(target.x, 0, target.z))
        pathIndex = 0
        _ = tracker
    }

    mutating func tickGuide(dt: Float, grid: BattleGrid, tracker: TablePlaneTracker) -> Bool {
        clip = .walk
        guiding = true
        let target = SIMD3<Float>(guideTarget.x, 0, guideTarget.z)
        if path.isEmpty {
            path = grid.findPath(from: position, to: target)
            pathIndex = 0
        }
        advanceWalk(dt: dt, grid: grid, tracker: tracker)
        position.y = surfaceY
        let remaining = simd_length(SIMD3<Float>(guideTarget.x - position.x, 0, guideTarget.z - position.z))
        if remaining < 0.028 || pathIndex >= path.count && remaining < 0.05 {
            guiding = false
            beginDance()
            position.y = surfaceY
            return true
        }
        return false
    }

    mutating func adoptLanding(_ feet: SIMD3<Float>) {
        position = feet
        surfaceY = feet.y
        danceAnchor = feet
        guiding = false
        path.removeAll()
        pathIndex = 0
    }

    mutating func tick(
        dt: Float,
        grid: BattleGrid,
        tracker: TablePlaneTracker,
        cameraXZ: SIMD2<Float>?
    ) {
        swayTime += dt
        phaseTime += dt

        switch mode {
        case .dance:
            clip = .dance
            applyDanceMotion(tracker: tracker)
            faceCameraOrCenter(cameraXZ: cameraXZ, dt: dt)
        case .walk:
            clip = .walk
            advanceWalk(dt: dt, grid: grid, tracker: tracker)
            if pathIndex >= path.count || phaseTime >= phaseDuration {
                beginWalk(grid: grid, tracker: tracker)
            }
        case .auto:
            if dancing {
                clip = .dance
                applyDanceMotion(tracker: tracker)
                faceCameraOrCenter(cameraXZ: cameraXZ, dt: dt)
                if phaseTime >= phaseDuration {
                    beginWalk(grid: grid, tracker: tracker)
                }
            } else {
                clip = .walk
                advanceWalk(dt: dt, grid: grid, tracker: tracker)
                if phaseTime >= phaseDuration {
                    beginDance()
                } else if pathIndex >= path.count {
                    pickWalkTarget(grid: grid, tracker: tracker)
                }
            }
        }

        if abs(surfaceY) < 0.012 {
            if !tracker.containsInset(x: position.x, z: position.z) || grid.isBlocked(x: position.x, z: position.z) {
                position = grid.nearestFree(to: position)
            }
        }
        position.y = surfaceY
    }

    private mutating func beginWalk(grid: BattleGrid, tracker: TablePlaneTracker) {
        dancing = false
        clip = .walk
        phaseTime = 0
        phaseDuration = Float.random(in: 2.5...4.5)
        pickWalkTarget(grid: grid, tracker: tracker)
    }

    private mutating func beginDance() {
        dancing = true
        clip = .dance
        phaseTime = 0
        phaseDuration = Float.random(in: 6.0...12.0)
        danceAnchor = position
        path.removeAll()
        pathIndex = 0
    }

    private mutating func pickWalkTarget(grid: BattleGrid, tracker: TablePlaneTracker) {
        var chosen = grid.nearestFree(to: position)
        for _ in 0..<36 {
            let candidate = SIMD3<Float>(
                Float.random(in: -0.28...0.28),
                0,
                Float.random(in: -0.28...0.28)
            )
            if tracker.containsInset(x: candidate.x, z: candidate.z),
               !grid.isBlocked(x: candidate.x, z: candidate.z),
               simd_length(SIMD3<Float>(candidate.x - position.x, 0, candidate.z - position.z)) > 0.08 {
                chosen = candidate
                break
            }
        }
        path = grid.findPath(from: position, to: chosen)
        pathIndex = 0
    }

    private mutating func advanceWalk(dt: Float, grid: BattleGrid, tracker: TablePlaneTracker) {
        guard pathIndex < path.count else { return }
        let target = path[pathIndex]
        let delta = SIMD3<Float>(target.x - position.x, 0, target.z - position.z)
        let dist = simd_length(delta)
        if dist < 0.012 {
            pathIndex += 1
            return
        }
        let step = min(walkSpeed * dt, dist)
        let dir = delta / dist
        let next = position + dir * step
        if tracker.containsInset(x: next.x, z: next.z), !grid.isBlocked(x: next.x, z: next.z) {
            position = next
            facing = dir
        } else {
            pickWalkTarget(grid: grid, tracker: tracker)
        }
    }

    private mutating func applyDanceMotion(tracker: TablePlaneTracker) {
        let swayX = sin(swayTime * 0.85) * 0.010
        let swayZ = cos(swayTime * 0.62) * 0.008
        let next = SIMD3<Float>(danceAnchor.x + swayX, 0, danceAnchor.z + swayZ)
        if tracker.containsInset(x: next.x, z: next.z) {
            position = next
        } else {
            position = danceAnchor
        }
    }

    private mutating func faceCameraOrCenter(cameraXZ: SIMD2<Float>?, dt: Float) {
        let target: SIMD3<Float>
        if let cameraXZ {
            target = SIMD3<Float>(cameraXZ.x - position.x, 0, cameraXZ.y - position.z)
        } else {
            target = SIMD3<Float>(-position.x, 0, -position.z)
        }
        let flat = SIMD3<Float>(target.x, 0, target.z)
        let len = simd_length(flat)
        guard len > 0.0001 else { return }
        let desired = flat / len
        facing = simd_normalize(facing + (desired - facing) * min(1, dt * 3.2))
    }
}

enum DancerRoamSimulation {
    static func run(ticks: Int = 360, dt: Float = 1.0 / 60.0) -> (passed: Bool, travel: Float, details: [String]) {
        let tracker = TablePlaneTracker()
        tracker.setPolygonForTesting([
            SIMD2<Float>(-0.30, -0.22),
            SIMD2<Float>( 0.30, -0.22),
            SIMD2<Float>( 0.30,  0.22),
            SIMD2<Float>(-0.30,  0.22)
        ])
        let grid = BattleGrid()
        SoldierTactics.applyPlaneMask(grid: grid, tracker: tracker)
        grid.markObstacle(localX: 0.05, localZ: 0.01, inflate: 1)

        var director = HanfuDirector()
        director.beginAfterSpawn(grid: grid, tracker: tracker)
        let start = director.position
        var travel: Float = 0
        var previous = start
        var stayedInside = true

        for _ in 0..<ticks {
            director.tick(dt: dt, grid: grid, tracker: tracker, cameraXZ: SIMD2<Float>(0, -0.4))
            travel += simd_length(SIMD3<Float>(director.position.x - previous.x, 0, director.position.z - previous.z))
            previous = director.position
            if !tracker.containsInset(x: director.position.x, z: director.position.z) {
                stayedInside = false
            }
        }

        var details: [String] = []
        let passed = stayedInside && travel > 0.08
        details.append("dancer travel \(travel)")
        details.append(stayedInside ? "dancer stayed inside table" : "dancer left table")
        return (passed, travel, details)
    }
}
