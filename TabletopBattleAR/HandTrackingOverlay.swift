import SwiftUI

struct HandTrackingOverlay: View {
    let cursorPoint: CGPoint?
    var gesture: HandGestureKind = .none
    var pinchHeld: Bool = false
    var slapFlashDirection: SlapSwipeDirection? = nil

    var body: some View {
        GeometryReader { _ in
            ZStack {
                if let cursorPoint {
                    Circle()
                        .fill(ringColor.opacity(0.28))
                        .frame(width: pinchHeld ? 34 : 26, height: pinchHeld ? 34 : 26)
                        .position(cursorPoint)
                    Circle()
                        .strokeBorder(ringColor.opacity(0.95), lineWidth: pinchHeld || gesture == .point ? 2.4 : 1.8)
                        .frame(width: pinchHeld ? 28 : 20, height: pinchHeld ? 28 : 20)
                        .position(cursorPoint)
                    Circle()
                        .fill(ringColor)
                        .frame(width: 6, height: 6)
                        .position(cursorPoint)
                }
                if let slapFlashDirection, let cursorPoint {
                    SlapFlashArc(direction: slapFlashDirection)
                        .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .frame(width: 46, height: 28)
                        .position(cursorPoint)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private var ringColor: Color {
        if slapFlashDirection != nil {
            return Color(red: 0.98, green: 0.28, blue: 0.28)
        }
        if pinchHeld || gesture == .pinch {
            return Color(red: 0.98, green: 0.72, blue: 0.22)
        }
        if gesture == .openPalm {
            return Color(red: 0.22, green: 0.86, blue: 0.52)
        }
        if gesture == .point {
            return Color(red: 0.28, green: 0.92, blue: 0.78)
        }
        return Color(red: 0.35, green: 0.86, blue: 0.98)
    }
}

struct HandStatusPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.black.opacity(0.50), in: Capsule())
            .overlay(
                Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
            )
    }
}

private struct SlapFlashArc: Shape {
    let direction: SlapSwipeDirection

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let start = direction == .leftToRight ? 200.0 : 20.0
        let end = direction == .leftToRight ? 340.0 : 160.0
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width, rect.height) * 0.48,
            startAngle: .degrees(start),
            endAngle: .degrees(end),
            clockwise: direction == .rightToLeft
        )
        return path
    }
}
