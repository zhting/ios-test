import SwiftUI

struct DancerHUDView: View {
    let statusText: String
    let isLocked: Bool
    let canLock: Bool
    var handStatus: String = "手: 未检测到"
    let occlusionEnabled: Bool
    let lidarSupported: Bool
    let modeTitle: String
    var lockEnabled: Bool = true
    var handGestureEnabled: Bool = true
    let onLock: () -> Void
    let onRelock: () -> Void
    let onToggleOcclusion: () -> Void
    let onCycleMode: () -> Void
    var onToggleHandGesture: () -> Void = {}
    let onSwitchScene: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.top, 10)
            HandStatusPill(text: handStatus)
                .padding(.top, 8)
            Spacer()
            bottomBar
                .padding(.bottom, 18)
        }
        .padding(.horizontal, 16)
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
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.48), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.6)
                )
            Spacer(minLength: 0)
            Color.clear.frame(width: 72, height: 1)
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        if isLocked {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    hudButton("重新固定", action: onRelock)
                    if lidarSupported {
                        hudButton(occlusionEnabled ? "遮挡: 开" : "遮挡: 关", emphasized: occlusionEnabled, action: onToggleOcclusion)
                    }
                }
                HStack(spacing: 8) {
                    hudButton("模式: \(modeTitle)", emphasized: true, action: onCycleMode)
                    hudButton(handGestureEnabled ? "手势: 开" : "手势: 关", emphasized: handGestureEnabled, action: onToggleHandGesture)
                }
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    if lidarSupported {
                        hudButton(occlusionEnabled ? "遮挡: 开" : "遮挡: 关", emphasized: occlusionEnabled, action: onToggleOcclusion)
                    }
                    hudButton(handGestureEnabled ? "手势: 开" : "手势: 关", emphasized: handGestureEnabled, action: onToggleHandGesture)
                }
                Button(action: onLock) {
                    Text("固定平面")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 220)
                        .padding(.vertical, 13)
                        .background(
                            (canLock && lockEnabled ? Color(red: 0.72, green: 0.52, blue: 0.28) : Color.gray.opacity(0.55)),
                            in: Capsule()
                        )
                }
                .disabled(!(canLock && lockEnabled))
            }
        }
    }

    private func hudButton(_ title: String, emphasized: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    (emphasized ? Color.white.opacity(0.22) : Color.black.opacity(0.48)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                )
        }
    }
}
