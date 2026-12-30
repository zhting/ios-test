import SwiftUI

/// Simulator has no camera / ARKit hardware. This view mirrors the real HUD
/// so UI smoke-testing can run without launching an AR session.
struct SimulatorPreviewView: View {
    var onSwitchScene: () -> Void = {}
    @State private var isLocked = false
    @State private var actionEnabled = false
    @State private var occlusionEnabled = true
    @State private var soundEnabled = true
    @State private var droneAction = ""
    @State private var smokeSummary = "正在执行程序化资源自检…"
    @State private var smokePassed = false
    private let lidarSupported = true

    var body: some View {
        ZStack {
            mockTabletop
                .ignoresSafeArea()
            HUDView(
                statusText: statusText,
                isLocked: isLocked,
                canLock: true,
                actionEnabled: actionEnabled,
                occlusionEnabled: occlusionEnabled,
                soundEnabled: soundEnabled,
                lidarSupported: lidarSupported,
                onLock: {
                    isLocked = true
                    actionEnabled = true
                    droneAction = ""
                },
                onRelock: {
                    isLocked = false
                    actionEnabled = false
                    droneAction = ""
                },
                onToggleAction: { actionEnabled.toggle() },
                onToggleOcclusion: { occlusionEnabled.toggle() },
                onToggleSound: { soundEnabled.toggle() },
                onBomb: { droneAction = "无人机正在投弹" },
                onRoll: { droneAction = "无人机正在翻滚" },
                onStrafe: { droneAction = "无人机正在扫射" },
                onSwitchScene: onSwitchScene
            )
        }
        .statusBarHidden(true)
        .onAppear {
            let report = ProceduralSmokeTest.run()
            smokePassed = report.passed
            smokeSummary = report.summary
            if !report.passed {
                print(report.details.joined(separator: "\n"))
            }
        }
    }

    private var statusText: String {
        if isLocked {
            return occlusionEnabled ? "桌面已锁定 · 障碍物 0 处" : "桌面已锁定 · 障碍物 0 处 · 遮挡关"
        }
        return "对准桌面点击固定平面"
    }

    private var mockTabletop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.18, blue: 0.22),
                    Color(red: 0.28, green: 0.24, blue: 0.20)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 18) {
                Spacer()
                Text("模拟器预览")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Text("ARKit 需在 iPhone 13 Pro 等真机运行")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                Text(smokeSummary)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(smokePassed ? Color.green.opacity(0.9) : Color.orange.opacity(0.9))
                    .padding(.top, 4)

                if isLocked {
                    mockBattlefield
                        .padding(.top, 8)
                } else {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.55), lineWidth: 2)
                        .frame(width: 54, height: 54)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.cyan.opacity(0.7), lineWidth: 1)
                                .frame(width: 18, height: 18)
                        )
                        .padding(.top, 12)
                }
                Spacer()
                Spacer()
            }
        }
    }

    private var mockBattlefield: some View {
        VStack(spacing: 10) {
            Capsule()
                .fill(Color.white.opacity(0.85))
                .frame(width: 36, height: 8)
            HStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { _ in
                    soldierDot(Color(red: 0.28, green: 0.52, blue: 0.78))
                }
            }
            HStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { _ in
                    soldierDot(Color(red: 0.86, green: 0.32, blue: 0.22))
                }
            }
            Text(droneAction.isEmpty ? (actionEnabled ? "4v4 卡通小兵正在桌面交火并绕开桌沿" : "战斗已暂停") : droneAction)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(16)
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func soldierDot(_ color: Color) -> some View {
        VStack(spacing: 2) {
            Circle().fill(color).frame(width: 9, height: 9)
            RoundedRectangle(cornerRadius: 1).fill(color.opacity(0.9)).frame(width: 8, height: 14)
            Ellipse().fill(.black.opacity(0.22)).frame(width: 12, height: 3)
        }
    }
}

#Preview {
    SimulatorPreviewView()
}
