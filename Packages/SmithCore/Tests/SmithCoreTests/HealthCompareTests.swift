import Testing
import Foundation
@testable import SmithCore

@Suite struct HealthCompareTests {
    let topics = [1: "Meals", 2: "Symptom", 3: "Exercise", 4: "Medication", 5: "Allergy", 6: "Wellness", 7: "Conditions"]

    func entry(_ id: Int, _ content: String, _ topic: Int, _ fields: JSONValue, extra: [String: JSONValue] = [:]) -> LiveEntry {
        var metadata: [String: JSONValue] = ["_taxonomyId": .number(Double(topic)), "_customFields": fields]
        metadata.merge(extra) { _, new in new }
        return LiveEntry(id: id, content: content, metadata: .object(metadata), createdAt: "2026-12-10T09:00:00.000Z", updatedAt: "2026-12-10T09:00:00.000Z")
    }

    func checkIn(_ id: Int, _ day: String, mood: Int, sleep: Double = 0, steps: Double = 0) -> LiveEntry {
        entry(id, "", 6, ["date": .string(day), "moodScore": .number(Double(mood)), "sleepHours": .number(sleep), "steps": .number(steps)],
              extra: ["_widgetType": "wellness-checkin"])
    }

    func symptom(_ id: Int, _ day: String, _ name: String, severity: Int = 5) -> LiveEntry {
        entry(id, "<p>x</p>", 2, ["symptomName": .string(name), "occurredDate": .string(day), "severity": .number(Double(severity))])
    }

    let today = "2026-12-10"
    var days: [String] { (0..<10).map { Day.addDays("2026-12-01", $0) } }

    @Test func stepsAreAQuestionAndComparedWithMood() {
        // Better mood on the days with more steps
        let entries = days.enumerated().map { index, day in
            checkIn(index, day, mood: index % 2 == 0 ? 5 : 2, sleep: 7, steps: index % 2 == 0 ? 11000 : 3000)
        }
        let scope = HealthCompare.scope(entries, topics: topics, from: "2026-12-01", to: today, today: today)
        let rows = HealthCompare.questionRows(scope, target: .mood)
        let steps = rows.first { $0.question == .steps }
        #expect(steps?.label == "Steps")
        #expect(steps?.period == "7,000 steps a day")
        #expect(steps?.compare?.sentence == "You feel better on days with over 7,000 steps.")
        // Sleep the same every day: all on one side, so more days are needed
        if case .needs(let need) = rows.first(where: { $0.question == .sleep })?.compare { #expect(need.hasPrefix("Needs 3 more")) }
        else { Issue.record("sleep should need more days") }
        // Comparing mood with itself shows no comparison
        #expect(rows.first { $0.question == .day }?.compare == nil)
    }

    @Test func stepsAloneDoNotMakeALoggedDay() {
        let entries = [checkIn(1, "2026-12-09", mood: 0, steps: 9000), checkIn(2, "2026-12-10", mood: 4)]
        let scope = HealthCompare.scope(entries, topics: topics, from: "2026-12-04", to: today, today: today)
        #expect(HealthCompare.loggedDays(scope, from: "2026-12-04", to: today) == ["2026-12-10"])
        #expect(HealthCompare.coverage(scope) == (1, 7))
    }

    @Test func symptomComparisonAndGlance() {
        // Headache on low-sleep days, with nausea alongside
        var entries: [LiveEntry] = []
        for (index, day) in days.enumerated() {
            let short = index < 5
            entries.append(checkIn(index, day, mood: 3, sleep: short ? 5 : 8))
            if short {
                entries.append(symptom(100 + index, day, "Headache", severity: 7))
                entries.append(symptom(200 + index, day, "Nausea", severity: 2))
            }
        }
        let scope = HealthCompare.scope(entries, topics: topics, from: "2026-12-01", to: today, today: today)
        let ranked = HealthCompare.rankedSymptoms(scope)
        #expect(ranked.map(\.name) == ["Headache", "Nausea"])
        let rows = HealthCompare.questionRows(scope, target: .symptom(key: "headache", name: "Headache"))
        #expect(rows.first { $0.question == .sleep }?.compare?.sentence == "You get headache less often on days with over 6.5 h of sleep.")
        let glance = HealthCompare.symptomGlance(scope)
        #expect(glance.rows.first?.usual == "Severe")
        #expect(glance.rows.first?.cells.count == 10)
        #expect(glance.rows.first?.cells.first == .severe && glance.rows.first?.cells.last == HealthCompare.Cell.none)
        // Every day logged and headache with nausea on all five: not beyond chance with only them, but often-with needs lift
        #expect(glance.clusters.isEmpty || glance.clusters[0].names == "Headache and nausea" || glance.clusters[0].names == "Nausea and headache")
    }

    @Test func habitsFromTheirFirstTick() {
        // Ticked 1st–5th (mood 5), not ticked 6th–10th (mood 2)
        let entries = days.enumerated().map { index, day in checkIn(index, day, mood: index < 5 ? 5 : 2) }
        let scope = HealthCompare.scope(entries, topics: topics, from: "2026-12-01", to: today, today: today)
        let walk = Habit(id: "9", name: "Walk", targetCount: 1, targetPeriod: "day", days: [], isActive: true, goalID: nil,
                         log: ["2026-12": "11111"])
        #expect(HealthCompare.firstTicked(walk) == "2026-12-01")
        let rows = HealthCompare.habitRows(scope, habits: [walk], target: .mood)
        #expect(rows.first?.days == 5 && rows.first?.times == 5)
        #expect(rows.first?.compare?.sentence == "You feel better on days you tick “Walk”.")
        let never = Habit(id: "10", name: "Never", targetCount: 1, targetPeriod: "day", days: [], isActive: true, goalID: nil, log: [:])
        #expect(HealthCompare.habitRows(scope, habits: [never], target: nil).isEmpty)
    }

    @Test func conditionsAreTheirOwnKind() {
        #expect(EntryKind.of(topicName: "Conditions") == .condition)
        let entries = [entry(1, "<p>Asthma</p>", 7, ["conditionName": "Asthma", "status": "managed", "since": "2015"])]
        let listed = HealthLibrary.conditions(entries, topics: topics)
        #expect(listed.first?.title == "Asthma")
        #expect(listed.first?.details == ["Managed", "Since 2015"])
    }

    @Test func insightsProfileCarriesConditionsAndFindings() {
        var entries = days.enumerated().map { index, day in checkIn(index, day, mood: index % 2 == 0 ? 5 : 2, steps: index % 2 == 0 ? 11000 : 3000) }
        entries.append(entry(500, "<p>Migraine</p>", 7, ["conditionName": "Migraine", "status": "active"]))
        entries.append(entry(501, "<p>Peanuts</p>", 5, ["allergen": "Peanuts", "severity": 8]))
        let profile = HealthInsights.profile(entries, topics: topics, habits: [], from: "2026-12-01", to: today, today: today, periodLabel: "Last 10 days")
        #expect(profile.text.contains("Conditions they have:\n- Migraine (Active)"))
        #expect(profile.text.contains("Allergies:\n- Peanuts (8/10)"))
        #expect(profile.text.contains("Steps: 7,000 steps a day. You feel better on days with over 7,000 steps."))
        #expect(HealthInsights.instructions.contains("Never diagnose"))
        let request = HealthInsights.request(model: .sonnet, profile: profile)
        #expect(request.effort == "high" && request.jsonSchema != nil)
        let parsed = HealthInsights.parse(#"{"summary":"S","key_findings":["K"],"trends":[{"title":"T","body":"B"}],"uncertainties":["U"],"questions":["Q"],"bring":["R"]}"#)
        #expect(parsed?.trends.first?.title == "T" && parsed?.questions == ["Q"] && parsed?.bring == ["R"] && parsed?.keyFindings == ["K"])
        #expect(HealthInsights.instructions.hasPrefix("Act as a health-literacy research assistant (not a clinician)."))
        #expect(HealthInsights.instructions.contains("5 to 7 focused questions"))
    }

    @Test func insightsGetTheRawDaysToFindThingsIn() {
        var entries = days.enumerated().map { index, day in checkIn(index, day, mood: index % 2 == 0 ? 4 : 2, sleep: index % 2 == 0 ? 8 : 5, steps: 6000) }
        entries.append(symptom(300, "2026-12-02", "Headache", severity: 7))
        entries.append(entry(301, "<p>Sertraline</p>", 4, ["medicationName": "Sertraline", "isActive": true,
                                                          "_changes": [["date": "2026-12-04", "kind": "dose", "from": "25 mg", "to": "50 mg"]]]))
        let sertraline = Medication(id: "301", name: "Sertraline", dosage: "50 mg", frequency: "once_daily", scheduleTimes: ["08:00"], isActive: true)
        let doses = [DoseLog(date: "2026-12-02", medicationID: "301", scheduledTime: "08:00", status: "skipped", asNeeded: false)]
        let profile = HealthInsights.profile(entries, topics: topics, habits: [], from: "2026-12-01", to: today, today: today,
                                             periodLabel: "Last 10 days", medications: [sertraline], doseLogs: doses)
        #expect(profile.days.count == 10)
        #expect(profile.days[1] == "Wed 2026-12-02 | sleep 5 h | steps 6,000 | mood low | symptoms: Headache 7/10 | doses: Sertraline 08:00 skipped")
        #expect(profile.medicationChanges == ["2026-12-04 Sertraline: dose 25 mg → 50 mg"])
        #expect(profile.weeks.first?.hasPrefix("Week of 2026-12-01: sleep") == true)
        #expect(profile.text.contains("Day by day"))
        #expect(HealthInsights.instructions.contains("not to recap"))
    }

    @Test func identifiersAreTakenOutBeforeSending() {
        let notes = """
        Asthma (Managed; Since 2015; Dr. Priya Patel at 42 Oak Hill Road, Apt 3B. DOB: 03/14/1985. MRN: 00A12345. \
        Member ID W123456789. Call 555-201-3344 or jane.doe@example.com. Seen by Ana Ruiz, MD. Jane Doe wrote this.)
        - Sertraline (50 mg; Twice daily; Taking) started 2026-11-02, 2 doses on the way to work
        - Steps: 7,000 steps a day. Insurance changed in March.
        """
        let sent = HealthInsights.deidentified(notes, names: ["Jane Doe"])
        for identifier in ["Priya", "Patel", "Oak Hill", "03/14", "00A12345", "W123456789", "555-201", "jane.doe@", "Ana Ruiz", "Jane", "Doe"] {
            #expect(!sent.contains(identifier), "\(identifier) was sent")
        }
        // Kept: the year of birth, event dates, doses, figures and ordinary words
        #expect(sent.contains("DOB 1985"))
        for kept in ["2026-11-02", "50 mg", "7,000 steps", "2 doses on the way to work", "Insurance changed in March", "Since 2015"] {
            #expect(sent.contains(kept), "\(kept) was taken out")
        }
        let request = HealthInsights.request(model: .sonnet, profile: HealthInsights.Profile(periodLabel: "Last 30 days"), names: ["Jane Doe"])
        #expect(request.messages.first?["content"]?.string?.contains("Last 30 days") == true)
    }
}

@Suite struct AppleHealthSyncTests {
    func card(_ id: Int, _ day: String, _ fields: [String: JSONValue], widget: String = WellnessDay.checkInWidget,
              apple: [String: JSONValue]? = nil) -> LiveEntry {
        var metadata: [String: JSONValue] = ["_widgetType": .string(widget), "_customFields": .object(fields.merging(["date": .string(day)]) { $1 })]
        if let apple { metadata["_appleHealth"] = .object(apple) }
        return LiveEntry(id: id, content: "", metadata: .object(metadata), createdAt: "", updatedAt: "")
    }

    @Test func applesFiguresGoInADayRecordOfTheirOwn() {
        let figures = AppleHealthSync.DayFigures(day: "2026-12-10", sleepHours: 7.3, waterMilliliters: 1900, steps: 8421.4,
                                                 metrics: ["Resting heart rate": "58 bpm"],
                                                 profile: ["Age": "41", "Uses a wheelchair": "no"], medications: ["Sertraline"])
        let fields = AppleHealthSync.dayRecordFields(figures)
        #expect(fields?["date"] == "2026-12-10")
        #expect(fields?["sleepHours"] == 7.5 && fields?["waterGlasses"] == 8 && fields?["steps"] == 8421)
        #expect(fields?["appleHealth"] == ["Resting heart rate": "58 bpm"])
        // Age, sex, blood and skin type are never kept
        #expect(fields?["appleHealthProfile"] == ["Uses a wheelchair": "no"])
        #expect(fields?["appleHealthMedications"] == ["Sertraline"])
        #expect(AppleHealthSync.dayRecordFields(AppleHealthSync.DayFigures(day: "2026-12-10")) == nil)
        let text = AppleHealthSync.dayRecordText(fields!)
        #expect(text.hasPrefix("Apple Health, 2026-12-10") && text.contains("Steps 8421") && text.contains("Resting heart rate 58 bpm"))
    }

    @Test func oneDayRecordADay() {
        let records = [card(5, "2026-12-10", [:], widget: WellnessDay.appleHealthWidget), card(9, "2026-12-10", [:], widget: WellnessDay.appleHealthWidget),
                       card(7, "2026-12-11", [:], widget: WellnessDay.appleHealthWidget), card(8, "2026-12-10", [:])]
        #expect(AppleHealthSync.extraDayRecords(records) == [9])
    }

    @Test func theirCardComesFirstAndAppleFillsIn() {
        let entries = [
            card(10, "2026-12-10", ["moodScore": 4, "sleepHours": 6]),
            card(40, "2026-12-10", ["sleepHours": 7.5, "waterGlasses": 9, "steps": 8000, "appleHealth": ["Heart rate": "70 bpm"]],
                 widget: WellnessDay.appleHealthWidget),
            card(41, "2026-12-09", ["sleepHours": 8], widget: WellnessDay.appleHealthWidget),
        ]
        let days = WellnessDay.read(entries)
        #expect(days.map(\.date) == ["2026-12-10", "2026-12-09"])
        // Their sleep stands; Apple's water, steps and heart rate fill in
        #expect(days[0].sleepHours == 6 && days[0].mood == 4 && days[0].water == 9 && days[0].steps == 8000)
        #expect(days[0].appleHealth == ["Heart rate": "70 bpm"] && days[0].entryID == "10" && !days[0].fromAppleHealth)
        // A day with only Apple's record
        #expect(days[1].sleepHours == 8 && days[1].fromAppleHealth)
    }

    @Test func cardsAnEarlierSyncWroteOnAreGivenBack() {
        let entries = [
            // Their card, and two the sync made for the same day (one where Sam set the mood)
            card(10, "2026-12-10", ["moodScore": 4, "waterGlasses": 2]),
            card(11, "2026-12-10", ["sleepHours": 7.5, "steps": 8000, "waterGlasses": 9], apple: ["sleepHours": 7.5, "steps": 8000, "waterGlasses": 9]),
            card(12, "2026-12-10", ["sleepHours": 7.5, "stress": 2], apple: ["sleepHours": 7.5]),
            // Only the sync's: removed (the figures are in Apple Health's record now)
            card(20, "2026-12-09", ["steps": 4000, "waterGoal": 8], apple: ["steps": 4000]),
            card(21, "2026-12-09", ["steps": 5000, "sleepHours": 6], apple: ["steps": 5000, "sleepHours": 6]),
            // Their card the sync wrote on: Apple's sleep and steps taken off, their water (changed) kept
            card(30, "2026-12-08", ["moodScore": 3, "sleepHours": 7, "waterGlasses": 5, "appleHealth": ["Heart rate": "70 bpm"], "steps": 3000],
                 apple: ["sleepHours": 7, "waterGlasses": 4, "steps": 3000]),
            // Their own two, never touched: left alone
            card(40, "2026-12-07", ["moodScore": 3]),
            card(41, "2026-12-07", ["moodScore": 5]),
        ]
        let (repairs, remove) = AppleHealthSync.cardRepairs(entries)
        #expect(remove == [11, 12, 20, 21])
        // The stress set on a duplicate comes over to their card
        #expect(repairs.first { $0.id == 10 } == AppleHealthSync.CardRepair(id: 10, set: ["stress": 2], clear: []))
        #expect(repairs.first { $0.id == 30 } == AppleHealthSync.CardRepair(id: 30, set: ["sleepHours": 0], clear: ["appleHealth", "steps"]))
        #expect(repairs.count == 2)
        // Once given back, nothing more to do
        #expect(AppleHealthSync.cardRepairs([card(10, "2026-12-10", ["moodScore": 4])]).repairs.isEmpty)
    }

    @Test func emptyCardsAreRemovedButTodaysLastOneStays() {
        let empty: [String: JSONValue] = ["waterGlasses": 0, "waterGoal": 8, "moodScore": 0, "sleepHours": 0, "sleepQuality": 0,
                                          "periodToday": false, "flowIntensity": ""]
        let entries = [
            // Earlier days: every empty card goes, a card with an answer stays
            card(1, "2026-12-10", empty), card(2, "2026-12-10", empty), card(3, "2026-12-10", empty.merging(["moodScore": 4]) { $1 }),
            card(4, "2026-12-11", empty),
            // Today, all empty: the oldest stays (the one they may be starting)
            card(5, "2026-12-18", empty), card(6, "2026-12-18", empty), card(7, "2026-12-18", empty),
        ]
        #expect(AppleHealthSync.emptyCards(entries, today: "2026-12-18") == [1, 2, 4, 6, 7])
        // Today with an answered card: every empty one goes
        let answeredToday = entries + [card(8, "2026-12-18", ["sleepHours": 7])]
        #expect(AppleHealthSync.emptyCards(answeredToday, today: "2026-12-18") == [1, 2, 4, 5, 6, 7])
        // A card with a note is never empty
        let noted = LiveEntry(id: 9, content: "<p>Slept badly</p>", metadata: ["_widgetType": "wellness-checkin", "_customFields": ["date": "2026-12-09"]],
                              createdAt: "", updatedAt: "")
        #expect(AppleHealthSync.emptyCards([noted], today: "2026-12-18").isEmpty)
    }

    @Test func noWellnessCardIsEverMade() {
        let error = ChroniclesWriter.NoWellnessCard(day: "2026-12-18")
        #expect(error.errorDescription?.contains("Smith never makes one") == true)
    }

    @Test func sleepOverlapsCountOnceAndBelongToTheMorning() {
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        let hours = AppleHealthSync.asleepHours([(start, start.addingTimeInterval(4 * 3600)),
                                                 (start.addingTimeInterval(3 * 3600), start.addingTimeInterval(7 * 3600)),
                                                 (start.addingTimeInterval(8 * 3600), start.addingTimeInterval(8.5 * 3600))])
        #expect(hours == 7.5)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 7))!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 22))!
        #expect(AppleHealthSync.sleepDay(endingAt: morning, calendar: calendar) == "2026-12-10")
        #expect(AppleHealthSync.sleepDay(endingAt: evening, calendar: calendar) == "2026-12-11")
    }

    @Test func dosesTickTheMatchingMedication() {
        let utc = TimeZone(identifier: "UTC")!
        let meds = [
            Medication(id: "11", name: "Vitamin D3 2000 IU", dosage: "", frequency: "once_daily", scheduleTimes: ["08:00"], isActive: true),
            Medication(id: "12", name: "Ibuprofen", dosage: "", frequency: "as_needed", scheduleTimes: [], isActive: true),
            Medication(id: "13", name: "Sertraline", dosage: "", frequency: "twice_daily", scheduleTimes: ["08:00", "20:00"], isActive: true),
        ]
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = utc
        let due = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 19, minute: 30))!
        let sertraline = AppleHealthSync.tick(.init(id: "a", medicationName: "sertraline", scheduled: due, logged: due.addingTimeInterval(600), taken: true),
                                              medications: meds, timeZone: utc)
        #expect(sertraline == AppleHealthSync.DoseTick(medicationID: 13, day: "2026-12-10", scheduledTime: "20:00", status: "taken", takenAt: "7:40 PM"))
        let vitamin = AppleHealthSync.tick(.init(id: "b", medicationName: "Vitamin D", scheduled: nil, logged: due, taken: false),
                                           medications: meds, timeZone: utc)
        #expect(vitamin?.medicationID == 11 && vitamin?.status == "skipped" && vitamin?.scheduledTime == "08:00")
        let asNeeded = AppleHealthSync.tick(.init(id: "c", medicationName: "Ibuprofen", scheduled: nil, logged: due, taken: true), medications: meds, timeZone: utc)
        #expect(asNeeded?.scheduledTime == nil && asNeeded?.status == "taken")
        #expect(AppleHealthSync.tick(.init(id: "d", medicationName: "Unknown pill", scheduled: nil, logged: due, taken: true), medications: meds) == nil)
    }

    @Test func workoutsBecomeExerciseEntries() {
        let utc = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = utc
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 17, minute: 5))!
        let made = AppleHealthSync.exerciseEntry(.init(id: "W1", start: start, minutes: 31.6, exerciseType: "running", activityName: "Running",
                                                       miles: 3.1, calories: 312.4), exerciseTopicID: 3, timeZone: utc)
        #expect(made.content.contains("Running · 32 min"))
        #expect(made.metadata["_appleHealthID"]?.string == "W1")
        let fields = made.metadata["_customFields"]
        #expect(fields?["performedDate"]?.string == "2026-12-09" && fields?["performedTime"]?.string == "17:05")
        #expect(fields?["duration"]?.string == "32" && fields?["distance"]?.string == "3.10" && fields?["calories"]?.string == "312")
    }
}

@Suite struct WithheldDetailsTests {
    @Test func ageSexBloodAndSkinTypeNeverReachSam() {
        // An older sync saved them on a check-in: they're never read back
        let fields: [String: JSONValue] = ["appleHealthProfile": ["Age": "41", "Biological sex": "female", "Blood type": "O+", "Skin type (Fitzpatrick)": "3", "Uses a wheelchair": "no"]]
        #expect(AppleHealthMetrics.profile(.object(fields)) == ["Uses a wheelchair": "no"])
    }
}

@Suite struct OneCheckInADayTests {
    @Test func aDayWithTwoCardsReadsAsOneWithTheNewerFigures() {
        let older = WellnessDay(entryID: "10", fields: ["date": "2026-12-17", "steps": 640, "moodScore": 4, "appleHealth": ["Heart rate": "70 bpm"]])!
        let newer = WellnessDay(entryID: "25", fields: ["date": "2026-12-17", "steps": 7000, "sleepHours": 3.5, "appleHealth": ["Heart rate": "72 bpm"]])!
        let other = WellnessDay(entryID: "11", fields: ["date": "2026-12-16", "steps": 3900])!
        let days = WellnessDay.oneADay([newer, other, older])
        #expect(days.map(\.date) == ["2026-12-17", "2026-12-16"])
        #expect(days[0].steps == 7000 && days[0].mood == 4 && days[0].sleepHours == 3.5)
        #expect(days[0].appleHealth == ["Heart rate": "72 bpm"])
        #expect(WellnessHistoryTool.line(days[0]).contains("7000 steps"))
        #expect(!WellnessHistoryTool.line(days[0]).contains("640"))
    }
}

@Suite struct SavedCopyStillOpensTests {
    /// A check-in saved before steps and the Apple Health figures existed still opens.
    @Test func olderSavedCheckInsStillOpen() throws {
        let saved = #"{"entryID":"10","date":"2026-12-16","mood":4,"sleepHours":7,"sleepQuality":3,"water":5,"waterGoal":8,"stress":2,"workDay":0,"social":0,"procrastination":0}"#
        let day = try JSONDecoder().decode(WellnessDay.self, from: Data(saved.utf8))
        #expect(day.mood == 4 && day.steps == 0 && day.appleHealth.isEmpty)
        // …and what's saved now opens again
        var withApple = day; withApple.steps = 7000; withApple.appleHealth = ["Heart rate": "70 bpm"]
        let again = try JSONDecoder().decode(WellnessDay.self, from: JSONEncoder().encode(withApple))
        #expect(again == withApple)
    }
}
