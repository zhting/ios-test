import ARKit
import RealityKit
import SwiftUI
import UIKit

struct ARSlapScreen: View {
    let onSwitchScene: () -> Void
    @StateObject private var session = SlapSession()

    var body: some View {
        ZStack {
            ARSlapViewContainer(session: session)
                .ignoresSafeArea()
            HandTrackingOverlay(
                cursorPoint: session.handDetected ? session.handIndicatorPoint : nil,
                gesture: session.handGesture,
                pinchHeld: session.pinchHeld,
                slapFlashDirection: session.slapFlashDirection
            )
            .allowsHitTesting(false)
            SlapHUDView(
                statusText: session.statusText,
                isLocked: session.isLocked,
                canLock: session.hasPlaneHit && session.assetsReady,
                handStatus: session.handStatus,
                handGestureEnabled: session.handGestureEnabled,
                soundEnabled: session.soundEnabled,
                handOcclusionEnabled: session.handOcclusionEnabled,
                onLock: { session.lockIfPossible() },
                onRelock: { session.relock() },
                onToggleHandGesture: { session.toggleHandGesture() },
                onToggleSound: { session.toggleSound() },
                onToggleHandOcclusion: { session.toggleHandOcclusion() },
                onReset: { session.resetBust() },
                onSwitchScene: onSwitchScene
            )
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onDisappear {
            session.shutdown()
        }
    }
}

struct SlapHandOverlay: View {
    let handPoint: CGPoint?

    var body: some View {
        GeometryReader { _ in
            if let handPoint {
                Circle()
                    .strokeBorder(Color.white.opacity(0.55), lineWidth: 1.4)
                    .frame(width: 18, height: 18)
                    .position(handPoint)
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

struct ARSlapViewContainer: UIViewControllerRepresentable {
    @ObservedObject var session: SlapSession

    func makeUIViewController(context: Context) -> ARSlapViewController {
        ARSlapViewController(session: session)
    }

    func updateUIViewController(_ uiViewController: ARSlapViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: ARSlapViewController, coordinator: ()) {
        uiViewController.session.shutdown()
    }
}

final class ARSlapViewController: UIViewController {
    let session: SlapSession
    private let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    private var panStart: CGPoint = .zero

    init(session: SlapSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        arView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(arView)
        NSLayoutConstraint.activate([
            arView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            arView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            arView.topAnchor.constraint(equalTo: view.topAnchor),
            arView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        session.attach(arView: arView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        arView.addGestureRecognizer(tap)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        arView.addGestureRecognizer(pan)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        session.startAfterInterfaceAppears()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.shutdown()
    }

    @objc private func handleTap() {
        session.lockIfPossible()
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: arView)
        switch gesture.state {
        case .began:
            panStart = point
        case .ended, .cancelled:
            let translation = gesture.translation(in: arView)
            let velocity = gesture.velocity(in: arView)
            session.handleScreenSwipe(start: panStart, translation: translation, velocity: velocity)
        default:
            break
        }
    }
}
