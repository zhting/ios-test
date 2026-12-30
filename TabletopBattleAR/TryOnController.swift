import AVFoundation
import Combine
import CoreVideo
import UIKit

final class TryOnController: NSObject, ObservableObject, TryOnCameraSessionDelegate {
    @Published var previewImage: UIImage?
    @Published var statusText = "请将上半身对准镜头"
    @Published var usingFrontCamera = false
    @Published var showOriginal = false
    @Published var outfit: TryOnOutfit = .suit
    @Published var fitScale: CGFloat = 1.0
    @Published var cameraDenied = false
    @Published var personLocked = false

    private let camera = TryOnCameraSession()
    private let vision = TryOnVisionPipeline()
    private let compositor = TryOnCompositor()
    private var started = false
    private let stateLock = NSLock()
    private var currentOutfit: TryOnOutfit = .suit
    private var currentShowOriginal = false
    private var currentFitScale: CGFloat = 1
    private let compositeQueue = DispatchQueue(label: "tryon.composite")

    override init() {
        super.init()
        camera.delegate = self
        TryOnOutfitFactory.preloadAll()
    }

    func start() {
        guard !started else { return }
        started = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            cameraDenied = true
            statusText = "需要相机权限以进行人物换装"
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.camera.start(position: .back)
                        self.usingFrontCamera = false
                    } else {
                        self.cameraDenied = true
                        self.statusText = "需要相机权限以进行人物换装"
                    }
                }
            }
        default:
            camera.start(position: .back)
            usingFrontCamera = false
        }
    }

    func stop() {
        started = false
        camera.stop()
        vision.reset()
        compositor.reset()
        previewImage = nil
        personLocked = false
        TryOnOutfitFactory.releaseCache()
    }

    func toggleCamera() {
        camera.switchCamera()
        usingFrontCamera.toggle()
        vision.reset()
        personLocked = false
        statusText = "请将上半身对准镜头"
    }

    func toggleOriginal() {
        showOriginal.toggle()
        stateLock.lock()
        currentShowOriginal = showOriginal
        stateLock.unlock()
    }

    func selectOutfit(_ outfit: TryOnOutfit) {
        self.outfit = outfit
        showOriginal = false
        stateLock.lock()
        currentOutfit = outfit
        currentShowOriginal = false
        stateLock.unlock()
    }

    func updateFitScale(_ scale: CGFloat) {
        fitScale = scale
        stateLock.lock()
        currentFitScale = scale
        stateLock.unlock()
    }

    func tryOnCameraSession(_ session: TryOnCameraSession, didOutput pixelBuffer: CVPixelBuffer) {
        vision.submit(pixelBuffer) { [weak self] result in
            self?.handle(pixelBuffer: pixelBuffer, result: result)
        }
    }

    private func handle(pixelBuffer: CVPixelBuffer, result: TryOnVisionResult) {
        stateLock.lock()
        let outfit = currentOutfit
        let showOriginal = currentShowOriginal
        let fitScale = currentFitScale
        stateLock.unlock()

        let solution: TryOnPoseSolution?
        if let pose = result.pose {
            solution = TryOnPoseSolver.solve(pose, fitScale: fitScale, sleeved: outfit.hasSleeves)
        } else {
            solution = nil
        }

        DispatchQueue.main.async { [weak self] in
            self?.personLocked = solution != nil
            self?.statusText = solution == nil ? "请将上半身对准镜头" : "已锁定人物 · 换装中"
        }

        let mask = result.mask
        compositeQueue.async { [weak self] in
            guard let self else { return }
            let image = self.compositor.compositePixelBuffer(
                pixelBuffer,
                maskBuffer: mask,
                solution: solution,
                outfit: outfit,
                showOriginal: showOriginal,
                fitScale: 1
            )
            guard let image else { return }
            let uiImage = UIImage(cgImage: image)
            DispatchQueue.main.async {
                self.previewImage = uiImage
            }
        }
    }
}
