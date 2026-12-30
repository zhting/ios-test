import CoreGraphics
import Foundation
import simd

enum HoloSelfCheck {
    static func run() -> (passed: Bool, details: [String]) {
        var details: [String] = []
        var passed = true

        func check(_ name: String, _ ok: Bool) {
            details.append("\(ok ? "OK" : "FAIL") \(name)")
            if !ok { passed = false }
        }

        // 1. Pose classification checks (replaces physical remote buttons)
        let open = HandPoseLibrary.openPalm()
        let victory = HoloHandPoseClassifier.victoryPose()
        let pinch = HandPoseLibrary.pinch()
        let fist = HoloHandPoseClassifier.fistPose()
        check("holo classifies open palm", HoloHandPoseClassifier.classify(open, pinchEngaged: false) == .openPalm)
        check("holo classifies victory pose", HoloHandPoseClassifier.classify(victory, pinchEngaged: false) == .victory)
        check("holo classifies pinch pose", HoloHandPoseClassifier.classify(pinch, pinchEngaged: true) == .pinch)
        check("holo classifies fist pose", HoloHandPoseClassifier.classify(fist, pinchEngaged: false) == .fist)

        // 2. Gesture state machine: deploy -> swipe channel -> cycle tab -> cast -> retract
        var engine = HoloGestureEngine()
        let viewport = CGSize(width: 390, height: 844)
        var openSample = TrackedHandSample()
        openSample.detected = true
        openSample.joints2D = open
        openSample.gesture = .openPalm
        openSample.palmScreen = CGPoint(x: 120, y: 420)

        var deployedSeen = false
        for _ in 0..<12 {
            let cmds = engine.update(sample: openSample, viewport: viewport, dt: 0.03, pinnedInSpace: false)
            if cmds.contains(.deploy) { deployedSeen = true }
        }
        check("holo gesture deploys on open palm", deployedSeen && engine.deployed)

        // Swipe right -> nextChannel
        openSample.palmScreen = CGPoint(x: 240, y: 420)
        let swipeCmds = engine.update(sample: openSample, viewport: viewport, dt: 0.06, pinnedInSpace: false)
        check("holo gesture swipes next channel", swipeCmds.contains(.nextChannel))

        // Hold victory -> cycleTab
        var victorySample = TrackedHandSample()
        victorySample.detected = true
        victorySample.joints2D = victory
        var tabSwitched = false
        for _ in 0..<14 {
            let cmds = engine.update(sample: victorySample, viewport: viewport, dt: 0.03, pinnedInSpace: false)
            if cmds.contains(.cycleTab) { tabSwitched = true }
        }
        check("holo victory pose cycles tabs", tabSwitched)

        // Pinch -> castCurrent
        var pinchSample = TrackedHandSample()
        pinchSample.detected = true
        pinchSample.joints2D = pinch
        pinchSample.pinchHeld = true
        let castCmds = engine.update(sample: pinchSample, viewport: viewport, dt: 0.03, pinnedInSpace: false)
        check("holo pinch triggers cast", castCmds.contains(.castCurrent))

        // Fist hold -> retract
        var fistSample = TrackedHandSample()
        fistSample.detected = true
        fistSample.joints2D = fist
        var retracted = false
        for _ in 0..<18 {
            let cmds = engine.update(sample: fistSample, viewport: viewport, dt: 0.03, pinnedInSpace: false)
            if cmds.contains(.retract) { retracted = true }
        }
        check("holo fist hold retracts projection", retracted && !engine.deployed)

        // 3. Renderer produces valid translucent textures for all 3 tabs + cast screen
        for tab in HoloTab.allCases {
            let snap = HoloRenderSnapshot(
                tab: tab,
                selectedChannelIndex: 0,
                castedChannelIndex: 0,
                deployProgress: 1.0,
                tabTransitionFlash: 0,
                castPulse: 0,
                elapsedTime: 1.5,
                frameNumber: 419,
                tracked: true,
                pinnedInSpace: false,
                activePose: .openPalm,
                telemetry: engine.telemetry,
                scanPointsCount: 98_398,
                scanSweepProgress: 0.45,
                liveJoints: open,
                attachOnLeftEdge: true
            )
            let img = HoloCanvasRenderer.renderPanel(snapshot: snap)
            check("holo renders \(tab.title) panel", img != nil && img!.width == HoloCanvasRenderer.panelWidth && img!.height == HoloCanvasRenderer.panelHeight)
        }

        let castImg = HoloCanvasRenderer.renderCastScreen(channel: HoloVideoChannel.catalog[0], elapsedTime: 1.2, openProgress: 1.0)
        check("holo renders spatial cast screen", castImg != nil && castImg!.width == HoloCanvasRenderer.castWidth)
        check("holo audio buffers ready", HoloAudioEngine.smokeTestBuffers())

        return (passed, details)
    }
}
