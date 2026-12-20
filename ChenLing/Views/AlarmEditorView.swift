import SwiftUI

struct AlarmEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var date: Date
    @State private var label: String
    @State private var repeatWeekdays: Set<Int>
    @State private var isEnabled: Bool

    private let alarmID: UUID
    private let onSave: (Alarm) -> Void

    init(alarm: Alarm, onSave: @escaping (Alarm) -> Void) {
        self.alarmID = alarm.id
        self.onSave = onSave
        var components = DateComponents()
        components.hour = alarm.hour
        components.minute = alarm.minute
        _date = State(initialValue: Calendar.current.date(from: components) ?? Date())
        _label = State(initialValue: alarm.label)
        _repeatWeekdays = State(initialValue: alarm.repeatWeekdays)
        _isEnabled = State(initialValue: alarm.isEnabled)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(spacing: 22) {
                    DatePicker("时间", selection: $date, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .colorScheme(.dark)
                        .accessibilityLabel("选择时间")

                    VStack(alignment: .leading, spacing: 10) {
                        Text("标签")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        TextField("例如：起床", text: $label)
                            .textFieldStyle(.plain)
                            .padding(14)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(Theme.textPrimary)
                            .accessibilityLabel("闹钟标签")
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("重复")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                        HStack(spacing: 8) {
                            ForEach(WeekdayOption.allCases) { day in
                                weekdayChip(day)
                            }
                        }
                    }

                    Toggle("启用闹钟", isOn: $isEnabled)
                        .tint(Theme.accent)
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityLabel("启用闹钟")

                    Spacer()
                }
                .padding(24)
            }
            .navigationTitle("闹钟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .accessibilityLabel("保存")
                }
            }
        }
        .presentationDetents([.large])
    }

    private func weekdayChip(_ day: WeekdayOption) -> some View {
        let selected = repeatWeekdays.contains(day.rawValue)
        return Button {
            if selected {
                repeatWeekdays.remove(day.rawValue)
            } else {
                repeatWeekdays.insert(day.rawValue)
            }
        } label: {
            Text(day.shortName)
                .font(.subheadline.weight(.semibold))
                .frame(width: 36, height: 36)
                .foregroundStyle(selected ? Color.black.opacity(0.85) : Theme.textPrimary)
                .background(selected ? Theme.accent : Theme.card, in: Circle())
        }
        .accessibilityLabel("周\(day.shortName)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        let alarm = Alarm(
            id: alarmID,
            hour: components.hour ?? 7,
            minute: components.minute ?? 0,
            label: label,
            isEnabled: isEnabled,
            repeatWeekdays: repeatWeekdays
        )
        onSave(alarm)
        dismiss()
    }
}
