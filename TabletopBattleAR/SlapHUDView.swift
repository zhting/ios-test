import SwiftUI

struct SlapHUDView: View {
    let statusText: String
    let isLocked: Bool
    let canLock: Bool
    var handStatus: String = "手: 未检测到"
    var handGestureEnabled: Bool = true
    var soundEnabled: Bool = true
    var handOcclusionEnabled: Bool = true
    let onLock: () -> Void
    let onRelock: () -> Void
    var onToggleHandGesture: () -> Void = {}
    var onToggleSound: () -> Void = {}
    var onToggleHandOcclusion: () -> Void = {}
    var onReset: () -> Void = {}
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
                    hudButton("重置", action: onReset)
                }
                HStack(spacing: 8) {
                    hudButton(handGestureEnabled ? "手势: 开" : "手势: 关", emphasized: handGestureEnabled, action: onToggleHandGesture)
                    hudButton(soundEnabled ? "音效: 开" : "音效: 关", emphasized: soundEnabled, action: onToggleSound)
                }
                hudButton(handOcclusionEnabled ? "手遮挡: 开" : "手遮挡: 关", emphasized: handOcclusionEnabled, action: onToggleHandOcclusion)
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    hudButton(handGestureEnabled ? "手势: 开" : "手势: 关", emphasized: handGestureEnabled, action: onToggleHandGesture)
                    hudButton(soundEnabled ? "音效: 开" : "音效: 关", emphasized: soundEnabled, action: onToggleSound)
                }
                hudButton(handOcclusionEnabled ? "手遮挡: 开" : "手遮挡: 关", emphasized: handOcclusionEnabled, action: onToggleHandOcclusion)
                Button(action: onLock) {
                    Text("固定平面")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 220)
                        .padding(.vertical, 13)
                        .background(
                            (canLock ? Color(red: 0.86, green: 0.42, blue: 0.32) : Color.gray.opacity(0.55)),
                            in: Capsule()
                        )
                }
                .disabled(!canLock)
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
