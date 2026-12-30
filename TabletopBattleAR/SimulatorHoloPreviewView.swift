import Combine
import SwiftUI
import UIKit

/// Interactive simulator preview that renders the real procedural holographic
/// projection canvas over a warm tabletop backdrop so all 3 tabs, beam deploy,
/// and spatial cast can be verified without ARKit camera hardware.
struct SimulatorHoloPreviewView: View {
    let onSwitchScene: () -> Void

    @State private var currentTab: HoloTab = .watch
    @State private var selectedChannelIndex = 0
    @State private var castedChannelIndex: Int? = nil
    @State private var isDeployed = true
    @State private var deployProgress: Float = 1.0
    @State private var tabTransitionFlash: Float = 0
    @State private var castPulse: Float = 0
    @State private var pinnedInSpace = false
    @State private var handGestureEnabled = true
    @State private var soundEnabled = true
    @State private var elapsed: Float = 0
    @State private var frameNumber = 419
    @State private var scanPoints: Float = 98_398
    @State private var panelImage: UIImage?
    @State private var castImage: UIImage?

    private let timer = Timer.publish(every: 1.0 / 20.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            // Warm wooden tabletop backdrop echoing the reference demo
            LinearGradient(
                colors: [
                    Color(red: 0.24, green: 0.14, blue: 0.08),
                    Color(red: 0.34, green: 0.20, blue: 0.11),
                    Color(red: 0.18, green: 0.10, blue: 0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 14) {
                Spacer(minLength: 92)

                if let castImage, castedChannelIndex != nil {
                    Image(uiImage: castImage)
                        .resizable()
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .frame(maxWidth: 340)
                        .shadow(color: Color(red: 0.50, green: 0.86, blue: 1.0).opacity(0.35), radius: 14)
                        .transition(.scale.combined(with: .opacity))
                }

                if let panelImage, deployProgress > 0.01 {
                    Image(uiImage: panelImage)
                        .resizable()
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .frame(maxWidth: 356)
                        .rotation3DEffect(
                            .degrees(Double(sin(elapsed * 0.9) * 8)),
                            axis: (x: 0.2, y: 1.0, z: 0.1)
                        )
                        .shadow(color: Color(red: 0.62, green: 0.88, blue: 1.0).opacity(0.28), radius: 12)
                }

                Text("模拟器预览 · 真机举起手掌即在手侧 3D 悬浮投影")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))

                Spacer(minLength: 140)
            }
            .padding(.horizontal, 14)

            HoloHUDView(
                statusText: statusCopy,
                handStatus: handGestureEnabled ? "手: 模拟张掌 (Vision)" : "手势: 关",
                currentTab: currentTab,
                isDeployed: isDeployed,
                hasCast: castedChannelIndex != nil,
                pinnedInSpace: pinnedInSpace,
                handGestureEnabled: handGestureEnabled,
                soundEnabled: soundEnabled,
                onSwitchScene: onSwitchScene,
                onToggleDeploy: { isDeployed.toggle() },
                onSelectTab: { tab in
                    isDeployed = true
                    currentTab = tab
                    tabTransitionFlash = 0.9
                    if tab == .scan { scanPoints = 0 }
                },
                onPrevChannel: {
                    isDeployed = true
                    currentTab = .watch
                    let count = HoloVideoChannel.catalog.count
                    selectedChannelIndex = (selectedChannelIndex - 1 + count) % count
                },
                onNextChannel: {
                    isDeployed = true
                    currentTab = .watch
                    selectedChannelIndex = (selectedChannelIndex + 1) % HoloVideoChannel.catalog.count
                },
                onCast: {
                    isDeployed = true
                    castedChannelIndex = selectedChannelIndex
                    castPulse = 1.0
                },
                onDismissCast: {
                    castedChannelIndex = nil
                    castImage = nil
                },
                onTogglePin: { pinnedInSpace.toggle() },
                onToggleHandGesture: { handGestureEnabled.toggle() },
                onToggleSound: { soundEnabled.toggle() }
            )
        }
        .statusBarHidden(true)
        .gesture(
            DragGesture(minimumDistance: 28)
                .onEnded { value in
                    let count = HoloVideoChannel.catalog.count
                    if value.translation.width < -28 {
                        selectedChannelIndex = (selectedChannelIndex + 1) % count
                    } else if value.translation.width > 28 {
                        selectedChannelIndex = (selectedChannelIndex - 1 + count) % count
                    }
                }
        )
        .onReceive(timer) { _ in
            stepPreview(dt: 0.05)
        }
    }

    private var statusCopy: String {
        let ch = HoloVideoChannel.catalog[selectedChannelIndex]
        if !isDeployed { return "点击展开或伸出手掌唤醒全息屏" }
        switch currentTab {
        case .watch: return "\(ch.title) · 挥手切台 / 捏合投屏"
        case .motion: return "姿态遥测 · 实时模拟三轴角速度"
        case .scan: return "手部点云 · 21 关节实时扫描"
        }
    }

    private func stepPreview(dt: Float) {
        elapsed += dt
        frameNumber += 1
        let target: Float = isDeployed ? 1 : 0
        if deployProgress < target {
            deployProgress = min(target, deployProgress + dt * 2.4)
        } else if deployProgress > target {
            deployProgress = max(target, deployProgress - dt * 3.0)
        }
        tabTransitionFlash = max(0, tabTransitionFlash - dt * 3.0)
        castPulse = max(0, castPulse - dt * 2.0)
        if currentTab == .scan && isDeployed && scanPoints < 98_398 {
            scanPoints = min(98_398, scanPoints + dt * 52_000)
        }

        var wave: [Float] = []
        wave.reserveCapacity(36)
        for i in 0..<36 {
            wave.append(0.18 + 0.55 * abs(sin(elapsed * 2.4 + Float(i) * 0.35)))
        }
        let telemetry = HoloMotionTelemetry(
            tiltDeg: sin(elapsed * 0.85) * 24,
            rollDeg: cos(elapsed * 0.65) * 32,
            turnDeg: sin(elapsed * 0.50) * 18,
            angularSpeedDegPerSec: 42 + abs(cos(elapsed * 1.4)) * 48,
            levelScore: 86 + sin(elapsed * 0.7) * 12,
            waveHistory: wave
        )
        let snapshot = HoloRenderSnapshot(
            tab: currentTab,
            selectedChannelIndex: selectedChannelIndex,
            castedChannelIndex: castedChannelIndex,
            deployProgress: deployProgress,
            tabTransitionFlash: tabTransitionFlash,
            castPulse: castPulse,
            elapsedTime: elapsed,
            frameNumber: frameNumber,
            tracked: true,
            pinnedInSpace: pinnedInSpace,
            activePose: .openPalm,
            telemetry: telemetry,
            scanPointsCount: Int(scanPoints),
            scanSweepProgress: (elapsed * 0.55).truncatingRemainder(dividingBy: 1.0),
            liveJoints: HandPoseLibrary.openPalm(),
            attachOnLeftEdge: true
        )
        if let cg = HoloCanvasRenderer.renderPanel(snapshot: snapshot) {
            panelImage = UIImage(cgImage: cg)
        }
        if let castIdx = castedChannelIndex,
           let castCG = HoloCanvasRenderer.renderCastScreen(channel: HoloVideoChannel.catalog[castIdx], elapsedTime: elapsed, openProgress: 1.0) {
            castImage = UIImage(cgImage: castCG)
        }
    }
}
