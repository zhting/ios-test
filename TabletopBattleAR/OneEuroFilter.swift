import CoreGraphics
import Foundation
import simd

/// Adaptive low-pass filter: stable when still, low lag when moving fast.
struct OneEuroFilter1D {
    var minCutoff: Float
    var beta: Float
    var dCutoff: Float

    private var initialized = false
    private var lastValue: Float = 0
    private var lastDerivative: Float = 0
    private var lastTime: Float = 0

    init(minCutoff: Float = 1.0, beta: Float = 0.02, dCutoff: Float = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    mutating func reset() {
        initialized = false
        lastValue = 0
        lastDerivative = 0
        lastTime = 0
    }

    mutating func filter(_ value: Float, timestamp: Float) -> Float {
        guard value.isFinite else { return lastValue }
        if !initialized {
            initialized = true
            lastValue = value
            lastDerivative = 0
            lastTime = timestamp
            return value
        }
        let dt = max(timestamp - lastTime, 1.0 / 120.0)
        let derivative = (value - lastValue) / dt
        let edx = lowPass(derivative, previous: lastDerivative, alpha: Self.alpha(cutoff: dCutoff, dt: dt))
        let cutoff = minCutoff + beta * abs(edx)
        let filtered = lowPass(value, previous: lastValue, alpha: Self.alpha(cutoff: cutoff, dt: dt))
        lastValue = filtered
        lastDerivative = edx
        lastTime = timestamp
        return filtered
    }

    private func lowPass(_ value: Float, previous: Float, alpha: Float) -> Float {
        alpha * value + (1 - alpha) * previous
    }

    static func alpha(cutoff: Float, dt: Float) -> Float {
        let tau = 1 / (2 * Float.pi * max(cutoff, 0.0001))
        return 1 / (1 + tau / max(dt, 0.0001))
    }
}

struct OneEuroFilter2D {
    var x: OneEuroFilter1D
    var y: OneEuroFilter1D

    init(minCutoff: Float = 1.0, beta: Float = 0.015, dCutoff: Float = 1.0) {
        x = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        y = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    mutating func reset() {
        x.reset()
        y.reset()
    }

    mutating func filter(_ point: CGPoint, timestamp: Float) -> CGPoint {
        CGPoint(
            x: CGFloat(x.filter(Float(point.x), timestamp: timestamp)),
            y: CGFloat(y.filter(Float(point.y), timestamp: timestamp))
        )
    }
}

struct OneEuroFilter3D {
    var x: OneEuroFilter1D
    var y: OneEuroFilter1D
    var z: OneEuroFilter1D

    init(minCutoff: Float = 1.15, beta: Float = 0.35, dCutoff: Float = 1.0) {
        x = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        y = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        z = OneEuroFilter1D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    mutating func reset() {
        x.reset()
        y.reset()
        z.reset()
    }

    mutating func filter(_ value: SIMD3<Float>, timestamp: Float) -> SIMD3<Float> {
        SIMD3<Float>(
            x.filter(value.x, timestamp: timestamp),
            y.filter(value.y, timestamp: timestamp),
            z.filter(value.z, timestamp: timestamp)
        )
    }
}
