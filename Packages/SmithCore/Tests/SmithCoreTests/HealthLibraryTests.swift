import Testing
import Foundation
@testable import SmithCore

@Suite struct HealthLibraryTests {
    let topics = [1: "Meals", 2: "Symptom", 3: "Exercise", 4: "Medication", 5: "Allergy"]
    func entry(_ id: Int, _ content: String, _ topic: Int, _ fields: JSONValue, extra: [String: JSONValue] = [:], created: String = "2026-12-10T09:00:00.000Z") -> LiveEntry {
        var metadata: [String: JSONValue] = ["_taxonomyId": .number(Double(topic)), "_customFields": fields]
        metadata.merge(extra) { _, new in new }
        return LiveEntry(id: id, content: content, metadata: .object(metadata), createdAt: created, updatedAt: created)
    }

    @Test func mealsByDayWithTotals() {
        let entries = [
            entry(1, "<p>Porridge</p>", 1, ["consumedDate": "2026-12-10", "consumedTime": "08:00", "mealType": "breakfast", "calories": "320", "vitaminD": "2.5",
                                         "nutrientSource": ["calories": "ai"]]),
            entry(2, "<p>Iron tablet</p>", 1, ["consumedDate": "2026-12-10", "mealType": "supplement", "iron": "14"]),
            entry(3, "<p>Soup</p>", 1, ["consumedDate": "2026-12-09", "calories": "410,5"]),
        ]
        let rows = HealthLibrary.foodRows(entries, topics: topics)
        #expect(rows.map(\.item) == ["Soup", "Porridge", "Iron tablet"] || rows.first?.item == "Soup")
        #expect(rows.first { $0.id == 1 }?.estimated == ["calories"])
        let today = rows.filter { $0.day == "2026-12-10" }
        #expect(HealthLibrary.totals(today)["calories"] == 320)
        #expect(HealthLibrary.format(410.5, key: "calories") == "411")
        #expect(HealthLibrary.format(0.25, key: "iron") == "0.25")
        let history = HealthLibrary.dailyTotals(rows, days: 7, today: "2026-12-10")
        #expect(history.map(\.day) == ["2026-12-10", "2026-12-09"])
        #expect(history[0].took == "Iron tablet")
    }

    @Test func symptomsGroupedWithPartners() {
        let entries = [
            entry(1, "<p>x</p>", 2, ["symptomName": "Headache, Nausea", "occurredDate": "2026-12-02", "severity": 7]),
            entry(2, "<p>x</p>", 2, ["symptomName": "Headache", "occurredDate": "2026-12-05", "severity": 4]),
            entry(3, "<p>Old</p>", 2, ["occurredDate": "2026-10-01"]),
        ]
        let events = HealthLibrary.symptomEvents(entries, topics: topics)
        #expect(events.count == 4)
        let rows = HealthLibrary.symptomHistory(events, from: "2026-12-01", to: "2026-12-31")
        #expect(rows.map(\.name) == ["Headache", "Nausea"])
        #expect(rows[0].times == 2 && rows[0].average == 5.5 && rows[0].worst == 7)
        #expect(rows[0].detail == "Usually moderate · often with Nausea")
        #expect(HealthLibrary.symptomHistory(events, from: "2026-12-01", to: "2026-12-31", search: "naus").map(\.name) == ["Headache", "Nausea"])  // its detail names Nausea too, as Chronicles searches
    }

    @Test func exerciseGrouped() {
        let entries = [
            entry(1, "<p>Running · 30 min</p>", 3, ["exerciseType": "running", "duration": "30", "distance": "5", "distanceUnit": "km", "performedDate": "2026-12-03"]),
            entry(2, "<p>Running</p>", 3, ["exerciseType": "running", "duration": "45", "performedDate": "2026-12-04"]),
            entry(3, "<p>Morning stretch · 20 min</p>", 3, ["exerciseType": "yoga", "duration": "20", "performedDate": "2026-12-04"], extra: ["_routineLink": "9|2026-12-04|07:00"]),
        ]
        let rows = HealthLibrary.exerciseHistory(HealthLibrary.exerciseSessions(entries, topics: topics), from: "2026-12-01", to: "2026-12-31")
        #expect(rows.map(\.name) == ["Running", "Morning stretch"])
        #expect(rows[0].minutes == 75 && abs(rows[0].miles - 3.107) < 0.01)
        #expect(rows[1].detail == "Yoga")
        #expect(HealthLibrary.duration(1110) == "18 h 30")
    }

    @Test func medicationsAllergiesAndDoses() {
        let entries = [
            entry(10, "<p>Magnesium</p>", 4, ["medicationName": "Magnesium", "dosage": "200 mg", "frequency": "once_daily", "isActive": true]),
            entry(11, "<p>Peanuts</p>", 5, ["allergen": "Peanuts", "severity": 8, "reaction": "Hives"]),
        ]
        let meds = HealthLibrary.medications(entries, topics: topics)
        #expect(meds.first?.details == ["200 mg", "Once daily", "Taking"])
        #expect(HealthLibrary.allergies(entries, topics: topics).first?.details == ["8/10", "Hives"])
        let doses = [DoseLog(date: "2026-12-08", medicationID: "10", scheduledTime: "08:00", status: "taken", asNeeded: false),
                     DoseLog(date: "2026-12-09", medicationID: "10", scheduledTime: "08:00", status: "skipped", asNeeded: false),
                     DoseLog(date: "2026-12-09", medicationID: "99", scheduledTime: "09:00", status: "taken", asNeeded: false)]
        let history = HealthLibrary.medicationHistory(doses, medications: meds, all: entries, from: "2026-12-01", to: "2026-12-31")
        #expect(history.first { $0.id == "10" }?.taken == 1 && history.first { $0.id == "10" }?.skipped == 1)
        #expect(history.first { $0.id == "99" }?.name == "Deleted medication")
    }

    @Test func reportAndPeriods() {
        let checkIn = LiveEntry(id: 20, content: "", metadata: ["_widgetType": "wellness-checkin", "_customFields": ["date": "2026-12-09", "moodScore": 4, "sleepHours": 7.5, "stress": 2]],
                                createdAt: "2026-12-09T20:00:00.000Z", updatedAt: "2026-12-09T20:00:00.000Z")
        let report = HealthLibrary.report(checkIns: HealthLibrary.checkIns([checkIn]),
                                          symptoms: [HealthLibrary.SymptomEvent(entryID: 1, name: "Headache", day: "2026-12-10", time: "", severity: 8, minutes: nil)],
                                          sessions: [], from: "2026-12-01", to: "2026-12-31", today: "2026-12-10")
        #expect(report.loggedDays == 2 && report.periodDays == 10)
        #expect(report.moodWord == "Good" && report.sleepAverage == 7.5 && report.stressWord == "Low")
        #expect(report.symptoms.first?.usual == "Severe")
        #expect(HealthLibrary.Period.lastMonth.range(today: "2026-01-15") == ("2025-12-01", "2025-12-31"))
        #expect(HealthLibrary.Period.threeMonths.range(today: "2026-12-10") == ("2026-10-01", "2026-12-31"))
    }

    @Test func chroniclesFigures() {
        let shares = HealthLibrary.macroShares(["protein": 32, "carbs": 129, "fat": 98])!
        #expect(shares.map(\.percent) == [8, 34, 58])
        #expect(HealthLibrary.macroShares([:]) == nil)
        #expect(HealthLibrary.describeDays([1, 3, 5]) == "Mon, Wed, Fri")
        #expect(HealthLibrary.describeDays([]) == "Every day" && HealthLibrary.describeDays([0, 6]) == "Weekends")
        let rows = HealthLibrary.glance([HealthLibrary.SymptomEvent(entryID: 1, name: "Bloating", day: "2026-12-10", time: "", severity: 8, minutes: nil),
                                         HealthLibrary.SymptomEvent(entryID: 2, name: "Bloating", day: "2026-12-01", time: "", severity: 2, minutes: nil)], today: "2026-12-10")
        #expect(rows.first?.marks.last == 3 && rows.first?.days == 2 && rows.first?.marks.count == 30)
        let figures = HealthLibrary.exerciseFigures([HealthLibrary.ExerciseSession(entryID: 1, name: "Run", activity: "Running", day: "2026-12-09", time: "", minutes: 30, miles: 0)],
                                                    from: "2026-12-04", to: "2026-12-10", today: "2026-12-10")
        #expect(figures.sessions == 1 && figures.minutes == 30 && figures.perWeek == 1)
    }
}
