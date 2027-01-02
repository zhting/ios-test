import Combine
import SwiftUI

/// Interactive 2D simulator preview of the MR bottle fireworks scene showing
/// three glass bottles, cyan mouth rings, red/violet/cyan festival rockets,
/// fuse sparks, launch trails, and overhead star bursts.
struct SimulatorFireworkPreviewView: View {
    let onSwitchScene: () -> Void

    private struct SimSpark: Identifiable {
        let id = UUID()
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var color: Color
        var age: CGFloat = 0
        var life: CGFloat = 1.0
        var size: CGFloat = 5
    }

    @State private var slots: [FireworkSlotState] = [
        FireworkSlotState(id: 0, style: .crimsonGold, bottleMouthWorld: SIMD3<Float>(-0.12, 0.23, 0), hasVirtualBottle: true),
        FireworkSlotState(id: 1, style: .violetStar, bottleMouthWorld: SIMD3<Float>(0.00, 0.165, 0), hasVirtualBottle: true),
        FireworkSlotState(id: 2, style: .cyanBurst, bottleMouthWorld: SIMD3<Float>(0.12, 0.195, 0), hasVirtualBottle: true)
    ]
    @State private var sparks: [SimSpark] = []
    @State private var launchedTotal = 0
    @State private var flameEnabled = true
    @State private var handEnabled = true
    @State private var occlusionEnabled = true
    @State private var soundEnabled = true
    @State private var pulse: CGFloat = 0

    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.11, green: 0.10, blue: 0.13),
                    Color(red: 0.18, green: 0.15, blue: 0.14),
                    Color(red: 0.24, green: 0.19, blue: 0.16)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let floorY = h * 0.78

                ZStack {
                    // Sparks & firework bursts layer
                    Canvas { context, _ in
                        for sp in sparks {
                            let alpha = max(0, 1 - sp.age / sp.life)
                            let r = sp.size * (0.4 + 0.6 * alpha)
                            let rect = CGRect(x: sp.x - r, y: sp.y - r, width: r * 2, height: r * 2)
                            context.fill(Path(ellipseIn: rect), with: .color(sp.color.opacity(alpha)))
                        }
                    }

                    // Three bottles & rockets
                    ForEach(Array(slots.enumerated()), id: \.element.id) { idx, slot in
                        let bx = w * (0.28 + CGFloat(idx) * 0.22)
                        let bottleH: CGFloat = idx == 0 ? 115 : (idx == 1 ? 82 : 98)
                        let mouthY = floorY - bottleH

                        // Bottle silhouette
                        RoundedRectangle(cornerRadius: 10)
                            .fill(bottleColor(idx).opacity(0.45))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.22), lineWidth: 1))
                            .frame(width: 34, height: bottleH)
                            .position(x: bx, y: floorY - bottleH * 0.5)

                        if case .emptyRing = slot.phase {
                            Ellipse()
                                .strokeBorder(Color(red: 0.24, green: 0.96, blue: 0.72), lineWidth: 2.2)
                                .frame(width: 28, height: 12)
                                .scaleEffect(0.95 + 0.08 * sin(pulse * 5))
                                .position(x: bx, y: mouthY - 4)
                                .onTapGesture {
                                    _ = slots[idx].loadRocket()
                                }
                        } else if case .cooldown = slot.phase {
                            EmptyView()
                        } else {
                            let lift = CGFloat(slot.rocketOffsetY) * 260
                            let ry = mouthY - 46 - lift
                            rocketBadge(style: slot.style, showTarget: slot.phase == .ready)
                                .scaleEffect(CGFloat(slot.rocketScale))
                                .position(x: bx, y: ry)
                                .onTapGesture {
                                    _ = slots[idx].ignite()
                                }
                        }
                    }
                }
                .onReceive(timer) { _ in
                    stepSim(width: w, floorY: floorY)
                }
            }
            .ignoresSafeArea()

            FireworkHUDView(
                statusText: statusCopy,
                sensorStatus: "模拟器预览 · 点击任意火箭或连发齐射",
                slotCount: slots.count,
                readyCount: readyCount,
                launchedTotal: launchedTotal,
                lidarSupported: true,
                occlusionEnabled: occlusionEnabled,
                flameEnabled: flameEnabled,
                handGestureEnabled: handEnabled,
                soundEnabled: soundEnabled,
                onSwitchScene: onSwitchScene,
                onAddRing: { loadAll() },
                onMockTrio: { loadAll() },
                onLoadRockets: { loadAll() },
                onLaunchVolley: { igniteAll() },
                onClear: { resetAll() },
                onToggleFlame: { flameEnabled.toggle() },
                onToggleHand: { handEnabled.toggle() },
                onToggleOcclusion: { occlusionEnabled.toggle() },
                onToggleSound: { soundEnabled.toggle() }
            )
        }
        .statusBarHidden(true)
        .onAppear { loadAll() }
    }

    private var readyCount: Int {
        slots.reduce(0) { $0 + ($1.phase == .ready ? 1 : 0) }
    }

    private var statusCopy: String {
        if readyCount > 0 {
            return "\(readyCount) 支烟花就绪 · 点按火箭或连发齐射"
        }
        return "\(slots.count) 个瓶口就绪 · 点「装填火箭」"
    }

    private func loadAll() {
        for i in slots.indices {
            _ = slots[i].loadRocket()
        }
    }

    private func igniteAll() {
        if readyCount == 0 { loadAll() }
        for i in slots.indices {
            _ = slots[i].ignite()
        }
    }

    private func resetAll() {
        for i in slots.indices {
            slots[i].phase = .emptyRing
            slots[i].rocketOffsetY = 0
        }
        sparks.removeAll()
    }

    private func stepSim(width: CGFloat, floorY: CGFloat) {
        let dt: Float = 1.0 / 30.0
        pulse += CGFloat(dt)

        for i in slots.indices {
            let bx = width * (0.28 + CGFloat(i) * 0.22)
            let bottleH: CGFloat = i == 0 ? 115 : (i == 1 ? 82 : 98)
            let mouthY = floorY - bottleH

            let ev = slots[i].step(dt: dt)
            switch slots[i].phase {
            case .igniting:
                for _ in 0..<2 {
                    sparks.append(SimSpark(
                        x: bx + 22,
                        y: mouthY - 36,
                        vx: CGFloat.random(in: -45...45),
                        vy: CGFloat.random(in: -80...10),
                        color: .orange,
                        life: 0.35,
                        size: 3.5
                    ))
                }
            case .launching:
                let lift = CGFloat(slots[i].rocketOffsetY) * 260
                sparks.append(SimSpark(
                    x: bx + CGFloat.random(in: -4...4),
                    y: mouthY - 12 - lift,
                    vx: CGFloat.random(in: -18...18),
                    vy: CGFloat.random(in: 30...90),
                    color: Color(slots[i].style.primaryColor),
                    life: 0.45,
                    size: 5
                ))
            default:
                break
            }

            if case .launched = ev {
                launchedTotal += 1
            } else if case .exploded(_, let style) = ev {
                let burstY = max(120, mouthY - 46 - CGFloat(slots[i].targetApexHeight) * 220)
                let palette = style.burstPalette.map { Color($0) }
                for k in 0..<44 {
                    let a = (CGFloat(k) / 44.0) * .pi * 2
                    let spd = CGFloat.random(in: 65...170)
                    sparks.append(SimSpark(
                        x: bx,
                        y: burstY,
                        vx: cos(a) * spd,
                        vy: sin(a) * spd,
                        color: palette[k % palette.count],
                        life: CGFloat.random(in: 0.85...1.35),
                        size: CGFloat.random(in: 4...7)
                    ))
                }
            }
        }

        let cdt = CGFloat(dt)
        for i in sparks.indices {
            sparks[i].age += cdt
            sparks[i].x += sparks[i].vx * cdt
            sparks[i].y += sparks[i].vy * cdt
            sparks[i].vy += 120 * cdt
            sparks[i].vx *= 0.97
        }
        sparks.removeAll { $0.age >= $0.life }
    }

    private func bottleColor(_ index: Int) -> Color {
        switch index {
        case 0: return Color(red: 0.80, green: 0.88, blue: 0.94)
        case 1: return Color(red: 0.48, green: 0.28, blue: 0.14)
        default: return Color(red: 0.18, green: 0.50, blue: 0.26)
        }
    }

    private func rocketBadge(style: FireworkStyle, showTarget: Bool) -> some View {
        ZStack {
            VStack(spacing: 0) {
                Triangle()
                    .fill(Color(style.primaryColor))
                    .frame(width: 34, height: 28)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(style.primaryColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.black.opacity(0.45))
                            .frame(height: 16)
                            .overlay(Text("✦").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(style.accentColor)))
                    )
                    .frame(width: 24, height: 34)
                Rectangle()
                    .fill(Color(red: 0.94, green: 0.72, blue: 0.36))
                    .frame(width: 3, height: 32)
            }
            if showTarget {
                Circle()
                    .strokeBorder(Color.orange, lineWidth: 2)
                    .background(Circle().fill(Color.orange.opacity(0.25)))
                    .overlay(Text("+").font(.system(size: 10, weight: .bold)).foregroundStyle(.yellow))
                    .frame(width: 18, height: 18)
                    .offset(x: 24, y: 8)
            }
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
