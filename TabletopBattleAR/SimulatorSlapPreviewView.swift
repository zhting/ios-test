import SwiftUI

/// Simulator stand-in for the slap AR scene. The USDZ is inspected only after
/// this scene opens. RealityKit's simulator renderer cannot draw this skinned
/// bust, so the locked preview stays on the HUD and the real model is placed
/// by the device AR session.
struct SimulatorSlapPreviewView: View {
    let onSwitchScene: () -> Void

    @State private var isLocked = false
    @State private var handGestureEnabled = true
    @State private var soundEnabled = true
    @State private var handOcclusionEnabled = true
    @State private var statusText = "正在加载半身模型…"
    @State private var combo = 0
    @State private var assetsReady = false
    @State private var loadSummary = "正在加载半身模型…"

    var body: some View {
        ZStack {
            mockTabletop
                .ignoresSafeArea()
            SlapHUDView(
                statusText: statusText,
                isLocked: isLocked,
                canLock: assetsReady,
                handStatus: handGestureEnabled ? "手: 未检测到" : "手势: 关",
                handGestureEnabled: handGestureEnabled,
                soundEnabled: soundEnabled,
                handOcclusionEnabled: handOcclusionEnabled,
                onLock: {
                    guard assetsReady else { return }
                    isLocked = true
                    statusText = "左右滑动即可扇耳光"
                },
                onRelock: {
                    isLocked = false
                    combo = 0
                    statusText = assetsReady ? "对准桌面点击固定平面" : loadSummary
                },
                onToggleHandGesture: { handGestureEnabled.toggle() },
                onToggleSound: { soundEnabled.toggle() },
                onToggleHandOcclusion: { handOcclusionEnabled.toggle() },
                onReset: {
                    combo = 0
                    statusText = isLocked ? "左右滑动即可扇耳光" : (assetsReady ? "对准桌面点击固定平面" : loadSummary)
                },
                onSwitchScene: onSwitchScene
            )
        }
        .statusBarHidden(true)
        .task {
            let result = await SlapBustAssetLoader.inspect()
            assetsReady = result.passed
            loadSummary = result.summary
            if !isLocked {
                statusText = result.passed ? "对准桌面点击固定平面" : result.summary
            }
        }
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { _ in
                    guard isLocked else { return }
                    combo += 1
                    statusText = combo >= 2 ? "清脆一巴掌！连击 x\(combo)" : "清脆一巴掌！"
                }
        )
    }

    private var mockTabletop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.20, green: 0.16, blue: 0.14),
                    Color(red: 0.32, green: 0.24, blue: 0.20)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 16) {
                Spacer()
                Text("模拟器预览")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Text("写实半身像需在 iPhone 13 Pro 等真机放入桌面")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                Text(loadSummary)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(assetsReady ? Color.green.opacity(0.9) : Color.orange.opacity(0.9))

                if isLocked {
                    Text(combo > 0 ? "已记录滑动扇耳光 x\(combo)" : "模型已就绪，左右滑动可扇耳光")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.top, 8)
                } else {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.55), lineWidth: 2)
                        .frame(width: 54, height: 54)
                        .overlay(
                            Circle()
                                .strokeBorder(Color(red: 0.96, green: 0.62, blue: 0.42).opacity(0.85), lineWidth: 1)
                                .frame(width: 18, height: 18)
                        )
                        .padding(.top, 12)
                }
                Spacer()
                Spacer()
            }
        }
    }
}
