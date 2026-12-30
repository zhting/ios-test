import SwiftUI

/// Simulator stand-in for the Hanfu dancer AR scene. USDZ files load only after
/// this scene is opened, matching the real-device lazy path.
struct SimulatorDancerPreviewView: View {
    let onSwitchScene: () -> Void

    @State private var isLocked = false
    @State private var occlusionEnabled = true
    @State private var playMode: DancerPlayMode = .auto
    @State private var handGestureEnabled = true
    @State private var assetsReady = false
    @State private var loadSummary = "正在加载古装舞姬…"
    private let lidarSupported = true

    var body: some View {
        ZStack {
            mockTabletop
                .ignoresSafeArea()
            DancerHUDView(
                statusText: statusText,
                isLocked: isLocked,
                canLock: assetsReady,
                handStatus: handGestureEnabled ? "手: 未检测到" : "手势: 关",
                occlusionEnabled: occlusionEnabled,
                lidarSupported: lidarSupported,
                modeTitle: playMode.hudTitle,
                lockEnabled: assetsReady,
                handGestureEnabled: handGestureEnabled,
                onLock: { isLocked = true },
                onRelock: { isLocked = false },
                onToggleOcclusion: { occlusionEnabled.toggle() },
                onCycleMode: { playMode = playMode.next() },
                onToggleHandGesture: { handGestureEnabled.toggle() },
                onSwitchScene: onSwitchScene
            )
        }
        .statusBarHidden(true)
        .task {
            let result = await HanfuAssetLoader.inspectAnimations()
            assetsReady = result.passed
            loadSummary = result.summary
        }
    }

    private var statusText: String {
        if !assetsReady {
            return loadSummary
        }
        if isLocked {
            return occlusionEnabled ? "古装舞姬已锁定 · 遮挡开" : "古装舞姬已锁定 · LiDAR 避障"
        }
        return "对准桌面点击固定平面"
    }

    private var mockTabletop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.18, green: 0.16, blue: 0.14),
                    Color(red: 0.30, green: 0.24, blue: 0.20)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 16) {
                Spacer()
                Text("模拟器预览")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Text("ARKit 需在 iPhone 13 Pro 等真机运行")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                Text(loadSummary)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(assetsReady ? Color.green.opacity(0.9) : Color.orange.opacity(0.9))
                    .accessibilityLabel(loadSummary)

                if isLocked {
                    mockDancer
                        .padding(.top, 8)
                } else {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.55), lineWidth: 2)
                        .frame(width: 54, height: 54)
                        .overlay(
                            Circle()
                                .strokeBorder(Color(red: 0.86, green: 0.72, blue: 0.48).opacity(0.8), lineWidth: 1)
                                .frame(width: 18, height: 18)
                        )
                        .padding(.top, 12)
                }
                Spacer()
                Spacer()
            }
        }
    }

    private var mockDancer: some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color(red: 0.18, green: 0.16, blue: 0.16))
                .frame(width: 16, height: 10)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(red: 0.90, green: 0.90, blue: 0.88))
                .frame(width: 28, height: 46)
            Ellipse()
                .fill(.black.opacity(0.28))
                .frame(width: 26, height: 6)
            Text(playMode == .dance ? "独舞中" : (playMode == .walk ? "桌面漫步中" : "自动漫步与独舞"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(16)
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
