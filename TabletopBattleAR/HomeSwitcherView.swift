import SwiftUI

enum AppSceneKind: String, Identifiable {
    case home
    case battlefield
    case dancer
    case slap
    case woman360
    case tryOn
    case holoCast
    case fireworks

    var id: String { rawValue }
}

struct HomeSwitcherView: View {
    let onPickBattlefield: () -> Void
    let onPickDancer: () -> Void
    let onPickSlap: () -> Void
    let onPickWoman360: () -> Void
    let onPickTryOn: () -> Void
    let onPickHoloCast: () -> Void
    let onPickFireworks: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.08, blue: 0.11),
                    Color(red: 0.13, green: 0.12, blue: 0.16),
                    Color(red: 0.18, green: 0.14, blue: 0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                Spacer(minLength: 12)
                VStack(spacing: 8) {
                    Text("桌面 AR")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("选择桌面场景，或打开人物换装")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.62))
                }

                VStack(spacing: 10) {
                    sceneCard(
                        title: "桌面战场",
                        subtitle: "4v4 卡通小兵与无人机，锁定桌面后依托障碍交火",
                        accent: Color(red: 0.28, green: 0.78, blue: 0.96),
                        action: onPickBattlefield
                    )
                    sceneCard(
                        title: "古装舞姬",
                        subtitle: "汉服舞者在锁定桌面上漫步，并表演古典舞",
                        accent: Color(red: 0.86, green: 0.72, blue: 0.48),
                        action: onPickDancer
                    )
                    sceneCard(
                        title: "解压扇耳光",
                        subtitle: "写实肩上半身像，左右挥手或滑屏即可扇耳光",
                        accent: Color(red: 0.96, green: 0.48, blue: 0.38),
                        action: onPickSlap
                    )
                    sceneCard(
                        title: "女性360视频",
                        subtitle: "绿幕抠像立在桌面，绕圈即可切换全身视角",
                        accent: Color(red: 0.78, green: 0.28, blue: 0.42),
                        action: onPickWoman360
                    )
                    sceneCard(
                        title: "人物换装",
                        subtitle: "对准镜头里的人物，实时试穿西装、汉服、战甲、卫衣和礼服",
                        accent: Color(red: 0.42, green: 0.72, blue: 0.96),
                        action: onPickTryOn
                    )
                    sceneCard(
                        title: "全息掌投",
                        subtitle: "伸手在掌侧展开悬浮全息屏，手势切台、看姿态点云并一键空间投屏",
                        accent: Color(red: 0.54, green: 0.88, blue: 1.0),
                        action: onPickHoloCast
                    )
                    sceneCard(
                        title: "瓶焰烟花",
                        subtitle: "瓶口插上冲天火箭，用打火机真火焰、手势或点按引燃升空绽放",
                        accent: Color(red: 1.0, green: 0.56, blue: 0.24),
                        action: onPickFireworks
                    )
                }
                .padding(.horizontal, 22)

                Spacer(minLength: 12)
                Text("桌面场景请对准桌面，人物换装请把上半身对准镜头")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.bottom, 28)
            }
            }
        }
        .statusBarHidden(true)
    }

    private func sceneCard(title: String, subtitle: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(accent.opacity(0.22))
                    .frame(width: 52, height: 52)
                    .overlay(
                        Circle()
                            .fill(accent)
                            .frame(width: 14, height: 14)
                    )
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.62))
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

#Preview {
    HomeSwitcherView(onPickBattlefield: {}, onPickDancer: {}, onPickSlap: {}, onPickWoman360: {}, onPickTryOn: {}, onPickHoloCast: {}, onPickFireworks: {})
}
