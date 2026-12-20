import Foundation
import Observation
import UserNotifications

@MainActor
@Observable
final class AlarmStore {
    var alarms: [Alarm] = []
    var ringingAlarm: Alarm?
    var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private let storageKey = "chenling.alarms"
    private let firedKeyPrefix = "chenling.fired."
    private var ticker: Timer?
    private let scheduler = AlarmScheduler()
    private let ringer = AlarmRinger()

    init() {
        load()
        startTicker()
        Task { await refreshAuthorization() }
    }

    var nextAlarm: Alarm? {
        alarms
            .filter(\.isEnabled)
            .compactMap { alarm -> (Alarm, Date)? in
                guard let date = alarm.nextFireDate() else { return nil }
                return (alarm, date)
            }
            .min(by: { $0.1 < $1.1 })?
            .0
    }

    func nextFireDate(for alarm: Alarm) -> Date? {
        alarm.nextFireDate()
    }

    func add(_ alarm: Alarm) {
        alarms.append(alarm)
        persistAndReschedule()
    }

    func update(_ alarm: Alarm) {
        guard let index = alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
        alarms[index] = alarm
        persistAndReschedule()
    }

    func delete(_ alarm: Alarm) {
        alarms.removeAll { $0.id == alarm.id }
        persistAndReschedule()
    }

    func toggle(_ alarm: Alarm) {
        guard var current = alarms.first(where: { $0.id == alarm.id }) else { return }
        current.isEnabled.toggle()
        current.snoozeUntil = nil
        update(current)
    }

    func requestPermissionIfNeeded() async {
        await scheduler.requestAuthorization()
        await refreshAuthorization()
        persistAndReschedule()
    }

    func dismissRinging() {
        guard var alarm = ringingAlarm else { return }
        ringer.stop()
        ringingAlarm = nil
        alarm.snoozeUntil = nil
        if alarm.repeatWeekdays.isEmpty {
            alarm.isEnabled = false
        }
        update(alarm)
    }

    func snoozeRinging() {
        guard var alarm = ringingAlarm else { return }
        ringer.stop()
        ringingAlarm = nil
        alarm.snoozeUntil = Date().addingTimeInterval(5 * 60)
        alarm.isEnabled = true
        update(alarm)
    }

    private func persistAndReschedule() {
        save()
        Task { await scheduler.reschedule(alarms: alarms) }
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateAlarms()
            }
        }
        if let ticker {
            RunLoop.main.add(ticker, forMode: .common)
        }
    }

    private func evaluateAlarms(now: Date = Date()) {
        guard ringingAlarm == nil else { return }
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let weekday = calendar.component(.weekday, from: now)

        for alarm in alarms where alarm.isEnabled {
            if let snoozeUntil = alarm.snoozeUntil {
                if now >= snoozeUntil {
                    fire(alarm)
                    return
                }
                continue
            }

            guard alarm.hour == hour, alarm.minute == minute else { continue }
            if !alarm.repeatWeekdays.isEmpty && !alarm.repeatWeekdays.contains(weekday) {
                continue
            }
            if hasFiredThisMinute(alarm, now: now) {
                continue
            }
            fire(alarm)
            return
        }
    }

    private func fire(_ alarm: Alarm) {
        markFired(alarm)
        ringingAlarm = alarm
        ringer.start()
    }

    private func hasFiredThisMinute(_ alarm: Alarm, now: Date) -> Bool {
        let stamp = minuteStamp(now)
        return UserDefaults.standard.string(forKey: firedKeyPrefix + alarm.id.uuidString) == stamp
    }

    private func markFired(_ alarm: Alarm, now: Date = Date()) {
        UserDefaults.standard.set(minuteStamp(now), forKey: firedKeyPrefix + alarm.id.uuidString)
    }

    private func minuteStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func refreshAuthorization() async {
        authorizationStatus = await scheduler.authorizationStatus()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return }
        alarms = (try? JSONDecoder().decode([Alarm].self, from: data)) ?? []
    }

    private func save() {
        if let data = try? JSONEncoder().encode(alarms) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
