import SwiftUI

struct FireworkHUDView: View {
    let statusText: String
    let sensorStatus: String
    let slotCount: Int
    let readyCount: Int
    let launchedTotal: Int
    let lidarSupported: Bool
    let occlusionEnabled: Bool
    let flameEnabled: Bool
    let handGestureEnabled: Bool
    let soundEnabled: Bool
    let onSwitchScene: () -> Void
    let onAddRing: () -> Void
    let onMockTrio: () -> Void
    let onLoadRockets: () -> Void
    let onLaunchVolley: () -> Void
    let onClear: () -> Void
    let onToggleFlame: () -> Void
    let onToggleHand: () -> Void
    let onToggleOcclusion: () -> Void
    let onToggleSound: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.top, 10)
            HStack(spacing: 8) {
                HandStatusPill(text: sensorStatus)
                if launchedTotal > 0 {
                    HandStatusPill(text: "已绽放 \(launchedTotal) 枚")
                }
            }
            .padding(.top, 8)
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
                    Capsule().strokeBorder(Color(red: 1.0, green: 0.66, blue: 0.24).opacity(0.42), lineWidth: 0.8)
                )
            Spacer(minLength: 0)
            Color.clear.frame(width: 66, height: 1)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                hudButton("放瓶口环", action: onAddRing)
                hudButton("模拟三瓶", emphasized: slotCount == 0, action: onMockTrio)
                hudButton("装填火箭", emphasized: slotCount > 0 && readyCount == 0, action: onLoadRockets)
                hudButton("连发齐射", emphasized: readyCount > 0, accentOrange: true, action: onLaunchVolley)
            }
            HStack(spacing: 7) {
                hudButton(flameEnabled ? "真火焰: 开" : "真火焰: 关", emphasized: flameEnabled, action: onToggleFlame)
                hudButton(handGestureEnabled ? "手势: 开" : "手势: 关", emphasized: handGestureEnabled, action: onToggleHand)
                if lidarSupported {
                    hudButton(occlusionEnabled ? "遮挡: 开" : "遮挡: 关", emphasized: occlusionEnabled, action: onToggleOcclusion)
                }
                hudButton(soundEnabled ? "音效: 开" : "音效: 关", emphasized: soundEnabled, action: onToggleSound)
                if slotCount > 0 {
                    hudButton("清空", action: onClear)
                }
            }
        }
    }

    private func hudButton(
        _ title: String,
        emphasized: Bool = false,
        accentOrange: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let fill: Color
        if accentOrange && emphasized {
            fill = Color(red: 0.94, green: 0.36, blue: 0.16).opacity(0.76)
        } else if emphasized {
            fill = Color(red: 0.22, green: 0.80, blue: 0.62).opacity(0.38)
        } else {
            fill = Color.black.opacity(0.48)
        }
        return Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(fill, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        (emphasized ? Color.white.opacity(0.45) : Color.white.opacity(0.16)),
                        lineWidth: 0.7
                    )
                )
        }
        .buttonStyle(.plain)
    }
}

struct FireworkFlameOverlay: View {
    let flamePoint: CGPoint?

    var body: some View {
        GeometryReader { _ in
            if let pt = flamePoint {
                ZStack {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.62, blue: 0.14).opacity(0.30))
                        .frame(width: 44, height: 44)
                    Circle()
                        .strokeBorder(Color(red: 1.0, green: 0.84, blue: 0.26), lineWidth: 2.2)
                        .frame(width: 30, height: 30)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                }
                .position(pt)
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}
