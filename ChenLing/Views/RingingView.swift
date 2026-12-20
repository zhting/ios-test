import SwiftUI

struct RingingView: View {
    @Environment(AlarmStore.self) private var store
    let alarm: Alarm
    @State private var pulse = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(Theme.accentSoft)
                        .frame(width: pulse ? 220 : 180, height: pulse ? 220 : 180)
                    Circle()
                        .stroke(Theme.accent.opacity(0.5), lineWidth: 2)
                        .frame(width: 168, height: 168)
                    Image(systemName: "alarm.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(Theme.accent)
                }
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)

                VStack(spacing: 8) {
                    Text(alarm.timeText)
                        .font(.system(size: 64, weight: .thin, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()
                    Text(alarm.displayLabel)
                        .font(.title3)
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer()

                VStack(spacing: 12) {
                    Button {
                        store.snoozeRinging()
                    } label: {
                        Text("再睡 5 分钟")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .foregroundStyle(Theme.textPrimary)
                            .background(Theme.card, in: Capsule())
                    }
                    .accessibilityLabel("再睡 5 分钟")

                    Button {
                        store.dismissRinging()
                    } label: {
                        Text("关闭闹钟")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .foregroundStyle(Color.black.opacity(0.86))
                            .background(Theme.accent, in: Capsule())
                    }
                    .accessibilityLabel("关闭闹钟")
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 36)
            }
        }
        .onAppear { pulse = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("闹钟正在响起")
    }
}
