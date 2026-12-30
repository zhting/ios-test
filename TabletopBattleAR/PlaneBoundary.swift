import ARKit
import Foundation
import simd

/// LiDAR samples of surfaces near the locked tabletop height.
struct TabletopLidarSupport {
    var tableY: Float = 0
    var samples: [SIMD3<Float>] = []

    func hasSupport(x: Float, z: Float, radius: Float = 0.045) -> Bool {
        let r2 = radius * radius
        for sample in samples {
            let dx = sample.x - x
            let dz = sample.z - z
            if dx * dx + dz * dz <= r2, abs(sample.y - tableY) <= 0.04 {
                return true
            }
        }
        return false
    }
}

/// Tracks the locked tabletop `ARPlaneAnchor` polygon and answers inset containment queries.
final class TablePlaneTracker {
    private(set) var polygon: [SIMD2<Float>] = []
    private(set) var planeIdentifier: UUID?
    private(set) var usingFallbackArena = true
    private(set) var lidarSupport = TabletopLidarSupport()
    private let inset: Float = 0.055
    /// Conservative until the real plane polygon is known. Never larger than a small side table.
    private let fallbackRadius: Float = 0.12
    private let minimumWalkableFraction: Float = 0.08

    func captureLock(from result: ARRaycastResult?, frame: ARFrame?, lockTransform: simd_float4x4) {
        if let plane = result?.anchor as? ARPlaneAnchor {
            planeIdentifier = plane.identifier
        } else if let frame {
            planeIdentifier = nearestHorizontalPlane(in: frame, lockTransform: lockTransform)?.identifier
        }
        // Boundary vertices are read later, after the locked session has settled.
        usingFallbackArena = true
        polygon.removeAll()
    }

    func refresh(frame: ARFrame, battlefieldInverse: simd_float4x4) {
        guard let plane = resolvePlane(in: frame) else {
            adoptFallbackArena()
            return
        }
        var points: [SIMD2<Float>] = []

        let boundary = plane.geometry.boundaryVertices
        if boundary.count >= 3 {
            points.reserveCapacity(boundary.count)
            for vertex in boundary {
                guard vertex.x.isFinite, vertex.z.isFinite else { continue }
                // Plane-local vertices lie on the xz plane; force y = 0 before transforming
                // into the locked battlefield anchor so height jitter cannot skew XZ.
                let world = plane.transform * SIMD4<Float>(vertex.x, 0, vertex.z, 1)
                let local = battlefieldInverse * world
                guard local.x.isFinite, local.z.isFinite else { continue }
                points.append(SIMD2<Float>(local.x, local.z))
            }
        }
        if points.count < 3 {
            points = extentPolygon(for: plane, battlefieldInverse: battlefieldInverse)
        }

        if points.count >= 3 {
            polygon = points
            usingFallbackArena = false
            stabilizeWalkableArea()
        } else if polygon.count < 3 {
            adoptFallbackArena()
        }
    }

    func updateLidarSupport(tableY: Float, samples: [SIMD3<Float>]) {
        lidarSupport = TabletopLidarSupport(tableY: tableY, samples: samples)
    }

    func containsInset(x: Float, z: Float) -> Bool {
        if polygon.count >= 3 {
            let p = SIMD2<Float>(x, z)
            guard pointInPolygon(p, polygon) else { return false }
            return distanceToEdges(p, polygon) >= inset
        }
        return hypot(x, z) <= fallbackRadius
    }

    func distanceToBoundary(x: Float, z: Float) -> Float {
        if polygon.count >= 3 {
            return distanceToEdges(SIMD2<Float>(x, z), polygon)
        }
        return max(0, fallbackRadius - hypot(x, z))
    }

    /// Polygon inset, plus a LiDAR drop-off check near the rim when samples exist.
    func hasTableSupport(x: Float, z: Float) -> Bool {
        if containsInset(x: x, z: z) {
            if lidarSupport.samples.count >= 24, distanceToBoundary(x: x, z: z) < inset + 0.028 {
                return lidarSupport.hasSupport(x: x, z: z, radius: 0.05)
            }
            return true
        }
        if polygon.count >= 3 {
            return false
        }
        return lidarSupport.hasSupport(x: x, z: z)
    }

    func clampToWalkable(x: Float, z: Float) -> SIMD2<Float> {
        if hasTableSupport(x: x, z: z) {
            return SIMD2<Float>(x, z)
        }
        let target = walkableTarget()
        var best = target
        for step in 1...8 {
            let t = Float(step) / 8
            let candidate = SIMD2<Float>(x + (target.x - x) * t, z + (target.y - z) * t)
            if hasTableSupport(x: candidate.x, z: candidate.y) {
                best = candidate
                break
            }
        }
        return best
    }

    func walkableTarget() -> SIMD2<Float> {
        if containsInset(x: 0, z: 0) {
            return .zero
        }
        if polygon.count >= 3 {
            var sum = SIMD2<Float>.zero
            for point in polygon { sum += point }
            let center = sum / Float(polygon.count)
            if containsInset(x: center.x, z: center.y) {
                return center
            }
        }
        return .zero
    }

    func spawnScale() -> Float {
        let corners: [SIMD2<Float>] = [
            SIMD2<Float>(-0.090, -0.085),
            SIMD2<Float>( 0.090, -0.085),
            SIMD2<Float>(-0.090,  0.085),
            SIMD2<Float>( 0.090,  0.085)
        ]
        if corners.allSatisfy({ hasTableSupport(x: $0.x, z: $0.y) }) {
            return 1
        }
        var scale: Float = 1
        while scale > 0.35 {
            scale -= 0.05
            if corners.allSatisfy({ hasTableSupport(x: $0.x * scale, z: $0.y * scale) }) {
                return scale
            }
        }
        return 0.35
    }

    func reset() {
        polygon.removeAll()
        planeIdentifier = nil
        usingFallbackArena = true
        lidarSupport = TabletopLidarSupport()
    }

    /// Used by the headless roam simulation and smoke tests.
    func setPolygonForTesting(_ points: [SIMD2<Float>]) {
        polygon = points
        usingFallbackArena = points.count < 3
        stabilizeWalkableArea()
    }

    func stabilizeWalkableArea() {
        guard polygon.count >= 3 else {
            if polygon.isEmpty {
                adoptFallbackArena()
            }
            return
        }
        // A small round side table can occupy well under 25% of the 0.70 m grid.
        // Keep the detected polygon instead of replacing it with a huge fallback disk.
        usingFallbackArena = false
        _ = minimumWalkableFraction
    }

    func walkableFraction() -> Float {
        var open = 0
        let total = BattleGrid.size * BattleGrid.size
        for z in 0..<BattleGrid.size {
            for x in 0..<BattleGrid.size {
                let center = BattleGrid.centerPoint(of: GridCoord(x: x, z: z))
                if containsInset(x: center.x, z: center.z) {
                    open += 1
                }
            }
        }
        return Float(open) / Float(max(total, 1))
    }

    private func adoptFallbackArena() {
        polygon.removeAll()
        usingFallbackArena = true
    }

    private func resolvePlane(in frame: ARFrame) -> ARPlaneAnchor? {
        if let id = planeIdentifier {
            if let match = frame.anchors.first(where: { $0.identifier == id }) as? ARPlaneAnchor {
                return match
            }
        }
        return frame.anchors.compactMap { $0 as? ARPlaneAnchor }.first { $0.alignment == .horizontal }
    }

    private func nearestHorizontalPlane(in frame: ARFrame, lockTransform: simd_float4x4) -> ARPlaneAnchor? {
        let lockY = lockTransform.columns.3.y
        return frame.anchors.compactMap { $0 as? ARPlaneAnchor }
            .filter { $0.alignment == .horizontal }
            .min { abs($0.transform.columns.3.y - lockY) < abs($1.transform.columns.3.y - lockY) }
    }

    private func extentPolygon(for plane: ARPlaneAnchor, battlefieldInverse: simd_float4x4) -> [SIMD2<Float>] {
        let extent = plane.planeExtent
        let halfW = extent.width * 0.5
        let halfH = extent.height * 0.5
        guard halfW.isFinite, halfH.isFinite, halfW > 0.02, halfH > 0.02 else { return [] }
        let yaw = extent.rotationOnYAxis
        let corners: [SIMD3<Float>] = [
            SIMD3<Float>(-halfW, 0, -halfH),
            SIMD3<Float>( halfW, 0, -halfH),
            SIMD3<Float>( halfW, 0,  halfH),
            SIMD3<Float>(-halfW, 0,  halfH)
        ]
        let rotation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        return corners.map { corner in
            let rotated = rotation.act(corner) + SIMD3<Float>(plane.center.x, 0, plane.center.z)
            let world = plane.transform * SIMD4<Float>(rotated.x, 0, rotated.z, 1)
            let local = battlefieldInverse * world
            return SIMD2<Float>(local.x, local.z)
        }
    }

    /// Even-odd test that stays correct for both clockwise and counter-clockwise winding.
    private func pointInPolygon(_ p: SIMD2<Float>, _ poly: [SIMD2<Float>]) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i]
            let b = poly[j]
            let dy = b.y - a.y
            if (a.y > p.y) != (b.y > p.y), abs(dy) > 0.0000001 {
                let xIntersection = (b.x - a.x) * (p.y - a.y) / dy + a.x
                if p.x < xIntersection {
                    inside.toggle()
                }
            }
            j = i
        }
        return inside
    }

    private func distanceToEdges(_ p: SIMD2<Float>, _ poly: [SIMD2<Float>]) -> Float {
        var best = Float.greatestFiniteMagnitude
        var j = poly.count - 1
        for i in 0..<poly.count {
            best = min(best, distanceToSegment(p, poly[j], poly[i]))
            j = i
        }
        return best
    }

    private func distanceToSegment(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a
        let denom = max(simd_length_squared(ab), 0.0000001)
        let t = min(max(simd_dot(p - a, ab) / denom, 0), 1)
        return simd_length(p - (a + ab * t))
    }
}
