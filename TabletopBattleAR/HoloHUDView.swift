import SwiftUI

struct HoloHUDView: View {
    let statusText: String
    let handStatus: String
    let currentTab: HoloTab
    let isDeployed: Bool
    let hasCast: Bool
    let pinnedInSpace: Bool
    let handGestureEnabled: Bool
    let soundEnabled: Bool
    let onSwitchScene: () -> Void
    let onToggleDeploy: () -> Void
    let onSelectTab: (HoloTab) -> Void
    let onPrevChannel: () -> Void
    let onNextChannel: () -> Void
    let onCast: () -> Void
    let onDismissCast: () -> Void
    let onTogglePin: () -> Void
    let onToggleHandGesture: () -> Void
    let onToggleSound: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.top, 10)
            HandStatusPill(text: handStatus)
                .padding(.top, 8)
            gestureLegend
                .padding(.top, 6)
            Spacer()
            bottomBar
                .padding(.bottom, 18)
        }
        .padding(.horizontal, 14)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: onSwitchScene) {
                Text("切换场景")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.48), in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                    )
            }
            Spacer(minLength: 0)
            Text(statusText)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(.black.opacity(0.50), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(Color(red: 0.56, green: 0.86, blue: 1.0).opacity(0.32), lineWidth: 0.8)
                )
            Spacer(minLength: 0)
            Color.clear.frame(width: 66, height: 1)
        }
    }

    private var gestureLegend: some View {
        Text("张掌展开 · 挥手切台 · ✌️切页 · 👌投屏 · ✊收起")
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(Color(red: 0.80, green: 0.92, blue: 1.0).opacity(0.84))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.black.opacity(0.36), in: Capsule())
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            // Mode selector tabs (01 WATCH / 02 MOTION / 03 SCAN)
            HStack(spacing: 6) {
                ForEach(HoloTab.allCases) { tab in
                    hudButton(
                        "\(tab.indexLabel) \(tab.title)",
                        emphasized: isDeployed && currentTab == tab,
                        action: { onSelectTab(tab) }
                    )
                }
            }

            // Channel browse + Cast actions
            HStack(spacing: 8) {
                hudButton("上一台", action: onPrevChannel)
                hudButton(hasCast ? "更新投屏" : "空间投屏", emphasized: true, action: onCast)
                hudButton("下一台", action: onNextChannel)
                if hasCast {
                    hudButton("收大屏", action: onDismissCast)
                }
            }

            // Utility toggles
            HStack(spacing: 8) {
                hudButton(isDeployed ? "收起" : "展开", emphasized: isDeployed, action: onToggleDeploy)
                hudButton(pinnedInSpace ? "已定住" : "随手", emphasized: pinnedInSpace, action: onTogglePin)
                hudButton(handGestureEnabled ? "手势: 开" : "手势: 关", emphasized: handGestureEnabled, action: onToggleHandGesture)
                hudButton(soundEnabled ? "音效: 开" : "音效: 关", emphasized: soundEnabled, action: onToggleSound)
            }
        }
    }

    private func hudButton(_ title: String, emphasized: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    (emphasized ? Color(red: 0.36, green: 0.74, blue: 0.96).opacity(0.42) : Color.black.opacity(0.48)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        (emphasized ? Color(red: 0.72, green: 0.92, blue: 1.0).opacity(0.65) : Color.white.opacity(0.16)),
                        lineWidth: 0.7
                    )
                )
        }
        .buttonStyle(.plain)
    }
}
