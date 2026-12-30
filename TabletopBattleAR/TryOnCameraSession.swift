import AVFoundation
import CoreVideo
import UIKit

protocol TryOnCameraSessionDelegate: AnyObject {
    func tryOnCameraSession(_ session: TryOnCameraSession, didOutput pixelBuffer: CVPixelBuffer)
}

final class TryOnCameraSession: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    weak var delegate: TryOnCameraSessionDelegate?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "tryon.camera.session")
    private let videoQueue = DispatchQueue(label: "tryon.camera.video")
    private let output = AVCaptureVideoDataOutput()
    private(set) var position: AVCaptureDevice.Position = .back
    private(set) var isRunning = false
    private var configured = false

    var isFrontCamera: Bool { position == .front }

    func start(position: AVCaptureDevice.Position = .back) {
        sessionQueue.async { [weak self] in
            self?.configureIfNeeded(position: position)
            guard let self, !self.session.isRunning else { return }
            self.session.startRunning()
            self.isRunning = self.session.isRunning
        }
    }

    func switchCamera() {
        let next: AVCaptureDevice.Position = position == .back ? .front : .back
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let wasRunning = self.session.isRunning
            if wasRunning { self.session.stopRunning() }
            self.rebuildInput(position: next)
            if wasRunning { self.session.startRunning() }
            self.isRunning = self.session.isRunning
        }
    }

    func stop() {
        sessionQueue.sync {
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning {
                session.stopRunning()
            }
            session.beginConfiguration()
            session.inputs.forEach { session.removeInput($0) }
            session.outputs.forEach { session.removeOutput($0) }
            session.commitConfiguration()
            configured = false
            isRunning = false
            position = .back
        }
    }

    private func configureIfNeeded(position: AVCaptureDevice.Position) {
        if configured {
            if self.position != position {
                rebuildInput(position: position)
            }
            output.setSampleBufferDelegate(self, queue: videoQueue)
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720
        rebuildInputLocked(position: position)
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        if session.canAddOutput(output) {
            session.addOutput(output)
        }
        applyConnectionSettings()
        session.commitConfiguration()
        output.setSampleBufferDelegate(self, queue: videoQueue)
        configured = true
    }

    private func rebuildInput(position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        rebuildInputLocked(position: position)
        applyConnectionSettings()
        session.commitConfiguration()
    }

    private func rebuildInputLocked(position: AVCaptureDevice.Position) {
        session.inputs.forEach { session.removeInput($0) }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)
        self.position = position
    }

    private func applyConnectionSettings() {
        guard let connection = output.connection(with: .video) else { return }
        if connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
        if connection.isVideoMirroringSupported {
            connection.isVideoMirrored = position == .front
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        delegate?.tryOnCameraSession(self, didOutput: pixelBuffer)
    }
}
