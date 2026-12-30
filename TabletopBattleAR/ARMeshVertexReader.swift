import Foundation
import simd

/// Bounds-safe reader for ARKit mesh vertex buffers.
/// All arithmetic is overflow-checked, and every load is copied out immediately.
enum ARMeshVertexReader {
    struct Source {
        var count: Int
        var stride: Int
        var offset: Int
        var bufferLength: Int
    }

    static func canRead(_ source: Source) -> Bool {
        guard source.count > 0,
              source.stride >= 12,
              source.offset >= 0,
              source.bufferLength >= 12 else {
            return false
        }
        return byteIndex(source, vertex: 0) != nil
    }

    static func byteIndex(_ source: Source, vertex: Int) -> Int? {
        guard vertex >= 0, vertex < source.count else { return nil }
        let (scaled, overflowMul) = source.stride.multipliedReportingOverflow(by: vertex)
        guard !overflowMul else { return nil }
        let (index, overflowAdd) = source.offset.addingReportingOverflow(scaled)
        guard !overflowAdd, index >= 0 else { return nil }
        let (end, overflowEnd) = index.addingReportingOverflow(12)
        guard !overflowEnd, end <= source.bufferLength else { return nil }
        return index
    }

    static func readVertex(source: Source, vertex: Int, bytes: UnsafeRawPointer) -> SIMD3<Float>? {
        guard let index = byteIndex(source, vertex: vertex) else { return nil }
        var x: Float = 0
        var y: Float = 0
        var z: Float = 0
        memcpy(&x, bytes.advanced(by: index), 4)
        memcpy(&y, bytes.advanced(by: index + 4), 4)
        memcpy(&z, bytes.advanced(by: index + 8), 4)
        guard x.isFinite, y.isFinite, z.isFinite else { return nil }
        return SIMD3<Float>(x, y, z)
    }

    /// Copies a strided subset so callers never keep an ARKit buffer pointer.
    static func copyVertices(
        source: Source,
        bytes: UnsafeRawPointer?,
        maxSamples: Int
    ) -> [SIMD3<Float>] {
        guard let bytes, canRead(source), maxSamples > 0 else { return [] }
        let step = max(source.count / maxSamples, 1)
        var output: [SIMD3<Float>] = []
        output.reserveCapacity(min(maxSamples, source.count))
        var index = 0
        while index < source.count, output.count < maxSamples {
            if let point = readVertex(source: source, vertex: index, bytes: bytes) {
                output.append(point)
            }
            let (next, overflow) = index.addingReportingOverflow(step)
            if overflow { break }
            index = next
        }
        return output
    }

    static func selfCheck() -> Bool {
        let empty = Source(count: 0, stride: 12, offset: 0, bufferLength: 0)
        if canRead(empty) { return false }

        let malformed = Source(count: 4, stride: 4, offset: 0, bufferLength: 64)
        if canRead(malformed) { return false }

        let overflow = Source(count: Int.max, stride: Int.max, offset: 8, bufferLength: 64)
        if byteIndex(overflow, vertex: 3) != nil { return false }

        var packed = [Float](repeating: 0, count: 9)
        packed[0] = 0.1
        packed[1] = 0.2
        packed[2] = 0.3
        packed[3] = 1.1
        packed[4] = 1.2
        packed[5] = 1.3
        packed[6] = .nan
        packed[7] = 0
        packed[8] = 0
        let source = Source(count: 3, stride: 12, offset: 0, bufferLength: packed.count * 4)
        let copied: [SIMD3<Float>] = packed.withUnsafeBytes { raw in
            copyVertices(source: source, bytes: raw.baseAddress, maxSamples: 8)
        }
        guard copied.count == 2 else { return false }
        guard abs(copied[0].x - 0.1) < 0.0001, abs(copied[1].y - 1.2) < 0.0001 else { return false }

        let short = Source(count: 3, stride: 12, offset: 0, bufferLength: 20)
        let truncated: [SIMD3<Float>] = packed.withUnsafeBytes { raw in
            copyVertices(source: short, bytes: raw.baseAddress, maxSamples: 8)
        }
        return truncated.count == 1
    }
}
