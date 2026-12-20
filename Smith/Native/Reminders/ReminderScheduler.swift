import Foundation
import UserNotifications

/// A reminder Chronicles hands over (`reminders.replaceAll`): `{ id, title, body?, fireAt }`.
nonisolated struct NativeReminder: Equatable, Sendable {
    let id: String
    let title: String
    let body: String?
    let fireAt: Date

    /// Reads one item from the bridge; nil when it has no id, no title or no readable time.
    init?(bridgeValue: [String: Any]) {
        guard let id = bridgeValue["id"] as? String, !id.isEmpty,
              let title = bridgeValue["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let fireAtText = bridgeValue["fireAt"] as? String,
              let fireAt = Self.parseDate(fireAtText) else { return nil }
        let body = (bridgeValue["body"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        self.init(id: id, title: title, body: body, fireAt: fireAt)
    }

    init(id: String, title: String, body: String?, fireAt: Date) {
        self.id = id
        self.title = title
        self.body = body
        self.fireAt = fireAt
    }

    /// ISO 8601, with or without fractional seconds (JavaScript's `toISOString()` has them).
    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

/// Which reminders become notifications. Pure, so it can be tested.
nonisolated enum ReminderPlan {
    /// The system keeps at most 64 waiting; Smith schedules the soonest 60.
    static let maxScheduled = 60
    /// Every notification Smith schedules has this prefix.
    static let identifierPrefix = "smith-reminder-"
    /// What a replace removes: every pending notification of Smith's, including any the old
    /// app left (its reminders and dose notices were "smith-…" too).
    static let replacedPrefix = "smith-"

    /// The soonest `maxScheduled` still to come, soonest first; one per id (the first given).
    static func select(_ reminders: [NativeReminder], now: Date) -> [NativeReminder] {
        var seenIDs = Set<String>()
        let unique = reminders.filter { seenIDs.insert($0.id).inserted }
        return Array(unique.filter { $0.fireAt > now }
            .sorted { earlier, later in earlier.fireAt == later.fireAt ? earlier.id < later.id : earlier.fireAt < later.fireAt }
            .prefix(maxScheduled))
    }

    static func identifier(for reminder: NativeReminder) -> String { identifierPrefix + reminder.id }
}

/// Reminders as local notifications (`reminders.replaceAll`, `reminders.permission`), ported
/// from the old app's ReminderNotifier: they arrive with Smith closed. Each call replaces the
/// whole set of Smith's pending notifications (an empty list clears them). Permission is
/// asked the first time there is something to schedule, not before. Notifications also show
/// while Smith is in front.
@MainActor
final class ReminderScheduler: NSObject, UNUserNotificationCenterDelegate {
    /// The kind every Smith notification is sent as. With previews hidden while locked (the
    /// system's default), the lock screen shows only this placeholder, never the reminder's
    /// title or words: Chronicles' titles can name a medication or a person.
    static let categoryID = "smith-private"
    static let hiddenPreviewPlaceholder = "Unlock to see it."

    private var running: Task<Void, Never>?

    /// Sets the delegate and category; called at launch.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.categoryID, actions: [], intentIdentifiers: [],
                                   hiddenPreviewsBodyPlaceholder: Self.hiddenPreviewPlaceholder, options: []),
        ])
    }

    /// "granted", "denied" or "notDetermined". Never asks.
    func permission() async -> String {
        Self.permissionName(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
    }

    nonisolated static func permissionName(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .denied: return "denied"
        default: return "granted"   // authorized, provisional, ephemeral
        }
    }

    /// Asks iOS for permission (the system prompt), then answers it as it stands. Only ever
    /// called from the person's tap on Allow in Settings: a prompt that appeared on its own,
    /// right after sign-in and possibly mid-touch, crashed the iPad (19 Dec 2026).
    func askPermission() async -> String {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        return await permission()
    }

    /// Replaces every pending Smith notification with these; returns how many were scheduled
    /// and the permission as it stands. Never asks: until notifications are allowed (Settings →
    /// Allow), nothing is scheduled.
    func replaceAll(_ reminders: [NativeReminder]) async -> (scheduled: Int, permission: String) {
        // One at a time, in the order asked
        let previous = running
        let selected = ReminderPlan.select(reminders, now: Date())
        let work = Task<(Int, String), Never> {
            await previous?.value
            return await Self.schedule(selected)
        }
        running = Task { _ = await work.value }
        let outcome = await work.value
        return (outcome.0, outcome.1)
    }

    private static func schedule(_ selected: [NativeReminder]) async -> (Int, String) {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ownIdentifiers = pending.map(\.identifier).filter { $0.hasPrefix(ReminderPlan.replacedPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ownIdentifiers)

        let permission = permissionName(await center.notificationSettings().authorizationStatus)
        guard permission == "granted" else { return (0, permission) }

        var scheduled = 0
        let calendar = Calendar.current
        for reminder in selected {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            if let body = reminder.body { content.body = body }
            content.sound = .default
            content.categoryIdentifier = categoryID
            let when = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.fireAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            let request = UNNotificationRequest(identifier: ReminderPlan.identifier(for: reminder), content: content, trigger: trigger)
            if (try? await center.add(request)) != nil { scheduled += 1 }
        }
        return (scheduled, permission)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
