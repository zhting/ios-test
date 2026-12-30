import ARKit
import RealityKit
import SwiftUI
import UIKit

struct ARBattleScreen: View {
    let onSwitchScene: () -> Void
    @StateObject private var session = BattleSession()

    var body: some View {
        ZStack {
            ARViewContainer(session: session)
                .ignoresSafeArea()
            HUDView(
                statusText: session.statusText,
                isLocked: session.isLocked,
                canLock: session.hasPlaneHit,
                actionEnabled: session.actionEnabled,
                occlusionEnabled: session.occlusionEnabled,
                soundEnabled: session.soundEnabled,
                lidarSupported: session.lidarSupported,
                onLock: { session.lockIfPossible() },
                onRelock: { session.relock() },
                onToggleAction: { session.toggleAction() },
                onToggleOcclusion: { session.toggleOcclusion() },
                onToggleSound: { session.toggleSound() },
                onBomb: { session.dropBomb() },
                onRoll: { session.barrelRoll() },
                onStrafe: { session.strafeRun() },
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

struct ARViewContainer: UIViewControllerRepresentable {
    @ObservedObject var session: BattleSession

    func makeUIViewController(context: Context) -> ARBattleViewController {
        ARBattleViewController(session: session)
    }

    func updateUIViewController(_ uiViewController: ARBattleViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: ARBattleViewController, coordinator: ()) {
        uiViewController.session.shutdown()
    }
}

final class ARBattleViewController: UIViewController {
    let session: BattleSession
    private let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    init(session: BattleSession) {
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
