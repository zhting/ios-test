import Foundation

struct Alarm: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var hour: Int
    var minute: Int
    var label: String
    var isEnabled: Bool
    var repeatWeekdays: Set<Int>
    var snoozeUntil: Date?

    init(
        id: UUID = UUID(),
        hour: Int,
        minute: Int,
        label: String = "闹钟",
        isEnabled: Bool = true,
        repeatWeekdays: Set<Int> = [],
        snoozeUntil: Date? = nil
    ) {
        self.id = id
        self.hour = hour
        self.minute = minute
        self.label = label
        self.isEnabled = isEnabled
        self.repeatWeekdays = repeatWeekdays
        self.snoozeUntil = snoozeUntil
    }

    var timeText: String {
        String(format: "%02d:%02d", hour, minute)
    }

    var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "闹钟" : trimmed
    }

    var repeatText: String {
        if repeatWeekdays.isEmpty {
            return "仅一次"
        }
        if repeatWeekdays == Set(1...7) {
            return "每天"
        }
        if repeatWeekdays == Set([2, 3, 4, 5, 6]) {
            return "工作日"
        }
        if repeatWeekdays == Set([1, 7]) {
            return "周末"
        }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        return repeatWeekdays.sorted().map { "周\(names[$0 - 1])" }.joined(separator: " ")
    }

    func nextFireDate(after date: Date = Date(), calendar: Calendar = .current) -> Date? {
        if let snoozeUntil, snoozeUntil > date {
            return snoozeUntil
        }

        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = hour
        components.minute = minute
        components.second = 0

        guard var candidate = calendar.date(from: components) else { return nil }
        if candidate <= date {
            candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate
        }

        if repeatWeekdays.isEmpty {
            return candidate
        }

        for offset in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: date)) else {
                continue
            }
            var nextComponents = calendar.dateComponents([.year, .month, .day], from: day)
            nextComponents.hour = hour
            nextComponents.minute = minute
            nextComponents.second = 0
            guard let fireDate = calendar.date(from: nextComponents), fireDate > date else { continue }
            let weekday = calendar.component(.weekday, from: fireDate)
            if repeatWeekdays.contains(weekday) {
                return fireDate
            }
        }
        return candidate
    }
}

enum WeekdayOption: Int, CaseIterable, Identifiable {
    case sunday = 1
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7

    var id: Int { rawValue }

    var shortName: String {
        switch self {
        case .sunday: "日"
        case .monday: "一"
        case .tuesday: "二"
        case .wednesday: "三"
        case .thursday: "四"
        case .friday: "五"
        case .saturday: "六"
        }
    }
}
