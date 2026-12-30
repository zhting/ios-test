import CoreVideo
import Foundation
import Vision

struct TryOnVisionResult {
    var pose: TryOnPose?
    var mask: CVPixelBuffer?
    var imageSize: CGSize
}

final class TryOnVisionPipeline {
    private let queue = DispatchQueue(label: "tryon.vision.serial")
    private let poseRequest = VNDetectHumanBodyPoseRequest()
    private let segmentationRequest: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    private var busy = false
    private var smoothed: TryOnPose?
    private let lock = NSLock()

    func reset() {
        lock.lock()
        smoothed = nil
        busy = false
        lock.unlock()
    }

    func submit(_ pixelBuffer: CVPixelBuffer, completion: @escaping (TryOnVisionResult) -> Void) {
        lock.lock()
        if busy {
            lock.unlock()
            return
        }
        busy = true
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let size = CGSize(width: width, height: height)
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            var pose: TryOnPose?
            var mask: CVPixelBuffer?
            do {
                try handler.perform([self.poseRequest, self.segmentationRequest])
                if let observation = self.poseRequest.results?.first {
                    let raw = TryOnPoseSolver.pose(from: observation, imageSize: size)
                    self.lock.lock()
                    let filtered = TryOnPoseSolver.ema(self.smoothed, current: raw)
                    self.smoothed = filtered
                    self.lock.unlock()
                    pose = filtered
                } else {
                    self.lock.lock()
                    self.smoothed = nil
                    self.lock.unlock()
                }
                mask = self.segmentationRequest.results?.first?.pixelBuffer
            } catch {
                pose = nil
                mask = nil
            }
            let result = TryOnVisionResult(pose: pose, mask: mask, imageSize: size)
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
            completion(result)
        }
    }
}
