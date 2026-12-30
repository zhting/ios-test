import ARKit
import RealityKit
import SwiftUI
import UIKit

struct ARHoloScreen: View {
    let onSwitchScene: () -> Void
    @StateObject private var session = HoloSession()

    var body: some View {
        ZStack {
            ARHoloViewContainer(session: session)
                .ignoresSafeArea()
            HandTrackingOverlay(
                cursorPoint: session.handDetected ? session.handIndicatorPoint : nil,
                gesture: session.handGesture,
                pinchHeld: session.pinchHeld
            )
            .allowsHitTesting(false)
            HoloHUDView(
                statusText: session.statusText,
                handStatus: session.handStatus,
                currentTab: session.currentTab,
                isDeployed: session.isDeployed,
                hasCast: session.castedChannelIndex != nil,
                pinnedInSpace: session.pinnedInSpace,
                handGestureEnabled: session.handGestureEnabled,
                soundEnabled: session.soundEnabled,
                onSwitchScene: onSwitchScene,
                onToggleDeploy: { session.toggleDeploy() },
                onSelectTab: { session.selectTab($0) },
                onPrevChannel: { session.previousChannel() },
                onNextChannel: { session.nextChannel() },
                onCast: { session.castCurrentChannel() },
                onDismissCast: { session.dismissCast() },
                onTogglePin: { session.togglePinInSpace() },
                onToggleHandGesture: { session.toggleHandGesture() },
                onToggleSound: { session.toggleSound() }
            )
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onDisappear {
            session.shutdown()
        }
    }
}

struct ARHoloViewContainer: UIViewControllerRepresentable {
    @ObservedObject var session: HoloSession

    func makeUIViewController(context: Context) -> ARHoloViewController {
        ARHoloViewController(session: session)
    }

    func updateUIViewController(_ uiViewController: ARHoloViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: ARHoloViewController, coordinator: ()) {
        uiViewController.session.shutdown()
    }
}

final class ARHoloViewController: UIViewController {
    let session: HoloSession
    private let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    init(session: HoloSession) {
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

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let translation = gesture.translation(in: arView)
        session.handleScreenSwipe(dx: translation.x)
    }
}
