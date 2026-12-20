import SwiftUI

struct ClockHeaderView: View {
    @Environment(AlarmStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 10) {
                Text(greeting(for: context.date))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)

                Text(timeText(context.date))
                    .font(.system(size: 76, weight: .thin, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel("当前时间 \(timeText(context.date))")

                HStack {
                    Text(dateText(context.date))
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(secondsText(context.date))
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary.opacity(0.8))
                }

                if let next = store.nextAlarm, let fireDate = store.nextFireDate(for: next) {
                    nextAlarmChip(alarm: next, fireDate: fireDate, now: context.date)
                        .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func nextAlarmChip(alarm: Alarm, fireDate: Date, now: Date) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "alarm.fill")
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("下一个闹钟 · \(alarm.displayLabel)")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                Text("\(alarm.timeText)  ·  \(countdown(from: now, to: fireDate))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            Spacer()
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1)
        )
        .accessibilityLabel("下一个闹钟 \(alarm.displayLabel) \(alarm.timeText)")
    }

    private func greeting(for date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<12: return "早上好"
        case 12..<18: return "下午好"
        default: return "晚上好"
        }
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func secondsText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "ss"
        return formatter.string(from: date)
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: date)
    }

    private func countdown(from now: Date, to fireDate: Date) -> String {
        let seconds = max(Int(fireDate.timeIntervalSince(now)), 0)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分钟后"
        }
        if minutes > 0 {
            return "\(minutes) 分钟后"
        }
        return "即将响起"
    }
}
