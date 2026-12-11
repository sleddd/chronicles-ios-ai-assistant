import Foundation
import Testing
@testable import SmithCore

/// Reading entries: local days, numbers that can't stop the app, one table of topic kinds,
/// and weekdays that are real weekdays.
@Suite struct FixParsingTests {
    let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
    let now = ISO8601DateFormatter().date(from: "2026-12-10T20:00:00Z")!

    func export(topics: [(id: Int, name: String)], entries: [JSONValue]) -> JSONValue {
        ["app": "chronicles", "kind": "full-export", "exportedAt": "2026-12-10T20:00:00.000Z",
         "topics": .array(topics.map { topic in ["id": .number(Double(topic.id)), "name": .string(topic.name)] }),
         "entries": .array(entries)]
    }

    func entry(_ entryID: Int, topic: Int, created: String, content: String = "<p>Entry</p>", fields: JSONValue = [:]) -> JSONValue {
        ["id": .number(Double(entryID)), "content": .string(content), "createdAt": .string(created),
         "metadata": ["_taxonomyId": .number(Double(topic)), "_customFields": fields]]
    }

    // MARK: 1. local days

    @Test func createdDayIsTheLocalDayNotUTC() throws {
        let root = export(topics: [(1, "Tasks"), (2, "Journal")], entries: [
            entry(10, topic: 1, created: "2026-12-10T05:00:00.000Z"),
            entry(11, topic: 2, created: "2026-12-10T05:00:00Z"),
            entry(12, topic: 2, created: "2026-12-10"),
        ])
        let result = try ExportParser.parse(root, now: now, timeZone: losAngeles)
        #expect(result.snapshot.tasks.first?.createdDay == "2026-12-09")
        #expect(result.journal.first { journalEntry in journalEntry.id == "11" }?.day == "2026-12-09")
        #expect(result.journal.first { journalEntry in journalEntry.id == "12" }?.day == "2026-12-10")
        let tokyo = try ExportParser.parse(root, now: now, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        #expect(tokyo.snapshot.tasks.first?.createdDay == "2026-12-10")
    }

    @Test func healthEntryDayIsLocal() {
        let made = LiveEntry(id: 1, content: "<p>Walk</p>", metadata: ["_taxonomyId": 3, "_customFields": [:]],
                             createdAt: "2026-12-10T05:00:00.000Z", updatedAt: "2026-12-10T05:00:00.000Z")
        #expect(HealthLibrary.day(made, field: "date", timeZone: losAngeles) == "2026-12-09")
        #expect(HealthLibrary.day(made, field: "date", timeZone: TimeZone(identifier: "UTC")!) == "2026-12-10")
    }

    // MARK: 5. numbers that can't stop the app

    @Test func safeRoundingRefusesWhatAnIntCannotHold() {
        #expect(Int(safelyRounding: 2.5) == 3)
        #expect(Int(safelyRounding: -2.4) == -2)
        #expect(Int(safelyRounding: .infinity) == nil)
        #expect(Int(safelyRounding: .nan) == nil)
        #expect(Int(safelyRounding: 1e30) == nil)
    }

    @Test func moneyAmountsOutOfRangeAreNotAmounts() {
        #expect(QuickFinance.cents("$1,250") == 125_000)
        #expect(QuickFinance.cents("15.99") == 1599)
        for typed in ["inf", "nan", "1e400", "123456789012345678901234567890", "123456789012345678901234567890.50"] {
            #expect(QuickFinance.cents(typed) == nil, "\(typed)")
        }
    }

    @Test func healthNumbersRejectNonFiniteAndClampHuge() {
        for typed in ["inf", "nan", "1e400", "-inf", "infinity"] {
            #expect(HealthLibrary.number(.string(typed)) == nil, "\(typed)")
        }
        #expect(HealthLibrary.number(.string("123456789012345678901234567890")) == SafeNumber.largestFieldMagnitude)
        #expect(HealthLibrary.number(.number(1e300)) == SafeNumber.largestFieldMagnitude)
        let topics = [2: "Symptom", 5: "Allergy"]
        func fields(_ topic: Int, _ fields: JSONValue) -> LiveEntry {
            LiveEntry(id: topic, content: "<p>Entry</p>", metadata: ["_taxonomyId": .number(Double(topic)), "_customFields": fields],
                      createdAt: "2026-12-10T09:00:00.000Z", updatedAt: "2026-12-10T09:00:00.000Z")
        }
        let huge: JSONValue = ["symptomName": "Cough", "severity": "1e400", "duration": "123456789012345678901234567890"]
        let events = HealthLibrary.symptomEvents([fields(2, huge)], topics: topics)
        #expect(events.first?.severity == nil)
        #expect(events.first?.minutes == Int(SafeNumber.largestFieldMagnitude))
        let allergy = fields(5, ["allergen": "Dust", "severity": "nan"])
        #expect(HealthLibrary.allergies([allergy], topics: topics).first?.details == [])
        #expect(!HealthPrint.allergies([allergy], topics: topics).isEmpty)
    }

    @Test func routineMinutesFromHugeTextDoNotCrash() throws {
        let root = export(topics: [(4, "Exercise routines")], entries: [
            entry(20, topic: 4, created: "2026-12-10T09:00:00Z", fields: ["routineName": "Stretch", "duration": "1e400",
                  "items": [["id": "a", "name": "Reach", "amount": "123456789012345678901234567890 min"]]]),
            entry(21, topic: 4, created: "2026-12-10T09:00:00Z", fields: ["routineName": "Walk", "duration": "nan"]),
        ])
        let routines = try ExportParser.parse(root, now: now, timeZone: losAngeles).snapshot.routines ?? []
        #expect(routines.map(\.minutes) == [ExportParser.maxRoutineMinutes, 0])
    }

    // MARK: 6. one table of topic kinds

    @Test func oneTableOfTopicKinds() {
        let expected: [(String, EntryKind)] = [
            ("Tasks", .task), ("Task", .task), ("Meetings", .meeting), ("Shopping lists", .shoppingList),
            ("Exercise routines", .routine), ("Exercise schedules", .routine), ("Timesheet", .timeTracking),
            ("Timesheets", .timeTracking), ("Time tracker", .timeTracking), ("Work time tracking", .timeTracking),
            ("Meals", .food), ("Media library", .media), ("Habits", .habit),
        ]
        for (topicName, kind) in expected {
            #expect(EntryKind.of(topicName: topicName) == kind, "\(topicName)")
            #expect(ExportParser.kind(of: topicName) == kind.rawValue, "\(topicName)")
        }
        for textTopic in ["Journal", "Books", "Dreams", ""] {
            #expect(EntryKind.of(topicName: textTopic) == nil)
            #expect(ExportParser.kind(of: textTopic) == nil)
        }
        // Smith's own topics: no form of their own, and never journal text
        for smithTopic in SmithTopics.all + [SmithTopics.legacyLetters] {
            #expect(EntryKind.of(topicName: smithTopic) == nil)
            #expect(ExportParser.kind(of: smithTopic) == "smith")
        }
    }

    @Test func pluralTopicsAreReadAsTheirKind() throws {
        let root = export(topics: [(1, "Tasks"), (2, "Meetings"), (3, "Shopping lists")], entries: [
            entry(1, topic: 1, created: "2026-12-10T09:00:00Z", fields: ["taskDescription": "File the form"]),
            entry(2, topic: 2, created: "2026-12-10T09:00:00Z", fields: ["meetingName": "Planning", "startDate": "2026-12-11"]),
            entry(3, topic: 3, created: "2026-12-10T09:00:00Z", fields: ["items": [["id": "x", "name": "Bread"]]]),
        ])
        let result = try ExportParser.parse(root, now: now, timeZone: losAngeles)
        #expect(result.snapshot.tasks.map(\.title) == ["File the form"])
        #expect(result.snapshot.calendar.first?.isMeeting == true)
        #expect(result.snapshot.shoppingLists?.first?.items.map(\.name) == ["Bread"])
        #expect(result.journal.isEmpty)
    }

    // MARK: 7. thousands separators

    @Test func commaBeforeThreeDigitsGroupsThousands() {
        #expect(HealthLibrary.number(.string("1,250")) == 1250)
        #expect(HealthLibrary.number(.string("12,345,678.5")) == 12_345_678.5)
        #expect(HealthLibrary.number(.string("1,5")) == 1.5)
        #expect(HealthLibrary.number(.string("410,5")) == 410.5)
        #expect(HealthLibrary.number(.string("1,25")) == 1.25)
        #expect(HealthLibrary.number(.string("1,2500")) == 1.25)
    }

    // MARK: 11. weekdays

    @Test func onlyRealWeekdaysAreKept() throws {
        #expect(HealthLibrary.describeDays([9, -1, 1]) == "Mon")
        #expect(HealthLibrary.describeDays([7, 8]) == "Every day")
        let root = export(topics: [(4, "Routines"), (5, "Habits")], entries: [
            entry(30, topic: 4, created: "2026-12-10T09:00:00Z", fields: ["routineName": "Stretch", "days": [1, 9, "3", -2, 3]]),
            entry(31, topic: 5, created: "2026-12-10T09:00:00Z", fields: ["habitName": "Read", "days": [7, 0, 6]]),
        ])
        let snapshot = try ExportParser.parse(root, now: now, timeZone: losAngeles).snapshot
        #expect(snapshot.routines?.first?.days == [1, 3])
        #expect(snapshot.habits.first?.days == [0, 6])
    }
}
