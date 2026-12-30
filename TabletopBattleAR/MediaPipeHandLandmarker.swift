import CoreVideo
import Foundation
import UIKit
import simd

#if canImport(MediaPipeTasksVision)
import MediaPipeTasksCommon
import MediaPipeTasksVision
#endif

struct MediaPipeHandObservation {
    var detected = false
    var joints2D: HandJoints2D?
    var worldJoints: HandWorldJoints?
    var timestampMs: Int = 0
}

/// Lazy MediaPipe Hand Landmarker. Created only when a gesture scene starts.
final class MediaPipeHandLandmarker {
    static let shared = MediaPipeHandLandmarker()

    private let lock = NSLock()
    private var prepared = false
    private var available = false
    private var lastTimestampMs = 0
    private var retainCount = 0
    var onObservation: ((MediaPipeHandObservation) -> Void)?

    #if canImport(MediaPipeTasksVision)
    private var landmarker: HandLandmarker?
    #endif

    var isAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return available
    }

    static var modelBundled: Bool {
        Bundle.main.path(forResource: "hand_landmarker", ofType: "task") != nil
    }

    func retainEngine() {
        lock.lock()
        retainCount += 1
        lock.unlock()
        prepareIfNeeded()
    }

    func prepareIfNeeded() {
        lock.lock()
        if prepared {
            lock.unlock()
            return
        }
        prepared = true
        lock.unlock()

        #if canImport(MediaPipeTasksVision)
        guard let modelPath = Bundle.main.path(forResource: "hand_landmarker", ofType: "task") else {
            setAvailable(false)
            return
        }
        do {
            let created = try makeLandmarker(modelPath: modelPath, delegate: .gpu)
            lock.lock()
            landmarker = created
            available = true
            lock.unlock()
        } catch {
            do {
                let created = try makeLandmarker(modelPath: modelPath, delegate: .cpu)
                lock.lock()
                landmarker = created
                available = true
                lock.unlock()
            } catch {
                setAvailable(false)
            }
        }
        #else
        setAvailable(false)
        #endif
    }

    func resetStream() {
        lock.lock()
        lastTimestampMs = 0
        lock.unlock()
    }

    @discardableResult
    func detectAsync(pixelBuffer: CVPixelBuffer, timestampMs: Int) -> Int? {
        #if canImport(MediaPipeTasksVision)
        lock.lock()
        let landmarker = self.landmarker
        let ready = available
        var stamp = timestampMs
        if stamp <= lastTimestampMs {
            stamp = lastTimestampMs + 1
        }
        lastTimestampMs = stamp
        lock.unlock()
        guard ready, let landmarker else { return nil }
        do {
            let image = try MPImage(pixelBuffer: pixelBuffer, orientation: .right)
            try landmarker.detectAsync(image: image, timestampInMilliseconds: stamp)
            return stamp
        } catch {
            return nil
        }
        #else
        _ = pixelBuffer
        _ = timestampMs
        return nil
        #endif
    }

    func shutdown() {
        lock.lock()
        retainCount = max(0, retainCount - 1)
        if retainCount > 0 {
            lock.unlock()
            return
        }
        #if canImport(MediaPipeTasksVision)
        landmarker = nil
        #endif
        available = false
        prepared = false
        lastTimestampMs = 0
        onObservation = nil
        lock.unlock()
    }

    #if canImport(MediaPipeTasksVision)
    private func makeLandmarker(modelPath: String, delegate: MediaPipeTasksCommon.Delegate) throws -> HandLandmarker {
        var options = HandLandmarkerOptions()
        options.baseOptions.modelAssetPath = modelPath
        options.baseOptions.delegate = delegate
        options.runningMode = .liveStream
        options.numHands = 1
        options.minHandDetectionConfidence = 0.45
        options.minHandPresenceConfidence = 0.45
        options.minTrackingConfidence = 0.45
        options.liveStreamResultHandler = { [weak self] result, timestamp in
            self?.handle(result: result, timestamp: timestamp)
        }
        return try HandLandmarker(options: options)
    }

    private func handle(result: Result<HandLandmarkerResult, Error>, timestamp: Int) {
        var observation = MediaPipeHandObservation()
        observation.timestampMs = timestamp
        guard case .success(let payload) = result,
              let first = payload.landmarks.first,
              first.count >= 21 else {
            onObservation?(observation)
            return
        }
        observation.detected = true
        observation.joints2D = Self.joints2D(from: first)
        if let world = payload.worldLandmarks.first, world.count >= 21 {
            observation.worldJoints = HandWorldJoints(points: world.map { SIMD3<Float>($0.x, $0.y, $0.z) })
        }
        onObservation?(observation)
    }

    private static func joints2D(from landmarks: [NormalizedLandmark]) -> HandJoints2D {
        func point(_ index: Int) -> SIMD2<Float> {
            SIMD2<Float>(landmarks[index].x, landmarks[index].y)
        }
        return HandJoints2D(
            wrist: point(0),
            thumbTip: point(4),
            thumbMP: point(2),
            indexTip: point(8),
            indexMCP: point(5),
            middleTip: point(12),
            middleMCP: point(9),
            ringTip: point(16),
            ringMCP: point(13),
            littleTip: point(20),
            littleMCP: point(17)
        )
    }
    #endif

    private func setAvailable(_ value: Bool) {
        lock.lock()
        available = value
        lock.unlock()
    }
}
