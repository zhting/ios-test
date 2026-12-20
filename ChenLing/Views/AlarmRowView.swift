import SwiftUI

struct AlarmRowView: View {
    @Environment(AlarmStore.self) private var store
    let alarm: Alarm
    var onEdit: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(alarm.timeText)
                        .font(.system(size: 40, weight: .light, design: .rounded))
                        .foregroundStyle(alarm.isEnabled ? Theme.textPrimary : Theme.textSecondary)
                        .monospacedDigit()
                    HStack(spacing: 8) {
                        Text(alarm.displayLabel)
                        Text("·")
                        Text(alarm.repeatText)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑闹钟 \(alarm.displayLabel) \(alarm.timeText)")

            Toggle("", isOn: toggleBinding)
                .labelsHidden()
                .tint(Theme.accent)
                .accessibilityLabel("开关 \(alarm.displayLabel)")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        )
        .contextMenu {
            Button("编辑", action: onEdit)
            Button("删除", role: .destructive) {
                store.delete(alarm)
            }
        }
    }

    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { alarm.isEnabled },
            set: { _ in store.toggle(alarm) }
        )
    }
}
