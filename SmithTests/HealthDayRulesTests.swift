import Foundation
import Testing
@testable import Smith

/// The Apple Health day rules (`HealthDayRules`, `HealthDay`): days, sleep nights, overlap
/// merging, labels and the bridge shape.
struct HealthDayRulesTests {
    /// A fixed calendar, so the tests don't depend on where they run.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static func moment(_ day: String, _ hour: Int, _ minute: Int = 0) -> Date {
        let start = HealthDayRules.startOfDay(day, calendar: calendar)!
        return calendar.date(byAdding: DateComponents(hour: hour, minute: minute), to: start)!
    }

    @Test func daysAreInclusiveAndLocal() throws {
        let days = try HealthDayRules.days(from: "2026-12-30", to: "2027-01-02", calendar: Self.calendar)
        #expect(days == ["2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"])
        #expect(try HealthDayRules.days(from: "2026-03-08", to: "2026-03-08", calendar: Self.calendar) == ["2026-03-08"])
    }

    @Test func badRangesAreRefused() {
        #expect(throws: HealthDayRules.RangeProblem.notADay("2026-02-30")) {
            try HealthDayRules.days(from: "2026-02-30", to: "2026-03-01", calendar: Self.calendar)
        }
        #expect(throws: HealthDayRules.RangeProblem.notADay("2026-1-5")) {
            try HealthDayRules.days(from: "2026-1-5", to: "2026-01-06", calendar: Self.calendar)
        }
        #expect(throws: HealthDayRules.RangeProblem.backwards) {
            try HealthDayRules.days(from: "2026-12-02", to: "2026-12-01", calendar: Self.calendar)
        }
        #expect(throws: HealthDayRules.RangeProblem.tooLong) {
            try HealthDayRules.days(from: "2025-01-01", to: "2026-12-31", calendar: Self.calendar)
        }
        #expect((try? HealthDayRules.days(from: "2026-01-01", to: "2027-02-04", calendar: Self.calendar))?.count == 400)
    }

    @Test func sleepCountsForTheMorningItEnded() {
        #expect(HealthDayRules.sleepDay(endingAt: Self.moment("2026-12-10", 7), calendar: Self.calendar) == "2026-12-10")
        #expect(HealthDayRules.sleepDay(endingAt: Self.moment("2026-12-10", 17, 59), calendar: Self.calendar) == "2026-12-10")
        // An evening nap ending at 6 PM or later belongs to the next day
        #expect(HealthDayRules.sleepDay(endingAt: Self.moment("2026-12-10", 18), calendar: Self.calendar) == "2026-12-11")
        #expect(HealthDayRules.sleepDay(endingAt: Self.moment("2026-12-31", 23, 30), calendar: Self.calendar) == "2027-01-01")
    }

    @Test func overlappingSourcesAreCountedOnce() {
        // A watch and a phone both recorded the night
        let watch = HealthDayRules.Stretch(start: Self.moment("2026-12-09", 23), end: Self.moment("2026-12-10", 3))
        let phone = HealthDayRules.Stretch(start: Self.moment("2026-12-10", 2), end: Self.moment("2026-12-10", 6, 30))
        let later = HealthDayRules.Stretch(start: Self.moment("2026-12-10", 6, 45), end: Self.moment("2026-12-10", 7))
        let nights = HealthDayRules.nights([phone, watch, later], calendar: Self.calendar)
        let night = nights["2026-12-10"]
        #expect(night?.minutesAsleep == 7.5 * 60 + 15)
        #expect(night?.bedTime == "23:00")
        #expect(night?.wakeTime == "07:00")
        #expect(nights.count == 1)
    }

    @Test func emptyAndBackwardStretchesAreIgnored() {
        let backwards = HealthDayRules.Stretch(start: Self.moment("2026-12-10", 5), end: Self.moment("2026-12-10", 4))
        #expect(HealthDayRules.merged([backwards]).isEmpty)
        #expect(HealthDayRules.nights([backwards], calendar: Self.calendar).isEmpty)
    }

    @Test func clockTextIsZeroPadded() {
        #expect(HealthDayRules.clockText(Self.moment("2026-12-10", 6, 5), calendar: Self.calendar) == "06:05")
        #expect(HealthDayRules.clockText(Self.moment("2026-12-10", 0, 0), calendar: Self.calendar) == "00:00")
    }

    @Test func labelsAndFigures() {
        #expect(HealthDayRules.label("HKQuantityTypeIdentifierHeartRateVariabilitySDNN") == "Heart rate variability SDNN")
        #expect(HealthDayRules.label("HKQuantityTypeIdentifierRestingHeartRate") == "Resting heart rate")
        #expect(HealthDayRules.label("HKCategoryTypeIdentifierMindfulSession") == "Mindful session")
        #expect(HealthDayRules.figureText(58, unit: "count/min") == "58 bpm")
        #expect(HealthDayRules.figureText(0.97, unit: "%") == "97%")
        #expect(HealthDayRules.figureText(3, unit: "count") == "3")
        #expect(HealthDayRules.figureText(72.456, unit: "kg") == "72.5 kg")
        #expect(HealthDayRules.number(1.50) == "1.5")
        #expect(HealthDayRules.categoryPhrase(timesLogged: 2, totalMinutes: 30, worstSeverity: "mild")
                == "logged 2 times, 30 min in all, at worst mild")
        #expect(HealthDayRules.categoryPhrase(timesLogged: 1, totalMinutes: 0, worstSeverity: nil) == "logged 1 time")
    }

    @Test func assembledDaysLeaveOutWhatIsMissing() {
        let night = HealthDayRules.Night(minutesAsleep: 420, bedTime: "23:10", wakeTime: "06:10")
        let days = HealthDayRules.assemble(
            days: ["2026-12-09", "2026-12-10", "2026-12-11"],
            steps: ["2026-12-10": 8421.6, "2026-12-11": 0],
            waterMilliliters: ["2026-12-10": 1500],
            nights: ["2026-12-10": night],
            workouts: ["2026-12-10": [HealthDay.Workout(kind: "other", name: "Pilates", minutes: 45.4, kilocalories: 210.2, start: "18:00")]],
            doses: ["2026-12-10": [HealthDay.Dose(name: "Vitamin D", status: "taken", time: "08:02", scheduledTime: "08:00", dose: "1000 IU")]],
            metrics: ["2026-12-10": ["Resting heart rate": "58 bpm", "Blood type": "O+"], "2026-12-11": ["Age": "40"]])
        // Only the day with figures; withheld details never count as figures
        #expect(days.map(\.date) == ["2026-12-10"])
        let value = days[0].bridgeValue
        #expect(value["date"] as? String == "2026-12-10")
        #expect(value["steps"] as? Double == 8422)
        #expect(value["sleepMinutes"] as? Double == 420)
        #expect(value["bedTime"] as? String == "23:10")
        #expect(value["wakeTime"] as? String == "06:10")
        #expect(value["waterMl"] as? Double == 1500)
        #expect(value["activeEnergyKcal"] == nil)
        let workouts = value["workouts"] as? [[String: Any]]
        #expect(workouts?.first?["kind"] as? String == "other")
        #expect(workouts?.first?["name"] as? String == "Pilates")
        #expect(workouts?.first?["minutes"] as? Double == 45)
        #expect(workouts?.first?["kcal"] as? Double == 210)
        #expect(workouts?.first?["start"] as? String == "18:00")
        let doses = value["doses"] as? [[String: Any]]
        #expect(doses?.first?["status"] as? String == "taken")
        #expect(doses?.first?["scheduledTime"] as? String == "08:00")
        #expect(doses?.first?["dose"] as? String == "1000 IU")
        #expect(value["metrics"] as? [String: String] == ["Resting heart rate": "58 bpm"])
    }

    @Test func theBridgeValueIsValidJSON() throws {
        let day = HealthDay(date: "2026-12-10", steps: 10, workouts: [HealthDay.Workout(kind: "walking", minutes: 0)])
        let data = try JSONSerialization.data(withJSONObject: [day.bridgeValue])
        let text = String(data: data, encoding: .utf8) ?? ""
        // A workout with no minutes is left out, and so is the empty list
        #expect(!text.contains("workouts"))
    }
}
