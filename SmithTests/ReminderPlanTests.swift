import Foundation
import Testing
@testable import Smith
#if os(iOS)
import HealthKit
#endif

/// Which reminders become notifications (`ReminderPlan`, `NativeReminder`).
struct ReminderPlanTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func reminder(_ id: String, minutesFromNow: Double) -> NativeReminder {
        NativeReminder(id: id, title: "Reminder \(id)", body: nil, fireAt: now.addingTimeInterval(minutesFromNow * 60))
    }

    @Test func soonestFirstAndOnlyFuture() {
        let selected = ReminderPlan.select([
            Self.reminder("later", minutesFromNow: 90),
            Self.reminder("past", minutesFromNow: -5),
            Self.reminder("now", minutesFromNow: 0),
            Self.reminder("soon", minutesFromNow: 10),
        ], now: Self.now)
        #expect(selected.map(\.id) == ["soon", "later"])
    }

    @Test func atMostSixtyAreKept() {
        let many = (0..<100).map { Self.reminder("item-\($0)", minutesFromNow: Double(100 - $0)) }
        let selected = ReminderPlan.select(many, now: Self.now)
        #expect(selected.count == ReminderPlan.maxScheduled)
        #expect(selected.first?.id == "item-99")
        #expect(selected.last?.id == "item-40")
    }

    @Test func oneNotificationPerID() {
        let selected = ReminderPlan.select([
            Self.reminder("same", minutesFromNow: 30),
            Self.reminder("same", minutesFromNow: 5),
        ], now: Self.now)
        #expect(selected.count == 1)
        #expect(selected.first?.fireAt == Self.now.addingTimeInterval(30 * 60))
    }

    @Test func emptyListSchedulesNothing() {
        #expect(ReminderPlan.select([], now: Self.now).isEmpty)
    }

    @Test func itemsAreReadFromTheBridge() {
        let withFraction = NativeReminder(bridgeValue: ["id": "dose-1", "title": "Medication", "body": "8:00 dose", "fireAt": "2027-01-15T13:00:00.000Z"])
        #expect(withFraction?.fireAt == Date(timeIntervalSince1970: 1_800_018_000))
        #expect(withFraction?.body == "8:00 dose")
        let plain = NativeReminder(bridgeValue: ["id": "task-2", "title": "Call", "fireAt": "2027-01-15T08:00:00-05:00"])
        #expect(plain?.fireAt == Date(timeIntervalSince1970: 1_800_018_000))
        #expect(plain?.body == nil)
        #expect(NativeReminder(bridgeValue: ["id": "x", "title": "No time"]) == nil)
        #expect(NativeReminder(bridgeValue: ["id": "x", "title": " ", "fireAt": "2027-01-15T08:00:00Z"]) == nil)
        #expect(NativeReminder(bridgeValue: ["title": "No id", "fireAt": "2027-01-15T08:00:00Z"]) == nil)
        #expect(NativeReminder(bridgeValue: ["id": "x", "title": "Bad time", "fireAt": "tomorrow"]) == nil)
    }

    @Test func identifiersAreSmiths() {
        #expect(ReminderPlan.identifier(for: Self.reminder("abc", minutesFromNow: 1)) == "smith-reminder-abc")
        #expect(ReminderPlan.identifier(for: Self.reminder("abc", minutesFromNow: 1)).hasPrefix(ReminderPlan.replacedPrefix))
    }

    @Test func permissionNames() {
        #expect(ReminderScheduler.permissionName(.notDetermined) == "notDetermined")
        #expect(ReminderScheduler.permissionName(.denied) == "denied")
        #expect(ReminderScheduler.permissionName(.authorized) == "granted")
        #expect(ReminderScheduler.permissionName(.provisional) == "granted")
    }

    #if os(iOS)
    @Test func workoutKindsAreChroniclesExerciseTypes() {
        #expect(HealthKitDayReader.activity(.hiking) == ("walking", "Hiking"))
        #expect(HealthKitDayReader.activity(.functionalStrengthTraining) == ("strength", "Strength training"))
        #expect(HealthKitDayReader.activity(.mindAndBody) == ("breathing", "Mind and body"))
        #expect(HealthKitDayReader.activity(.pilates) == ("other", "Pilates"))
        #expect(HealthKitDayReader.activity(.archery) == ("other", "Workout"))
    }
    #endif
}
