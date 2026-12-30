import Foundation
import simd

struct GridCoord: Hashable {
    var x: Int
    var z: Int
}

enum TableObstacleClass {
    case none
    case low
    case tall
}

struct ObstacleRayHit {
    var point: SIMD3<Float>
    var height: Float
    var obstacleClass: TableObstacleClass
}

/// Lightweight 24×24 occupancy + height grid covering a 0.70 m × 0.70 m tabletop.
/// Cell size is about 2.9 cm, which matches the requested 2–3 cm obstacle map.
final class BattleGrid {
    static let size = 24
    static let extent: Float = 0.35
    static var cellSize: Float { (extent * 2) / Float(size) }
    static let lowMin: Float = 0.025
    static let tallMin: Float = 0.075

    private(set) var blocked = Array(repeating: false, count: size * size)
    private(set) var heights = Array(repeating: Float(0), count: size * size)

    func reset() {
        blocked = Array(repeating: false, count: Self.size * Self.size)
        heights = Array(repeating: 0, count: Self.size * Self.size)
    }

    func clearHeights() {
        heights = Array(repeating: 0, count: Self.size * Self.size)
    }

    func stampHeight(localX: Float, localZ: Float, height: Float) {
        guard height.isFinite, height >= Self.lowMin else { return }
        let c = cell(x: localX, z: localZ)
        let index = c.z * Self.size + c.x
        heights[index] = max(heights[index], min(height, 0.35))
    }

    func finalizeObstacleClasses() {
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let c = GridCoord(x: x, z: z)
                if obstacleClass(c) == .tall {
                    setBlocked(x: x, z: z, true)
                }
            }
        }
    }

    func markObstacle(localX: Float, localZ: Float, inflate: Int = 1) {
        stampHeight(localX: localX, localZ: localZ, height: Self.tallMin + 0.01)
        let c = cell(x: localX, z: localZ)
        for dz in -inflate...inflate {
            for dx in -inflate...inflate {
                setBlocked(x: c.x + dx, z: c.z + dz, true)
                let nx = c.x + dx
                let nz = c.z + dz
                if nx >= 0, nz >= 0, nx < Self.size, nz < Self.size {
                    let index = nz * Self.size + nx
                    heights[index] = max(heights[index], Self.tallMin + 0.01)
                }
            }
        }
    }

    func height(x: Float, z: Float) -> Float {
        let c = cell(x: x, z: z)
        return heights[c.z * Self.size + c.x]
    }

    func obstacleClass(x: Float, z: Float) -> TableObstacleClass {
        obstacleClass(cell(x: x, z: z))
    }

    func obstacleClass(_ c: GridCoord) -> TableObstacleClass {
        guard inBounds(c) else { return .tall }
        let h = heights[c.z * Self.size + c.x]
        if h >= Self.tallMin { return .tall }
        if h >= Self.lowMin { return .low }
        return .none
    }

    var maxObstacleHeight: Float {
        heights.max() ?? 0
    }

    func obstacleClusterCount() -> Int {
        var seen = Array(repeating: false, count: Self.size * Self.size)
        var clusters = 0
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let start = z * Self.size + x
                if seen[start] || heights[start] < Self.lowMin { continue }
                clusters += 1
                var stack = [GridCoord(x: x, z: z)]
                seen[start] = true
                while let current = stack.popLast() {
                    for dz in -1...1 {
                        for dx in -1...1 where !(dx == 0 && dz == 0) {
                            let n = GridCoord(x: current.x + dx, z: current.z + dz)
                            guard inBounds(n) else { continue }
                            let index = n.z * Self.size + n.x
                            if seen[index] || heights[index] < Self.lowMin { continue }
                            seen[index] = true
                            stack.append(n)
                        }
                    }
                }
            }
        }
        return clusters
    }

    func nearestCoverPoint(from position: SIMD3<Float>, enemy: SIMD3<Float>, searchRadius: Float = 0.11) -> SIMD3<Float>? {
        var best: SIMD3<Float>?
        var bestScore = Float.greatestFiniteMagnitude
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let c = GridCoord(x: x, z: z)
                guard obstacleClass(c) == .tall else { continue }
                let center = center(of: c)
                let away = SIMD3<Float>(center.x - enemy.x, 0, center.z - enemy.z)
                let awayLen = simd_length(away)
                guard awayLen > 0.001 else { continue }
                let dir = away / awayLen
                let cover = SIMD3<Float>(center.x + dir.x * 0.046, 0, center.z + dir.z * 0.046)
                let dist = simd_length(SIMD3<Float>(cover.x - position.x, 0, cover.z - position.z))
                if dist < searchRadius, dist < bestScore, !isBlocked(x: cover.x, z: cover.z) {
                    bestScore = dist
                    best = cover
                }
            }
        }
        return best
    }

    func raycastObstacle(from start: SIMD3<Float>, to end: SIMD3<Float>) -> ObstacleRayHit? {
        let delta = end - start
        let dist = simd_length(SIMD3<Float>(delta.x, 0, delta.z))
        let steps = max(Int(dist / (Self.cellSize * 0.45)), 1)
        for i in 1...steps {
            let t = Float(i) / Float(steps)
            let p = start + delta * t
            let h = height(x: p.x, z: p.z)
            if h >= Self.lowMin, p.y <= h + 0.004 {
                return ObstacleRayHit(
                    point: SIMD3<Float>(p.x, max(p.y, 0.008), p.z),
                    height: h,
                    obstacleClass: h >= Self.tallMin ? .tall : .low
                )
            }
        }
        return nil
    }

    func markBlockedCell(x: Int, z: Int) {
        setBlocked(x: x, z: z, true)
    }

    func recomputeBlocked(isOffTable: (Float, Float) -> Bool) {
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let center = center(of: GridCoord(x: x, z: z))
                let tall = heights[z * Self.size + x] >= Self.tallMin
                setBlocked(x: x, z: z, isOffTable(center.x, center.z) || tall)
            }
        }
    }

    func isBlocked(x: Float, z: Float) -> Bool {
        let c = cell(x: x, z: z)
        return isBlocked(c)
    }

    func isBlocked(_ c: GridCoord) -> Bool {
        guard inBounds(c) else { return true }
        return blocked[c.z * Self.size + c.x]
    }

    func cell(x: Float, z: Float) -> GridCoord {
        let u = (x + Self.extent) / Self.cellSize
        let v = (z + Self.extent) / Self.cellSize
        return GridCoord(
            x: min(max(Int(u), 0), Self.size - 1),
            z: min(max(Int(v), 0), Self.size - 1)
        )
    }

    func center(of c: GridCoord) -> SIMD3<Float> {
        Self.centerPoint(of: c)
    }

    static func centerPoint(of c: GridCoord) -> SIMD3<Float> {
        SIMD3<Float>(
            -extent + (Float(c.x) + 0.5) * cellSize,
            0,
            -extent + (Float(c.z) + 0.5) * cellSize
        )
    }

    func walkableCount() -> Int {
        blocked.reduce(0) { $0 + ($1 ? 0 : 1) }
    }

    func walkableFraction() -> Float {
        Float(walkableCount()) / Float(Self.size * Self.size)
    }

    func nearestFree(to point: SIMD3<Float>) -> SIMD3<Float> {
        let start = cell(x: point.x, z: point.z)
        if !isBlocked(start) { return SIMD3<Float>(point.x, 0, point.z) }
        var best = center(of: start)
        var bestDist = Float.greatestFiniteMagnitude
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let c = GridCoord(x: x, z: z)
                if isBlocked(c) { continue }
                let p = center(of: c)
                let d = simd_length(SIMD3<Float>(p.x - point.x, 0, p.z - point.z))
                if d < bestDist {
                    bestDist = d
                    best = p
                }
            }
        }
        return best
    }

    func findPath(from start: SIMD3<Float>, to goal: SIMD3<Float>) -> [SIMD3<Float>] {
        let startCell = nearestFreeCell(cell(x: start.x, z: start.z))
        let goalCell = nearestFreeCell(cell(x: goal.x, z: goal.z))
        if startCell == goalCell {
            return [SIMD3<Float>(goal.x, 0, goal.z)]
        }

        var open: [GridCoord] = [startCell]
        var cameFrom: [GridCoord: GridCoord] = [:]
        var gScore: [GridCoord: Float] = [startCell: 0]
        var fScore: [GridCoord: Float] = [startCell: heuristic(startCell, goalCell)]
        var closed = Set<GridCoord>()

        while !open.isEmpty {
            open.sort { (fScore[$0] ?? .greatestFiniteMagnitude) < (fScore[$1] ?? .greatestFiniteMagnitude) }
            let current = open.removeFirst()
            if current == goalCell {
                return smooth(reconstruct(cameFrom: cameFrom, current: current).map { center(of: $0) } + [SIMD3<Float>(goal.x, 0, goal.z)])
            }
            closed.insert(current)
            for neighbor in neighbors(of: current) where !closed.contains(neighbor) && !isBlocked(neighbor) {
                let step: Float = (neighbor.x != current.x && neighbor.z != current.z) ? 1.414 : 1
                let tentative = (gScore[current] ?? .greatestFiniteMagnitude) + step
                if tentative < (gScore[neighbor] ?? .greatestFiniteMagnitude) {
                    cameFrom[neighbor] = current
                    gScore[neighbor] = tentative
                    fScore[neighbor] = tentative + heuristic(neighbor, goalCell)
                    if !open.contains(neighbor) {
                        open.append(neighbor)
                    }
                }
            }
        }
        let escape = nearestFree(to: start)
        if simd_length(SIMD3<Float>(escape.x - start.x, 0, escape.z - start.z)) > 0.001 {
            return [escape]
        }
        return [nearestFree(to: goal)]
    }

    private func nearestFreeCell(_ c: GridCoord) -> GridCoord {
        if !isBlocked(c) { return c }
        var best = c
        var bestDist = Int.max
        var found = false
        for z in 0..<Self.size {
            for x in 0..<Self.size {
                let n = GridCoord(x: x, z: z)
                if isBlocked(n) { continue }
                let d = (n.x - c.x) * (n.x - c.x) + (n.z - c.z) * (n.z - c.z)
                if d < bestDist {
                    bestDist = d
                    best = n
                    found = true
                }
            }
        }
        return found ? best : c
    }

    private func reconstruct(cameFrom: [GridCoord: GridCoord], current: GridCoord) -> [GridCoord] {
        var path = [current]
        var node = current
        while let prev = cameFrom[node] {
            path.append(prev)
            node = prev
        }
        return path.reversed()
    }

    private func smooth(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard points.count > 2 else { return points }
        var result: [SIMD3<Float>] = [points[0]]
        var anchor = 0
        while anchor < points.count - 1 {
            var farthest = anchor + 1
            for i in (anchor + 1)..<points.count {
                if lineClear(points[anchor], points[i]) {
                    farthest = i
                } else {
                    break
                }
            }
            result.append(points[farthest])
            anchor = farthest
        }
        return result
    }

    private func lineClear(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
        let delta = SIMD3<Float>(b.x - a.x, 0, b.z - a.z)
        let dist = simd_length(delta)
        let steps = max(Int(dist / (Self.cellSize * 0.5)), 1)
        for i in 0...steps {
            let t = Float(i) / Float(steps)
            let p = a + delta * t
            if isBlocked(x: p.x, z: p.z) { return false }
        }
        return true
    }

    private func neighbors(of c: GridCoord) -> [GridCoord] {
        var result: [GridCoord] = []
        for dz in -1...1 {
            for dx in -1...1 where !(dx == 0 && dz == 0) {
                let n = GridCoord(x: c.x + dx, z: c.z + dz)
                if inBounds(n) { result.append(n) }
            }
        }
        return result
    }

    private func heuristic(_ a: GridCoord, _ b: GridCoord) -> Float {
        let dx = Float(a.x - b.x)
        let dz = Float(a.z - b.z)
        return sqrt(dx * dx + dz * dz)
    }

    private func inBounds(_ c: GridCoord) -> Bool {
        c.x >= 0 && c.z >= 0 && c.x < Self.size && c.z < Self.size
    }

    private func setBlocked(x: Int, z: Int, _ value: Bool) {
        guard x >= 0, z >= 0, x < Self.size, z < Self.size else { return }
        blocked[z * Self.size + x] = value
    }
}
