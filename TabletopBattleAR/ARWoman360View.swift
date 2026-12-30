import ARKit
import RealityKit
import SwiftUI
import UIKit

struct ARWoman360Screen: View {
    let onSwitchScene: () -> Void
    @StateObject private var session = Woman360Session()

    var body: some View {
        ZStack {
            ARWoman360ViewContainer(session: session)
                .ignoresSafeArea()
            Woman360HUDView(
                statusText: session.statusText,
                isLocked: session.isLocked,
                canLock: session.hasPlaneHit,
                angleDegrees: session.displayedAngle,
                loadedFrameCount: session.loadedFrameCount,
                framesReady: session.framesReady,
                modeTitle: session.viewMode.hudTitle,
                reverseDirection: session.reverseDirection,
                onLock: { session.lockIfPossible() },
                onRelock: { session.relock() },
                onToggleMode: { session.toggleMode() },
                onToggleDirection: { session.toggleDirection() },
                onResetHeading: { session.resetHeading() },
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

struct ARWoman360ViewContainer: UIViewControllerRepresentable {
    @ObservedObject var session: Woman360Session

    func makeUIViewController(context: Context) -> ARWoman360ViewController {
        ARWoman360ViewController(session: session)
    }

    func updateUIViewController(_ uiViewController: ARWoman360ViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: ARWoman360ViewController, coordinator: ()) {
        uiViewController.session.shutdown()
    }
}

final class ARWoman360ViewController: UIViewController {
    let session: Woman360Session
    private let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    init(session: Woman360Session) {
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
