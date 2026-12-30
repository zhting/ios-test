import ARKit
import CoreVideo
import Foundation
import UIKit
import Vision
import simd

#if canImport(MediaPipeTasksVision)
import MediaPipeTasksCommon
import MediaPipeTasksVision
#endif

enum HandLandmarkSpace {
    case visionBottomLeft
    case mediaPipeTopLeft
}

struct TrackedHandSample {
    var detected = false
    var joints2D: HandJoints2D?
    var gesture: HandGestureKind = .none
    var pinchHeld = false
    var thumbWorld: SIMD3<Float>?
    var indexWorld: SIMD3<Float>?
    var palmWorld: SIMD3<Float>?
    var pinchWorld: SIMD3<Float>?
    var indexScreen: CGPoint?
    var pinchScreen: CGPoint?
    var palmScreen: CGPoint?
    var cursorScreen: CGPoint?
    var usedMediaPipe = false
    var detectorName = "Vision"
    var occluderPose: HandOccluderPose?
}

/// Apple Vision hand pose on ARKit `420f` frames. MediaPipe is not used for live
/// AR ingest because `MPImage(pixelBuffer:)` rejects `kCVPixelFormatType_420YpCbCr8BiPlanarFullRange`.
final class HandInteractionTracker {
    private let queue = DispatchQueue(label: "com.zhting.tabletopbattlear.hand", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var enabled = false
    private var lastSubmit: CFTimeInterval = 0
    private let visionInterval: CFTimeInterval = 1.0 / 60.0
    private var pinch = PinchHysteresis()
    private var viewportSize = CGSize(width: 390, height: 844)
    private var fallbackDepth: Float = 0.45
    private var filterTime: Float = 0
    private var pinchFilter = OneEuroFilter3D()
    private var palmFilter = OneEuroFilter3D()
    private var thumbFilter = OneEuroFilter3D()
    private var indexFilter = OneEuroFilter3D()
    private var occluderFilters = (0..<17).map { _ in OneEuroFilter3D(minCutoff: 1.35, beta: 0.42, dCutoff: 1.0) }
    private var cursorFilter = OneEuroFilter2D(minCutoff: 1.35, beta: 0.04, dCutoff: 1.0)
    private var pinchScreenFilter = OneEuroFilter2D(minCutoff: 1.35, beta: 0.04, dCutoff: 1.0)
    private var palmScreenFilter = OneEuroFilter2D(minCutoff: 1.35, beta: 0.04, dCutoff: 1.0)
    private var indexScreenFilter = OneEuroFilter2D(minCutoff: 1.35, beta: 0.04, dCutoff: 1.0)
    private let visionRequest: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        return request
    }()

    var onSample: ((TrackedHandSample) -> Void)?

    private struct FrameContext {
        var depthMap: CVPixelBuffer?
        var camera: ARCamera?
        var imageResolution: CGSize
        var viewportSize: CGSize
        var displayTransform: CGAffineTransform
        var fallbackDepth: Float
        var space: HandLandmarkSpace
    }

    func updateViewport(_ size: CGSize, fallbackDepth: Float) {
        lock.lock()
        viewportSize = size
        self.fallbackDepth = fallbackDepth
        lock.unlock()
    }

    func prepareEngineIfNeeded() {
        // Live tracking uses Vision only. MediaPipe stays unused for AR frames.
    }

    func setEnabled(_ on: Bool) {
        lock.lock()
        enabled = on
        if !on {
            pinch.reset()
            resetFilters()
        }
        lock.unlock()
        if !on {
            onSample?(TrackedHandSample())
        }
    }

    func shutdown() {
        setEnabled(false)
    }

    func submit(frame: ARFrame) {
        lock.lock()
        let viewportSize = self.viewportSize
        let fallbackDepth = self.fallbackDepth
        let shouldRun = enabled && !busy && viewportSize.width > 1 && viewportSize.height > 1
        let now = CACurrentMediaTime()
        if !shouldRun || now - lastSubmit < visionInterval {
            lock.unlock()
            return
        }
        lastSubmit = now
        busy = true
        lock.unlock()

        guard let imageCopy = Self.copyPixelBuffer(frame.capturedImage) else {
            finishBusy()
            return
        }
        let depthSource = frame.smoothedSceneDepth ?? frame.sceneDepth
        let depthCopy = depthSource.flatMap { Self.copyPixelBuffer($0.depthMap) }
        let camera = frame.camera
        let imageResolution = camera.imageResolution
        let displayTransform = frame.displayTransform(for: .portrait, viewportSize: viewportSize)
        let context = FrameContext(
            depthMap: depthCopy,
            camera: camera,
            imageResolution: imageResolution,
            viewportSize: viewportSize,
            displayTransform: displayTransform,
            fallbackDepth: fallbackDepth,
            space: .visionBottomLeft
        )

        queue.async { [weak self] in
            guard let self else { return }
            let sample = self.processVision(image: imageCopy, context: context)
            DispatchQueue.main.async {
                self.publish(sample)
            }
        }
    }

    /// Exact live ingest path used by tests: copy a `420f` buffer and run Vision.
    static func ingestVision(
        pixelBuffer: CVPixelBuffer,
        viewport: CGSize,
        displayTransform: CGAffineTransform
    ) -> (copiedFormat: OSType?, visionError: String?, sample: TrackedHandSample) {
        guard let copy = copyPixelBuffer(pixelBuffer) else {
            return (nil, "copyPixelBuffer failed", TrackedHandSample())
        }
        let format = CVPixelBufferGetPixelFormatType(copy)
        let tracker = HandInteractionTracker()
        let context = FrameContext(
            depthMap: nil,
            camera: nil,
            imageResolution: CGSize(
                width: CVPixelBufferGetWidth(copy),
                height: CVPixelBufferGetHeight(copy)
            ),
            viewportSize: viewport,
            displayTransform: displayTransform,
            fallbackDepth: 0.45,
            space: .visionBottomLeft
        )
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        let handler = VNImageRequestHandler(cvPixelBuffer: copy, orientation: .right, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return (format, error.localizedDescription, TrackedHandSample())
        }
        guard let observation = request.results?.first, let joints = readJoints(observation) else {
            return (format, nil, TrackedHandSample())
        }
        let sample = tracker.assembleSample(joints: joints, world: nil, context: context, usedMediaPipe: false)
        return (format, nil, sample)
    }

    static func mediaPipeRejects420f(_ pixelBuffer: CVPixelBuffer) -> Bool {
        #if canImport(MediaPipeTasksVision)
        do {
            _ = try MPImage(pixelBuffer: pixelBuffer, orientation: .right)
            return false
        } catch {
            return true
        }
        #else
        _ = pixelBuffer
        return true
        #endif
    }

    static func make420fPixelBuffer(width: Int = 1920, height: Int = 1440) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess else { return nil }
        return buffer
    }

    /// Stand-in for `ARFrame.displayTransform(for: .portrait)` that undoes the
    /// landscape-right capture rotation so oriented portrait points land 1:1.
    static let portraitStandInTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)

    static func portraitViewPoint(
        vision: SIMD2<Float>,
        viewport: CGSize,
        transform: CGAffineTransform = portraitStandInTransform
    ) -> CGPoint {
        viewPoint(fromVision: vision, transform: transform, viewport: viewport)
    }

    private func publish(_ sample: TrackedHandSample) {
        lock.lock()
        let stillEnabled = enabled
        busy = false
        lock.unlock()
        if stillEnabled {
            onSample?(sample)
        }
    }

    private func finishBusy() {
        lock.lock()
        busy = false
        lock.unlock()
    }

    private func processVision(image: CVPixelBuffer, context: FrameContext) -> TrackedHandSample {
        let handler = VNImageRequestHandler(cvPixelBuffer: image, orientation: .right, options: [:])
        do {
            try handler.perform([visionRequest])
        } catch {
            _ = pinch.update(ratio: nil, dt: 1.0 / 30.0)
            return TrackedHandSample()
        }
        guard let observation = visionRequest.results?.first, let joints = Self.readJoints(observation) else {
            _ = pinch.update(ratio: nil, dt: 1.0 / 30.0)
            return TrackedHandSample()
        }
        return assembleSample(joints: joints, world: nil, context: context, usedMediaPipe: false)
    }

    private func assembleSample(
        joints: HandJoints2D,
        world: HandWorldJoints?,
        context: FrameContext,
        usedMediaPipe: Bool
    ) -> TrackedHandSample {
        var sample = TrackedHandSample()
        sample.detected = true
        sample.joints2D = joints
        sample.usedMediaPipe = usedMediaPipe
        sample.detectorName = usedMediaPipe ? "MediaPipe" : "Vision"

        let pinchRatio = world?.pinchRatio ?? joints.pinchRatio
        let held = pinch.update(ratio: pinchRatio, dt: 1.0 / 30.0)
        sample.pinchHeld = held
        sample.gesture = HandGestureClassifier.classify(joints, pinchEngaged: held)

        let space = context.space
        let thumbOriented = Self.orientedPoint(joints.thumbTip, space: space)
        let indexOriented = Self.orientedPoint(joints.indexTip, space: space)
        let palmOriented = Self.orientedPoint(joints.palmCenter, space: space)
        let pinchOriented = Self.orientedPoint(joints.pinchMidpoint, space: space)

        filterTime += 1.0 / 30.0
        let indexScreen = indexScreenFilter.filter(
            Self.viewPoint(oriented: indexOriented, transform: context.displayTransform, viewport: context.viewportSize),
            timestamp: filterTime
        )
        let palmScreen = palmScreenFilter.filter(
            Self.viewPoint(oriented: palmOriented, transform: context.displayTransform, viewport: context.viewportSize),
            timestamp: filterTime
        )
        let pinchScreen = pinchScreenFilter.filter(
            Self.viewPoint(oriented: pinchOriented, transform: context.displayTransform, viewport: context.viewportSize),
            timestamp: filterTime
        )
        sample.indexScreen = indexScreen
        sample.pinchScreen = pinchScreen
        sample.palmScreen = palmScreen
        let cursorTarget: CGPoint
        switch sample.gesture {
        case .pinch:
            cursorTarget = pinchScreen
        case .point:
            cursorTarget = indexScreen
        default:
            cursorTarget = palmScreen
        }
        sample.cursorScreen = cursorFilter.filter(cursorTarget, timestamp: filterTime)

        if context.camera != nil {
            sample.thumbWorld = thumbFilter.filter(
                unproject(oriented: thumbOriented, context: context),
                timestamp: filterTime
            )
            sample.indexWorld = indexFilter.filter(
                unproject(oriented: indexOriented, context: context),
                timestamp: filterTime
            )
            sample.palmWorld = palmFilter.filter(
                unproject(oriented: palmOriented, context: context),
                timestamp: filterTime
            )
            sample.pinchWorld = pinchFilter.filter(
                unproject(oriented: pinchOriented, context: context),
                timestamp: filterTime
            )
            sample.occluderPose = makeOccluderPose(joints: joints, context: context)
        }
        _ = thumbOriented
        return sample
    }

    private func makeOccluderPose(joints: HandJoints2D, context: FrameContext) -> HandOccluderPose? {
        let points2D: [SIMD2<Float>] = [
            joints.palmCenter,
            joints.wrist,
            joints.thumbMP,
            joints.thumbTip,
            joints.indexMCP,
            joints.indexTip,
            joints.middleMCP,
            joints.middleTip,
            joints.ringMCP,
            joints.ringTip,
            joints.littleMCP,
            joints.littleTip,
            joints.thumbIP,
            joints.indexPIP,
            joints.middlePIP,
            joints.ringPIP,
            joints.littlePIP
        ]
        var world: [SIMD3<Float>] = []
        world.reserveCapacity(points2D.count)
        for (index, point) in points2D.enumerated() {
            let oriented = Self.orientedPoint(point, space: context.space)
            let filtered = occluderFilters[index].filter(unproject(oriented: oriented, context: context), timestamp: filterTime)
            world.append(filtered)
        }
        return HandOccluderPose(
            palm: world[0],
            wrist: world[1],
            bases: [world[2], world[4], world[6], world[8], world[10]],
            mids: [world[12], world[13], world[14], world[15], world[16]],
            tips: [world[3], world[5], world[7], world[9], world[11]]
        )
    }

    private func unproject(oriented: SIMD2<Float>, context: FrameContext) -> SIMD3<Float> {
        let captured = Self.capturedNormalized(fromOrientedTopLeft: oriented)
        if let depthMap = context.depthMap, let depth = Self.medianDepth(depthMap, normalized: captured) {
            if let camera = context.camera {
                return Self.worldPoint(
                    capturedNormalized: captured,
                    depth: depth,
                    camera: camera,
                    imageResolution: context.imageResolution
                )
            }
        }
        let depth = max(context.fallbackDepth, 0.12)
        guard let camera = context.camera else {
            return SIMD3<Float>(0, 0, -depth)
        }
        return Self.worldPoint(
            capturedNormalized: captured,
            depth: depth,
            camera: camera,
            imageResolution: context.imageResolution
        )
    }

    private func resetFilters() {
        pinchFilter.reset()
        palmFilter.reset()
        thumbFilter.reset()
        indexFilter.reset()
        for index in occluderFilters.indices {
            occluderFilters[index].reset()
        }
        cursorFilter.reset()
        pinchScreenFilter.reset()
        palmScreenFilter.reset()
        indexScreenFilter.reset()
        filterTime = 0
    }

    static func orientedPoint(_ point: SIMD2<Float>, space: HandLandmarkSpace) -> SIMD2<Float> {
        switch space {
        case .visionBottomLeft:
            return SIMD2<Float>(point.x, 1 - point.y)
        case .mediaPipeTopLeft:
            return point
        }
    }

    /// Portrait rear-camera `.right` top-left coords → captured landscape top-left.
    static func capturedNormalized(fromOrientedTopLeft oriented: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2<Float>(oriented.y, 1 - oriented.x)
    }

    static func capturedNormalized(fromVisionRight vision: SIMD2<Float>) -> SIMD2<Float> {
        capturedNormalized(fromOrientedTopLeft: orientedPoint(vision, space: .visionBottomLeft))
    }

    static func viewPoint(fromVision vision: SIMD2<Float>, transform: CGAffineTransform, viewport: CGSize) -> CGPoint {
        viewPoint(
            oriented: orientedPoint(vision, space: .visionBottomLeft),
            transform: transform,
            viewport: viewport
        )
    }

    static func viewPoint(oriented: SIMD2<Float>, transform: CGAffineTransform, viewport: CGSize) -> CGPoint {
        // displayTransform maps captured-image coordinates (landscape, origin top-left)
        // into the portrait ARView. Oriented landmarks must be rotated back first.
        let captured = capturedNormalized(fromOrientedTopLeft: oriented)
        let imagePoint = CGPoint(x: CGFloat(captured.x), y: CGFloat(captured.y))
        let viewNorm = imagePoint.applying(transform)
        return CGPoint(x: viewNorm.x * viewport.width, y: viewNorm.y * viewport.height)
    }

    static func worldPoint(
        capturedNormalized: SIMD2<Float>,
        depth: Float,
        camera: ARCamera,
        imageResolution: CGSize
    ) -> SIMD3<Float> {
        let width = Float(imageResolution.width)
        let height = Float(imageResolution.height)
        let u = capturedNormalized.x * width
        let v = capturedNormalized.y * height
        let intrinsics = camera.intrinsics
        let fx = intrinsics[0, 0]
        let fy = intrinsics[1, 1]
        let cx = intrinsics[2, 0]
        let cy = intrinsics[2, 1]
        let x = (u - cx) * depth / max(fx, 0.0001)
        let y = (cy - v) * depth / max(fy, 0.0001)
        let z = -depth
        let world = camera.transform * SIMD4<Float>(x, y, z, 1)
        return SIMD3<Float>(world.x, world.y, world.z)
    }

    static func medianDepth(_ depthMap: CVPixelBuffer, normalized: SIMD2<Float>) -> Float? {
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(depthMap) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(depthMap)
        let cx = min(max(Int(normalized.x * Float(width)), 0), width - 1)
        let cy = min(max(Int(normalized.y * Float(height)), 0), height - 1)
        var values: [Float] = []
        values.reserveCapacity(25)
        for dy in -2...2 {
            for dx in -2...2 {
                let x = cx + dx
                let y = cy + dy
                guard x >= 0, y >= 0, x < width, y < height else { continue }
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float32.self)
                let depth = Float(row[x])
                if depth.isFinite, depth > 0.08, depth < 2.4 {
                    values.append(depth)
                }
            }
        }
        guard !values.isEmpty else { return nil }
        values.sort()
        return values[values.count / 2]
    }

    static func copyPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        var copy: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, attrs as CFDictionary, &copy)
        guard status == kCVReturnSuccess, let copy else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        CVPixelBufferLockBaseAddress(copy, [])
        defer {
            CVPixelBufferUnlockBaseAddress(copy, [])
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
        }

        let planeCount = CVPixelBufferGetPlaneCount(pixelBuffer)
        if planeCount == 0 {
            guard let src = CVPixelBufferGetBaseAddress(pixelBuffer),
                  let dst = CVPixelBufferGetBaseAddress(copy) else { return nil }
            let srcRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            let dstRow = CVPixelBufferGetBytesPerRow(copy)
            let rowBytes = min(srcRow, dstRow)
            for y in 0..<height {
                memcpy(dst.advanced(by: y * dstRow), src.advanced(by: y * srcRow), rowBytes)
            }
        } else {
            for plane in 0..<planeCount {
                guard let src = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, plane),
                      let dst = CVPixelBufferGetBaseAddressOfPlane(copy, plane) else { return nil }
                let srcRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, plane)
                let dstRow = CVPixelBufferGetBytesPerRowOfPlane(copy, plane)
                let planeHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, plane)
                let rowBytes = min(srcRow, dstRow)
                for y in 0..<planeHeight {
                    memcpy(dst.advanced(by: y * dstRow), src.advanced(by: y * srcRow), rowBytes)
                }
            }
        }
        return copy
    }

    static func readJoints(_ observation: VNHumanHandPoseObservation) -> HandJoints2D? {
        func point(_ name: VNHumanHandPoseObservation.JointName, minimum: Float = 0.15) -> SIMD2<Float>? {
            guard let recognized = try? observation.recognizedPoint(name), recognized.confidence >= minimum else {
                return nil
            }
            return SIMD2<Float>(Float(recognized.location.x), Float(recognized.location.y))
        }
        guard
            let wrist = point(.wrist),
            let indexMCP = point(.indexMCP),
            let middleMCP = point(.middleMCP),
            let ringMCP = point(.ringMCP)
        else {
            return nil
        }
        let thumbMP = point(.thumbMP) ?? wrist
        let thumbTip = point(.thumbTip) ?? thumbMP
        let indexTip = point(.indexTip) ?? indexMCP
        let middleTip = point(.middleTip) ?? middleMCP
        let ringTip = point(.ringTip) ?? ringMCP
        let littleMCP = point(.littleMCP) ?? ringMCP
        let littleTip = point(.littleTip) ?? littleMCP
        return HandJoints2D(
            wrist: wrist,
            thumbTip: thumbTip,
            thumbMP: thumbMP,
            indexTip: indexTip,
            indexMCP: indexMCP,
            middleTip: middleTip,
            middleMCP: middleMCP,
            ringTip: ringTip,
            ringMCP: ringMCP,
            littleTip: littleTip,
            littleMCP: littleMCP
        )
    }
}

enum HandStatusCopy {
    static func text(
        enabled: Bool,
        sample: TrackedHandSample,
        swipeSpeed: Float? = nil
    ) -> String {
        if !enabled { return "手势: 关" }
        guard sample.detected else { return "手: 未检测到" }
        if let swipeSpeed, abs(swipeSpeed) >= 0.20 {
            return String(format: "手: 已追踪 (Vision) · 挥动速度 %.1f", abs(swipeSpeed))
        }
        switch sample.gesture {
        case .pinch:
            return "手: 已追踪 (Vision) · 捏合"
        case .openPalm:
            return "手: 已追踪 (Vision) · 张掌"
        case .point:
            return "手: 已追踪 (Vision) · 指向"
        default:
            return "手: 已追踪 (Vision)"
        }
    }
}
