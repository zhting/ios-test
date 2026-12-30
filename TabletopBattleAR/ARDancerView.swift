import ARKit
import RealityKit
import SwiftUI
import UIKit

struct ARDancerScreen: View {
    let onSwitchScene: () -> Void
    @StateObject private var session = DancerSession()

    var body: some View {
        ZStack {
            ARDancerViewContainer(session: session)
                .ignoresSafeArea()
            HandTrackingOverlay(
                cursorPoint: session.handDetected ? session.handIndicatorPoint : nil,
                gesture: session.handGesture,
                pinchHeld: session.pinchHeld
            )
            DancerHUDView(
                statusText: session.statusText,
                isLocked: session.isLocked,
                canLock: session.hasPlaneHit,
                handStatus: session.handStatus,
                occlusionEnabled: session.occlusionEnabled,
                lidarSupported: session.lidarSupported || HandOcclusionSupport.personSegmentationSupported,
                modeTitle: session.playMode.hudTitle,
                lockEnabled: session.assetsReady,
                handGestureEnabled: session.handGestureEnabled,
                onLock: { session.lockIfPossible() },
                onRelock: { session.relock() },
                onToggleOcclusion: { session.toggleOcclusion() },
                onCycleMode: { session.cycleMode() },
                onToggleHandGesture: { session.toggleHandGesture() },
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

struct HandIndicatorOverlay: View {
    let handPoint: CGPoint?
    let pinchPoint: CGPoint?

    var body: some View {
        GeometryReader { _ in
            ZStack {
                if let handPoint {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.55), lineWidth: 1.4)
                        .frame(width: 18, height: 18)
                        .position(handPoint)
                }
                if let pinchPoint {
                    Circle()
                        .strokeBorder(Color(red: 0.55, green: 0.90, blue: 0.78).opacity(0.8), lineWidth: 1.6)
                        .frame(width: 26, height: 26)
                        .position(pinchPoint)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

struct ARDancerViewContainer: UIViewControllerRepresentable {
    @ObservedObject var session: DancerSession

    func makeUIViewController(context: Context) -> ARDancerViewController {
        ARDancerViewController(session: session)
    }

    func updateUIViewController(_ uiViewController: ARDancerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: ARDancerViewController, coordinator: ()) {
        uiViewController.session.shutdown()
    }
}

final class ARDancerViewController: UIViewController {
    let session: DancerSession
    private let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    init(session: DancerSession) {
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
}
