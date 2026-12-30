import SwiftUI

struct Woman360HUDView: View {
    let statusText: String
    let isLocked: Bool
    let canLock: Bool
    let angleDegrees: Int
    let loadedFrameCount: Int
    let framesReady: Bool
    let modeTitle: String
    let reverseDirection: Bool
    let onLock: () -> Void
    let onRelock: () -> Void
    let onToggleMode: () -> Void
    let onToggleDirection: () -> Void
    let onResetHeading: () -> Void
    let onSwitchScene: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.top, 10)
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
            Text(framesReady ? "已就绪 60/60 · 视角 \(angleDegrees)°" : "加载中 \(loadedFrameCount)/60")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.black.opacity(0.48), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                )
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        if isLocked {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    hudButton("重新固定", action: onRelock)
                    hudButton("重置朝向", action: onResetHeading)
                }
                HStack(spacing: 8) {
                    hudButton("模式: \(modeTitle)", emphasized: true, action: onToggleMode)
                    hudButton(reverseDirection ? "方向: 反" : "方向: 正", emphasized: reverseDirection, action: onToggleDirection)
                }
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    hudButton("模式: \(modeTitle)", emphasized: true, action: onToggleMode)
                    hudButton(reverseDirection ? "方向: 反" : "方向: 正", emphasized: reverseDirection, action: onToggleDirection)
                }
                Button(action: onLock) {
                    Text("固定平面")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 220)
                        .padding(.vertical, 13)
                        .background(
                            (canLock ? Color(red: 0.72, green: 0.22, blue: 0.36) : Color.gray.opacity(0.55)),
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
