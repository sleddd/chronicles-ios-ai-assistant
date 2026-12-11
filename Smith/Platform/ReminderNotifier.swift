import Foundation
import Observation
import UserNotifications
import SmithCore

/// Reminders with a day become notifications on this device, so they arrive even when
/// Smith is closed or locked; so do medication doses not logged by their time (`syncDoses`).
/// Smith sends no other notifications, so the whole set is simply replaced by each sync: whenever the reminders change (here, or from Chronicles),
/// and each time Smith comes to the front unlocked. The second matters because the system
/// keeps only so many waiting (the later ones are scheduled as the earlier ones pass), and
/// because notifications may have been allowed in Settings since the last change.
@MainActor @Observable
final class ReminderNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderNotifier()

    /// They said no to notifications (or turned them off): the Reminders page says so.
    private(set) var turnedOff = false
    @ObservationIgnored private var running: Task<Void, Never>?
    /// The latest of each list: either one changing sets both again.
    @ObservationIgnored private var reminders: [Reminder] = []
    @ObservationIgnored private var doses: [DoseAlert] = []

    /// The system keeps at most 64 waiting; Smith schedules the soonest of these.
    private static let maxScheduled = 60

    /// The kind every Smith notification is sent as. With previews set to show only when
    /// the device is unlocked (the system's setting), a locked screen shows the title and
    /// this placeholder instead of what the reminder says.
    private static let categoryID = "smith-private"
    private static let hiddenPreviewPlaceholder = "Unlock to see it."

    /// So a reminder also shows while Smith is the app in front.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.categoryID, actions: [], intentIdentifiers: [],
                                                                 hiddenPreviewsBodyPlaceholder: Self.hiddenPreviewPlaceholder,
                                                                 options: [.hiddenPreviewsShowTitle])])
        Task { await readPermission() }
    }

    /// Whether notifications are off for Smith, as the system has it now. Never asks.
    func readPermission() async {
        turnedOff = await Self.status() == .denied
    }

    /// Replaces every waiting notification with the ones for these reminders. Call it with
    /// the real list only (never an emptied one while Smith is locked: that would cancel them all).
    func sync(_ reminders: [Reminder]) {
        self.reminders = reminders
        schedule()
    }

    /// Doses still to come that aren't logged: each is said if it isn't logged by its time
    /// plus the grace (a later sync, once it's logged, takes the notification away).
    func syncDoses(_ doses: [DoseAlert]) {
        guard doses != self.doses else { return }
        self.doses = doses
        schedule()
    }

    private func schedule() {
        let now = Date()
        let calendar = Calendar.current
        // No medicine's name: a notification can be read by anyone who glances at the screen
        let doseItems = doses.map { dose in
            (title: "Medication", text: "A dose due at \(dose.dueText) isn’t logged yet.", id: "dose-" + dose.id,
             at: dose.due.addingTimeInterval(DoseSchedule.grace))
        }.filter { item in item.at > now }
        let reminderItems = reminders.filter { reminder in !reminder.done }
            .compactMap { reminder in reminder.fireDate(calendar: calendar).map { fireDate in (title: "Reminder", text: reminder.text, id: "reminder-" + reminder.id.uuidString, at: fireDate) } }
            .filter { item in item.at > now }
        let due = (doseItems + reminderItems).sorted { earlier, later in earlier.at < later.at }.prefix(Self.maxScheduled)
            .map { notice in (title: notice.title, text: notice.text, id: notice.id, when: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: notice.at)) }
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
                content.title = item.title
                content.body = item.text
                content.sound = .default
                content.categoryIdentifier = Self.categoryID
                let trigger = UNCalendarNotificationTrigger(dateMatching: item.when, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: "smith-" + item.id, content: content, trigger: trigger))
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
