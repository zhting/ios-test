import ARKit
import RealityKit
import SwiftUI
import UIKit

struct ARFireworkScreen: View {
    let onSwitchScene: () -> Void
    @StateObject private var session = FireworkSession()

    var body: some View {
        ZStack {
            ARFireworkViewContainer(session: session)
                .ignoresSafeArea()
            HandTrackingOverlay(
                cursorPoint: session.handDetected ? session.handIndicatorPoint : nil,
                gesture: session.handGesture,
                pinchHeld: session.pinchHeld
            )
            .allowsHitTesting(false)
            FireworkFlameOverlay(flamePoint: session.flamePoint)
            FireworkHUDView(
                statusText: session.statusText,
                sensorStatus: session.sensorStatus,
                slotCount: session.slotCount,
                readyCount: session.readyRocketCount,
                launchedTotal: session.launchedTotal,
                lidarSupported: session.lidarSupported,
                occlusionEnabled: session.occlusionEnabled,
                flameEnabled: session.flameDetectionEnabled,
                handGestureEnabled: session.handGestureEnabled,
                soundEnabled: session.soundEnabled,
                onSwitchScene: onSwitchScene,
                onAddRing: { session.addRealBottleRingAtCenter() },
                onMockTrio: { session.placeMockBottleTrio() },
                onLoadRockets: { session.loadAllEmptySlots() },
                onLaunchVolley: { session.launchVolley() },
                onClear: { session.clearSlots() },
                onToggleFlame: { session.toggleFlameDetection() },
                onToggleHand: { session.toggleHandGesture() },
                onToggleOcclusion: { session.toggleOcclusion() },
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

struct ARFireworkViewContainer: UIViewControllerRepresentable {
    @ObservedObject var session: FireworkSession

    func makeUIViewController(context: Context) -> ARFireworkViewController {
        ARFireworkViewController(session: session)
    }

    func updateUIViewController(_ uiViewController: ARFireworkViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: ARFireworkViewController, coordinator: ()) {
        uiViewController.session.shutdown()
    }
}

final class ARFireworkViewController: UIViewController {
    let session: FireworkSession
    private let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    init(session: FireworkSession) {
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

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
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

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: arView)
        session.handleTap(at: point)
    }
}
