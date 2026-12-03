import Foundation
import Observation
import UserNotifications
import SmithCore

/// Reminders with a day become notifications on this device, so they arrive even when
/// Smith is closed or locked. Smith sends no other notifications, so the whole set is
/// simply replaced by `sync`: whenever the reminders change (here, or from Chronicles),
/// and each time Smith comes to the front unlocked. The second matters because the system
/// keeps only so many waiting (the later ones are scheduled as the earlier ones pass), and
/// because notifications may have been allowed in Settings since the last change.
@MainActor @Observable
final class ReminderNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderNotifier()

    /// They said no to notifications (or turned them off): the Reminders page says so.
    private(set) var turnedOff = false
    @ObservationIgnored private var running: Task<Void, Never>?

    /// The system keeps at most 64 waiting; Smith schedules the soonest of these.
    private static let most = 60

    /// So a reminder also shows while Smith is the app in front.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        Task { await readPermission() }
    }

    /// Whether notifications are off for Smith, as the system has it now. Never asks.
    func readPermission() async {
        turnedOff = await Self.status() == .denied
    }

    /// Replaces every waiting notification with the ones for these reminders. Call it with
    /// the real list only (never an emptied one while Smith is locked: that would cancel them all).
    func sync(_ reminders: [Reminder]) {
        let now = Date()
        let calendar = Calendar.current
        let due = reminders.filter { !$0.done }
            .compactMap { r in r.fireDate(calendar: calendar).map { (text: r.text, id: r.id.uuidString, at: $0) } }
            .filter { $0.at > now }.sorted { $0.at < $1.at }.prefix(Self.most)
            .map { (text: $0.text, id: $0.id, when: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0.at)) }
        let previous = running
        running = Task {
            await previous?.value
            let center = UNUserNotificationCenter.current()
            center.removeAllPendingNotificationRequests()
            var status = await Self.status()
            // Asked the first time there is something to notify about, not before
            if status == .notDetermined, !due.isEmpty {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                status = await Self.status()
            }
            self.turnedOff = status == .denied
            guard status != .denied, status != .notDetermined else { return }
            for item in due {
                let content = UNMutableNotificationContent()
                content.title = "Reminder"
                content.body = item.text
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: item.when, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: "smith-reminder-" + item.id, content: content, trigger: trigger))
            }
        }
    }

    private nonisolated static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
