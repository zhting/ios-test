import Foundation
import UserNotifications

struct AlarmScheduler {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func reschedule(alarms: [Alarm]) async {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()

        for alarm in alarms where alarm.isEnabled {
            guard let fireDate = alarm.nextFireDate() else { continue }
            let content = UNMutableNotificationContent()
            content.title = alarm.displayLabel
            content.body = "现在是 \(alarm.timeText)"
            content.sound = UNNotificationSound(named: UNNotificationSoundName("alarm.wav"))
            content.interruptionLevel = .timeSensitive

            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(
                identifier: alarm.id.uuidString,
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
    }
}
