import Foundation
import simd

enum TacticalPhase {
    case relocate
    case engage
    case cover
    case peek
    case vault
    case edgeOverwatch
}

struct SoldierBrain {
    var position: SIMD3<Float>
    var team: Team
    var home: SIMD3<Float>
    var path: [SIMD3<Float>] = []
    var waypointIndex = 0
    var phase: TacticalPhase = .relocate
    var phaseElapsed: Float = 0
    var phaseDuration: Float = 3
    var fireCooldown: Float = 0.4
    var grenadeCooldown: Float = 4
    var crouchTime: Float = 0
    var throwTime: Float = 0
    var stuckElapsed: Float = 0
    var stuckAnchor: SIMD3<Float> = .zero
    var cumulativeTravel: Float = 0
    var lastGoal: SIMD3<Float> = .zero
    var vaultTime: Float = 0
    var vaultDuration: Float = 0.38
    var vaultHeight: Float = 0
    var vaultStart: SIMD3<Float> = .zero
    var vaultEnd: SIMD3<Float> = .zero
    var coverPoint: SIMD3<Float> = .zero
    var peekSide: Float = 1
    var coverCooldown: Float = 0
}

struct SteerResult {
    var position: SIMD3<Float>
    var face: SIMD3<Float>
    var moving: Bool
    var crouched: Bool
    var sprinting: Bool
    var fired: Bool
    var threw: Bool
    var vaulting: Bool = false
    var vaultLift: Float = 0
    var peeking: Bool = false
    var edgeStance: Bool = false
    var coverCrouch: Bool = false
}

/// Shared move-and-shoot cycle used by the live battle and the headless roam check.
enum SoldierTactics {
    static let bound: Float = 0.33
    static let relocateSpeed: Float = 0.102
    static let engageSpeed: Float = 0.012
    static let minRoamDistance: Float = 0.14
    static let maxRoamDistance: Float = 0.34

    static func begin(_ brain: inout SoldierBrain) {
        brain.phase = .relocate
        brain.phaseElapsed = 0
        brain.phaseDuration = Float.random(in: 2.0...4.0)
        brain.stuckElapsed = 0
        brain.stuckAnchor = brain.position
        brain.cumulativeTravel = 0
    }

    static func applyPlaneMask(grid: BattleGrid, tracker: TablePlaneTracker) {
        tracker.stabilizeWalkableArea()
        grid.recomputeBlocked { x, z in
            !tracker.hasTableSupport(x: x, z: z)
        }
    }

    static func enterRelocateNow(_ brain: inout SoldierBrain, grid: BattleGrid, tracker: TablePlaneTracker) {
        brain.phase = .relocate
        brain.phaseElapsed = 0
        brain.phaseDuration = Float.random(in: 2.0...4.0)
        brain.crouchTime = 0
        brain.stuckElapsed = 0
        brain.stuckAnchor = brain.position
        retarget(&brain, grid: grid, tracker: tracker, avoid: brain.lastGoal)
    }

    static func retarget(
        _ brain: inout SoldierBrain,
        grid: BattleGrid,
        tracker: TablePlaneTracker,
        avoid: SIMD3<Float>? = nil
    ) {
        let goal = pickRelocateGoal(from: brain.position, avoid: avoid ?? brain.lastGoal, grid: grid, tracker: tracker)
        brain.lastGoal = goal
        brain.path = grid.findPath(from: brain.position, to: goal)
        if brain.path.isEmpty {
            brain.path = [grid.nearestFree(to: brain.position)]
        }
        brain.waypointIndex = 0
    }

    static func tick(
        _ brain: inout SoldierBrain,
        dt: Float,
        grid: BattleGrid,
        tracker: TablePlaneTracker,
        enemies: [SIMD3<Float>] = []
    ) -> SteerResult {
        brain.fireCooldown -= dt
        brain.grenadeCooldown -= dt
        brain.coverCooldown = max(0, brain.coverCooldown - dt)
        brain.crouchTime = max(0, brain.crouchTime - dt)
        brain.throwTime = max(0, brain.throwTime - dt)
        brain.phaseElapsed += dt

        if brain.phase == .vault {
            return tickVault(&brain, dt: dt, tracker: tracker)
        }

        if brain.phase == .relocate, brain.phaseElapsed >= brain.phaseDuration {
            enterEngage(&brain)
        } else if brain.phase == .engage, brain.phaseElapsed >= brain.phaseDuration {
            enterRelocate(&brain, grid: grid, tracker: tracker)
        } else if brain.phase == .cover, brain.phaseElapsed >= brain.phaseDuration {
            brain.phase = .peek
            brain.phaseElapsed = 0
            brain.phaseDuration = 0.42
            brain.peekSide = brain.peekSide >= 0 ? -1 : 1
        } else if brain.phase == .peek, brain.phaseElapsed >= brain.phaseDuration {
            brain.phase = .cover
            brain.phaseElapsed = 0
            brain.phaseDuration = Float.random(in: 0.55...0.95)
            brain.coverCooldown = 1.6
        } else if brain.phase == .edgeOverwatch, brain.phaseElapsed >= brain.phaseDuration {
            enterRelocate(&brain, grid: grid, tracker: tracker)
        }

        if brain.phase != .vault, brain.phase != .edgeOverwatch, brain.phase != .cover, brain.phase != .peek, brain.coverCooldown <= 0,
           let enemy = nearestEnemy(to: brain.position, enemies: enemies),
           let cover = grid.nearestCoverPoint(from: brain.position, enemy: enemy) {
            brain.phase = .cover
            brain.phaseElapsed = 0
            brain.phaseDuration = 0.55
            brain.coverPoint = cover
            brain.path = [cover]
            brain.waypointIndex = 0
            brain.crouchTime = 1.4
            brain.fireCooldown = min(brain.fireCooldown, 0.2)
        }

        if tracker.distanceToBoundary(x: brain.position.x, z: brain.position.z) < 0.072,
           brain.phase == .relocate || brain.phase == .engage {
            brain.phase = .edgeOverwatch
            brain.phaseElapsed = 0
            brain.phaseDuration = Float.random(in: 0.7...1.2)
            brain.crouchTime = brain.phaseDuration
        }

        if brain.path.isEmpty || brain.waypointIndex >= brain.path.count {
            retarget(&brain, grid: grid, tracker: tracker)
        }

        var pos = brain.position
        pos.y = 0
        let escaping = grid.isBlocked(x: pos.x, z: pos.z) || !tracker.hasTableSupport(x: pos.x, z: pos.z)
        if escaping {
            let home = tracker.walkableTarget()
            brain.path = [SIMD3<Float>(home.x, 0, home.y)]
            brain.waypointIndex = 0
        }

        var waypoint = brain.path[min(brain.waypointIndex, max(brain.path.count - 1, 0))]
        var toWaypoint = SIMD3<Float>(waypoint.x - pos.x, 0, waypoint.z - pos.z)
        if simd_length(toWaypoint) < 0.016 {
            brain.waypointIndex += 1
            if brain.waypointIndex >= brain.path.count {
                retarget(&brain, grid: grid, tracker: tracker)
            }
            waypoint = brain.path[min(brain.waypointIndex, max(brain.path.count - 1, 0))]
            toWaypoint = SIMD3<Float>(waypoint.x - pos.x, 0, waypoint.z - pos.z)
        }

        var dir = simd_length(toWaypoint) > 0.0001
            ? simd_normalize(toWaypoint)
            : SIMD3<Float>(0, 0, brain.team == .blue ? 1 : -1)

        if !escaping {
            let probe = SIMD3<Float>(pos.x + dir.x * 0.03, 0, pos.z + dir.z * 0.03)
            if grid.isBlocked(x: probe.x, z: probe.z) || !tracker.hasTableSupport(x: probe.x, z: probe.z) {
                retarget(&brain, grid: grid, tracker: tracker, avoid: waypoint)
                let nextWaypoint = brain.path.first ?? grid.nearestFree(to: pos)
                let alt = SIMD3<Float>(nextWaypoint.x - pos.x, 0, nextWaypoint.z - pos.z)
                if simd_length(alt) > 0.0001 {
                    dir = simd_normalize(alt)
                }
            }
        }

        let crouched = brain.phase == .engage || brain.phase == .cover || brain.phase == .edgeOverwatch || brain.crouchTime > 0.08
        let speed: Float
        if escaping {
            speed = relocateSpeed
        } else if brain.phase == .edgeOverwatch {
            speed = 0
        } else if brain.phase == .cover || brain.phase == .peek {
            speed = relocateSpeed * 0.55
        } else if brain.phase == .engage {
            speed = engageSpeed
        } else if brain.throwTime > 0 {
            speed = relocateSpeed * 0.45
        } else {
            speed = relocateSpeed
        }

        var next = SIMD3<Float>(pos.x + dir.x * speed * dt, 0, pos.z + dir.z * speed * dt)
        next.x = min(max(next.x, -bound), bound)
        next.z = min(max(next.z, -bound), bound)

        if grid.obstacleClass(x: next.x, z: next.z) == .low {
            beginVault(&brain, from: pos, toward: dir, grid: grid, tracker: tracker)
            return tickVault(&brain, dt: dt, tracker: tracker)
        }

        if escaping {
            let clamped = tracker.clampToWalkable(x: next.x, z: next.z)
            next.x = clamped.x
            next.z = clamped.y
        } else if grid.isBlocked(x: next.x, z: next.z) || !tracker.hasTableSupport(x: next.x, z: next.z) {
            next = pos
            let home = tracker.walkableTarget()
            let back = SIMD3<Float>(home.x - pos.x, 0, home.y - pos.z)
            if simd_length(back) > 0.0001 {
                let step = simd_normalize(back) * relocateSpeed * dt
                let candidate = SIMD3<Float>(pos.x + step.x, 0, pos.z + step.z)
                if tracker.hasTableSupport(x: candidate.x, z: candidate.z) {
                    next = candidate
                }
            }
            retarget(&brain, grid: grid, tracker: tracker, avoid: next)
        }

        if !tracker.hasTableSupport(x: next.x, z: next.z) {
            let clamped = tracker.clampToWalkable(x: next.x, z: next.z)
            next.x = clamped.x
            next.z = clamped.y
        }

        let traveled = simd_length(SIMD3<Float>(next.x - pos.x, 0, next.z - pos.z))
        brain.cumulativeTravel += traveled
        brain.position = next

        if brain.phase == .relocate {
            brain.stuckElapsed += dt
            let drift = simd_length(SIMD3<Float>(next.x - brain.stuckAnchor.x, 0, next.z - brain.stuckAnchor.z))
            if brain.stuckElapsed >= 1.2 {
                if drift < 0.02 {
                    retarget(&brain, grid: grid, tracker: tracker, avoid: brain.lastGoal)
                }
                brain.stuckElapsed = 0
                brain.stuckAnchor = next
            }
        } else {
            brain.stuckElapsed = 0
            brain.stuckAnchor = next
        }

        var fired = false
        var threw = false
        if brain.fireCooldown <= 0 {
            if brain.phase == .edgeOverwatch {
                fired = true
                brain.crouchTime = max(brain.crouchTime, 0.4)
                brain.fireCooldown = Float.random(in: 0.32...0.55)
            } else if brain.phase == .peek {
                fired = true
                brain.fireCooldown = 0.18
            } else if brain.phase == .cover {
                fired = false
                brain.fireCooldown = 0.12
            } else if brain.phase == .engage,
               brain.grenadeCooldown <= 0,
               brain.throwTime <= 0,
               Float.random(in: 0...1) < 0.28 {
                threw = true
                brain.throwTime = 0.42
                brain.grenadeCooldown = Float.random(in: 6.5...11.0)
                brain.fireCooldown = Float.random(in: 0.55...0.95)
            } else {
                fired = true
                if brain.phase == .engage {
                    brain.crouchTime = min(brain.phaseDuration, 1.2)
                    brain.fireCooldown = Float.random(in: 0.28...0.48)
                } else {
                    brain.crouchTime = 0.12
                    brain.fireCooldown = Float.random(in: 0.85...1.55)
                }
            }
        }

        var face = dir
        if brain.phase == .edgeOverwatch {
            let home = tracker.walkableTarget()
            let outward = SIMD3<Float>(next.x - home.x, 0, next.z - home.y)
            if simd_length(outward) > 0.0001 {
                face = simd_normalize(outward)
            }
        } else if brain.phase == .peek {
            face = SIMD3<Float>(dir.x + brain.peekSide * 0.35, 0, dir.z)
            if simd_length(face) > 0.0001 { face = simd_normalize(face) }
        }

        return SteerResult(
            position: next,
            face: face,
            moving: (brain.phase == .relocate || brain.phase == .cover || escaping) && brain.phase != .edgeOverwatch,
            crouched: crouched,
            sprinting: brain.phase == .relocate && !crouched,
            fired: fired,
            threw: threw,
            vaulting: false,
            vaultLift: 0,
            peeking: brain.phase == .peek,
            edgeStance: brain.phase == .edgeOverwatch,
            coverCrouch: brain.phase == .cover || brain.phase == .peek
        )
    }

    private static func nearestEnemy(to position: SIMD3<Float>, enemies: [SIMD3<Float>]) -> SIMD3<Float>? {
        enemies.min(by: {
            simd_length($0 - position) < simd_length($1 - position)
        })
    }

    private static func beginVault(
        _ brain: inout SoldierBrain,
        from pos: SIMD3<Float>,
        toward dir: SIMD3<Float>,
        grid: BattleGrid,
        tracker: TablePlaneTracker
    ) {
        let height = max(grid.height(x: pos.x + dir.x * 0.02, z: pos.z + dir.z * 0.02), BattleGrid.lowMin)
        var end = SIMD3<Float>(pos.x + dir.x * 0.055, 0, pos.z + dir.z * 0.055)
        if !tracker.hasTableSupport(x: end.x, z: end.z) || grid.obstacleClass(x: end.x, z: end.z) == .tall {
            end = pos
        }
        brain.phase = .vault
        brain.vaultTime = 0
        brain.vaultDuration = 0.38
        brain.vaultHeight = height + 0.018
        brain.vaultStart = pos
        brain.vaultEnd = end
        brain.crouchTime = 0.2
    }

    private static func tickVault(_ brain: inout SoldierBrain, dt: Float, tracker: TablePlaneTracker) -> SteerResult {
        brain.vaultTime += dt
        let t = min(max(brain.vaultTime / max(brain.vaultDuration, 0.001), 0), 1)
        let eased = t * t * (3 - 2 * t)
        var next = brain.vaultStart + (brain.vaultEnd - brain.vaultStart) * eased
        next.y = 0
        if !tracker.hasTableSupport(x: next.x, z: next.z) {
            let clamped = tracker.clampToWalkable(x: next.x, z: next.z)
            next.x = clamped.x
            next.z = clamped.y
        }
        let lift = sin(t * .pi) * brain.vaultHeight
        brain.cumulativeTravel += simd_length(SIMD3<Float>(next.x - brain.position.x, 0, next.z - brain.position.z))
        brain.position = next
        let face = SIMD3<Float>(brain.vaultEnd.x - brain.vaultStart.x, 0, brain.vaultEnd.z - brain.vaultStart.z)
        let dir = simd_length(face) > 0.0001 ? simd_normalize(face) : SIMD3<Float>(0, 0, 1)
        if t >= 1 {
            brain.phase = .relocate
            brain.phaseElapsed = 0
            brain.vaultTime = 0
        }
        return SteerResult(
            position: next,
            face: dir,
            moving: true,
            crouched: t > 0.82,
            sprinting: false,
            fired: false,
            threw: false,
            vaulting: t < 1,
            vaultLift: lift,
            peeking: false,
            edgeStance: false,
            coverCrouch: false
        )
    }

    static func pickRelocateGoal(
        from position: SIMD3<Float>,
        avoid: SIMD3<Float>,
        grid: BattleGrid,
        tracker: TablePlaneTracker
    ) -> SIMD3<Float> {
        for _ in 0..<18 {
            let angle = Float.random(in: 0...(Float.pi * 2))
            let distance = Float.random(in: minRoamDistance...maxRoamDistance)
            var goal = SIMD3<Float>(
                position.x + cos(angle) * distance,
                0,
                position.z + sin(angle) * distance
            )
            goal.x = min(max(goal.x, -bound), bound)
            goal.z = min(max(goal.z, -bound), bound)
            let span = simd_length(SIMD3<Float>(goal.x - position.x, 0, goal.z - position.z))
            let away = simd_length(SIMD3<Float>(goal.x - avoid.x, 0, goal.z - avoid.z))
            if span >= minRoamDistance * 0.85,
               away >= 0.08,
               tracker.hasTableSupport(x: goal.x, z: goal.z),
               !grid.isBlocked(x: goal.x, z: goal.z) {
                return goal
            }
        }

        var best = grid.nearestFree(to: position)
        var bestScore: Float = -1
        for z in 0..<BattleGrid.size {
            for x in 0..<BattleGrid.size {
                let cell = GridCoord(x: x, z: z)
                if grid.isBlocked(cell) { continue }
                let point = grid.center(of: cell)
                if !tracker.hasTableSupport(x: point.x, z: point.z) { continue }
                let span = simd_length(SIMD3<Float>(point.x - position.x, 0, point.z - position.z))
                if span > bestScore {
                    bestScore = span
                    best = point
                }
            }
        }
        return best
    }

    private static func enterEngage(_ brain: inout SoldierBrain) {
        brain.phase = .engage
        brain.phaseElapsed = 0
        brain.phaseDuration = Float.random(in: 0.6...1.2)
        brain.crouchTime = brain.phaseDuration
        brain.fireCooldown = min(brain.fireCooldown, 0.05)
    }

    private static func enterRelocate(_ brain: inout SoldierBrain, grid: BattleGrid, tracker: TablePlaneTracker) {
        brain.phase = .relocate
        brain.phaseElapsed = 0
        brain.phaseDuration = Float.random(in: 2.0...4.0)
        brain.crouchTime = 0
        brain.stuckElapsed = 0
        brain.stuckAnchor = brain.position
        retarget(&brain, grid: grid, tracker: tracker, avoid: brain.lastGoal)
    }
}

struct RoamCheckReport {
    var passed: Bool
    var travels: [Float]
    var details: [String]
}

enum BattleRoamSimulation {
    static func run(ticks: Int = 240, dt: Float = 1.0 / 60.0) -> RoamCheckReport {
        let tracker = TablePlaneTracker()
        // Realistic rotated tabletop polygon in the locked battle frame.
        let angle: Float = 0.37
        let corners: [SIMD2<Float>] = [
            SIMD2<Float>(-0.31, -0.24),
            SIMD2<Float>( 0.31, -0.24),
            SIMD2<Float>( 0.31,  0.24),
            SIMD2<Float>(-0.31,  0.24)
        ].map { point in
            let c = cos(angle)
            let s = sin(angle)
            return SIMD2<Float>(point.x * c - point.y * s, point.x * s + point.y * c)
        }
        tracker.setPolygonForTesting(corners)

        let grid = BattleGrid()
        SoldierTactics.applyPlaneMask(grid: grid, tracker: tracker)
        grid.markObstacle(localX: 0.06, localZ: 0.02, inflate: 1)

        var brains: [SoldierBrain] = []
        let xs: [Float] = [-0.090, -0.030, 0.030, 0.090]
        for x in xs {
            var blue = SoldierBrain(position: SIMD3<Float>(x, 0, -0.085), team: .blue, home: SIMD3<Float>(x, 0, -0.085))
            var red = SoldierBrain(position: SIMD3<Float>(x, 0, 0.085), team: .red, home: SIMD3<Float>(x, 0, 0.085))
            SoldierTactics.begin(&blue)
            SoldierTactics.begin(&red)
            SoldierTactics.retarget(&blue, grid: grid, tracker: tracker)
            SoldierTactics.retarget(&red, grid: grid, tracker: tracker)
            brains.append(blue)
            brains.append(red)
        }

        for _ in 0..<ticks {
            for i in 0..<brains.count {
                _ = SoldierTactics.tick(&brains[i], dt: dt, grid: grid, tracker: tracker)
            }
        }

        var details: [String] = []
        var passed = tracker.usingFallbackArena == false && grid.walkableFraction() >= 0.08
        if tracker.usingFallbackArena {
            details.append("rotated table polygon unexpectedly fell back")
        }
        for (index, brain) in brains.enumerated() {
            let travel = brain.cumulativeTravel
            details.append(String(format: "soldier %d travel %.3fm", index, travel))
            if travel <= 0.25 {
                passed = false
            }
        }
        return RoamCheckReport(passed: passed, travels: brains.map(\.cumulativeTravel), details: details)
    }
}
