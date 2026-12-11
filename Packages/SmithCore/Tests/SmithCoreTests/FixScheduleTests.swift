import Foundation
import Testing
@testable import SmithCore

/// Days, bills, recurrence and doses at their edges: time zones, year ends, daylight saving,
/// bad input, and the prompt snapshot noticing every change to what it was built from.
@Suite struct FixScheduleTests {
    let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    func moment(_ timestamp: String) -> Date { ISO8601DateFormatter().date(from: timestamp)! }

    // MARK: 15. Day.key and localDay at the day's edges

    @Test func dayKeyTurnsAtLocalMidnight() {
        #expect(Day.key(for: moment("2026-12-10T07:59:59Z"), in: losAngeles) == "2026-12-09")
        #expect(Day.key(for: moment("2026-12-10T08:00:00Z"), in: losAngeles) == "2026-12-10")
        #expect(Day.key(for: moment("2026-12-31T23:59:59Z"), in: TimeZone(identifier: "UTC")!) == "2026-12-31")
        #expect(Day.key(for: moment("2026-12-31T15:00:00Z"), in: TimeZone(identifier: "Asia/Tokyo")!) == "2027-01-01")
    }

    @Test func localDayOfTimestamps() {
        #expect(Day.localDay(fromISO: "2026-12-10T05:00:00.000Z", in: losAngeles) == "2026-12-09")
        #expect(Day.localDay(fromISO: "2026-12-10T05:00:00Z", in: losAngeles) == "2026-12-09")
        #expect(Day.localDay(fromISO: "2026-12-10T08:00:00.000Z", in: losAngeles) == "2026-12-10")
        #expect(Day.localDay(fromISO: "2026-12-10", in: losAngeles) == "2026-12-10")
        #expect(Day.localDay(fromISO: "not a day", in: losAngeles) == nil)
        #expect(Day.localDay(fromISO: "", in: losAngeles) == nil)
    }

    // MARK: 8. bills

    func bill(_ frequency: BillSchedule.Frequency, anchor: String, autopay: Bool = false, paid: Set<String> = []) -> BillSchedule {
        BillSchedule(id: "bill", name: "Water", isSubscription: false, frequency: frequency, anchorDue: anchor,
                     autopay: autopay, paused: false, paidDues: paid)
    }

    @Test func dueDatesAcrossTheYearEnd() {
        #expect(bill(.weekly, anchor: "2026-12-21").dueDates(from: "2026-12-20", to: "2027-01-10") == ["2026-12-21", "2026-12-28", "2027-01-04"])
        #expect(bill(.biweekly, anchor: "2026-12-25").dueDates(from: "2026-12-01", to: "2027-01-31")
                == ["2026-12-11", "2026-12-25", "2027-01-08", "2027-01-22"])
        #expect(bill(.quarterly, anchor: "2026-11-30").dueDates(from: "2026-12-01", to: "2027-06-30") == ["2027-02-28", "2027-05-30"])
        #expect(bill(.monthly, anchor: "2026-10-31").dueDates(from: "2026-12-01", to: "2027-03-01") == ["2026-12-31", "2027-01-31", "2027-02-28"])
    }

    @Test func addMonthsClampedAtMonthAndYearEnds() {
        #expect(Day.addMonthsClamped("2027-01-31", 1) == "2027-02-28")
        #expect(Day.addMonthsClamped("2028-01-31", 1) == "2028-02-29")
        #expect(Day.addMonthsClamped("2026-12-15", 1) == "2027-01-15")
        #expect(Day.addMonthsClamped("2027-01-15", -1) == "2026-12-15")
        #expect(Day.addMonthsClamped("2026-11-30", 15) == "2028-02-29")
    }

    @Test func badDatesAndHugeRangesAreBounded() {
        #expect(bill(.monthly, anchor: "not a day").dueDates(from: "2026-12-01", to: "2026-12-31").isEmpty)
        #expect(bill(.monthly, anchor: "2026-02-30").dueDates(from: "2026-12-01", to: "2026-12-31").isEmpty)
        #expect(bill(.weekly, anchor: "2026-12-01").dueDates(from: "2026-12-31", to: "2026-12-01").isEmpty)
        #expect(bill(.weekly, anchor: "2026-12-01").dueDates(from: "garbage", to: "2026-12-31").isEmpty)
        let everything = bill(.weekly, anchor: "2026-12-01").dueDates(from: "0001-01-01", to: "9999-12-31")
        #expect(everything.count <= BillSchedule.maxDueDates)
        let farAnchor = bill(.monthly, anchor: "0001-01-01").dueDates(from: "9999-01-01", to: "9999-12-31")
        #expect(farAnchor.count <= 12)
    }

    @Test func autopayIsNeverOverdue() {
        let today = "2026-11-03"
        let manual = bill(.monthly, anchor: "2026-11-01")
        let automatic = bill(.monthly, anchor: "2026-11-01", autopay: true)
        #expect(manual.overdue(today: today) == "2026-11-01")
        #expect(automatic.overdue(today: today) == nil)
        let dues = BillsDue.upcoming([automatic], today: today, days: 7)
        #expect(!dues.contains { due in due.due < today })
        #expect(BillsDue.upcoming([manual], today: today, days: 7).contains { due in due.due == "2026-11-01" && !due.paid })
    }

    @Test func overdueLooksBackOnlyARecentWindow() {
        let today = "2026-11-25"
        let longUnpaid = bill(.monthly, anchor: "2026-01-05", paid: ["2026-01-05"])
        // Marking it paid still records the first unpaid date (Chronicles' rule)…
        #expect(longUnpaid.nextUnpaidDue(today: today) == "2026-02-05")
        // …but only a date within the window is raised as overdue
        #expect(longUnpaid.overdue(today: today) == "2026-11-05")
        #expect(bill(.once, anchor: "2026-01-01").overdue(today: today) == nil)
        #expect(bill(.once, anchor: "2026-11-20").overdue(today: today) == "2026-11-20")
    }

    // MARK: 15. recurrence

    @Test func weeklyEveryTwoWeeksStartingMidWeek() {
        // Starts on a Wednesday, every other week on Monday and Wednesday: the Monday before the start is not an occurrence
        let rule = RepeatRule(kind: .weekly, every: 2, days: [1, 3])
        let days = Recurrence.occurrences(start: "2026-12-02", rule: rule, from: "2026-11-30", to: "2026-12-31")
        #expect(days == ["2026-12-02", "2026-12-14", "2026-12-16", "2026-12-28", "2026-12-30"])
        // Asked from mid-cycle: still on the start's fortnight
        #expect(Recurrence.occurrences(start: "2026-12-02", rule: rule, from: "2026-12-08", to: "2026-12-20") == ["2026-12-14", "2026-12-16"])
    }

    @Test func untilBeforeFromIsNothing() {
        let rule = RepeatRule(kind: .daily, until: "2026-12-05")
        #expect(Recurrence.occurrences(start: "2026-12-01", rule: rule, from: "2026-12-10", to: "2026-12-20").isEmpty)
        #expect(Recurrence.occurrences(start: "2026-12-01", rule: rule, from: "2026-12-04", to: "2026-12-20") == ["2026-12-04", "2026-12-05"])
    }

    // MARK: 12, 15. doses

    func snapshot(times: [String], logs: [DoseLog] = []) -> ChroniclesSnapshot {
        var snapshot = ChroniclesSnapshot(exportedAt: moment("2027-03-14T00:00:00Z"))
        snapshot.medications = [Medication(id: "m1", name: "Vitamin", dosage: "", frequency: "once_daily", scheduleTimes: times, isActive: true)]
        snapshot.doseLogs = logs
        return snapshot
    }

    @Test func doseTimesAcrossDaylightSavingStart() {
        // 14 March 2027: clocks in Los Angeles go forward (PST −8 → PDT −7)
        let before = DoseSchedule.unlogged(snapshot(times: ["08:00"]), days: ["2027-03-13"], timeZone: losAngeles)
        let after = DoseSchedule.unlogged(snapshot(times: ["08:00"]), days: ["2027-03-14"], timeZone: losAngeles)
        #expect(before.first?.due == moment("2027-03-13T16:00:00Z"))
        #expect(after.first?.due == moment("2027-03-14T15:00:00Z"))
        #expect(after.first?.dueText == "8:00 AM")
    }

    @Test func dueTextIsTheScheduledClockTimeWhateverTheDevice() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let alert = DoseSchedule.unlogged(snapshot(times: ["13:05"]), days: ["2026-12-10"], timeZone: tokyo).first
        #expect(alert?.dueText == "1:05 PM")
        #expect(DoseSchedule.twelveHourText("00:30") == "12:30 AM")
        #expect(DoseSchedule.twelveHourText("12:00") == "12:00 PM")
    }

    @Test func singleDigitHourMatchesItsLog() {
        let taken = DoseLog(date: "2026-12-10", medicationID: "m1", scheduledTime: "08:00", status: "taken", asNeeded: false)
        #expect(DoseSchedule.unlogged(snapshot(times: ["8:00"], logs: [taken]), days: ["2026-12-10"], timeZone: losAngeles).isEmpty)
        let takenShort = DoseLog(date: "2026-12-10", medicationID: "m1", scheduledTime: "8:00", status: "taken", asNeeded: false)
        #expect(DoseSchedule.unlogged(snapshot(times: ["08:00:00"], logs: [takenShort]), days: ["2026-12-10"], timeZone: losAngeles).isEmpty)
        #expect(DoseSchedule.clockTime("8:00") == "08:00")
        #expect(DoseSchedule.clockTime("08:00:00") == "08:00")
        #expect(DoseSchedule.clockTime("later") == "later")
    }

    // MARK: 9. prompt snapshot

    @Test func promptSnapshotNoticesMemoryAndTheirName() {
        var context = SmithContext(name: "Alex", snapshot: nil, journalDigest: nil, aboutYou: nil,
                                   recentConversations: [], concerns: [], freshnessNote: nil, privateBillIDs: [])
        let first = ConversationPromptSnapshot.resolve(previous: nil, context: context, spoken: false)
        #expect(first.matches(context: context, spoken: false))
        context.memoryEnabled.toggle()
        #expect(!first.matches(context: context, spoken: false))
        let second = ConversationPromptSnapshot.resolve(previous: first, context: context, spoken: false)
        var named = ChroniclesSnapshot(exportedAt: moment("2026-12-10T00:00:00Z"))
        named.displayName = "Sam"
        context.snapshot = named
        #expect(!second.matches(context: context, spoken: false))
    }

    // MARK: 10. journal records without a day

    @Test func recordsWithoutARealDayBelongToNoWeek() {
        let undated = (0..<3).map { index in JournalRecord(id: "u\(index)", day: "", topicIDs: [], fingerprint: "f\(index)", tone: .heavy) }
        #expect(JournalDigest.heavyWeeks(undated, today: "2026-12-10", neverMention: []) == 0)
        let dated = JournalRecord(id: "d", day: "2026-12-09", topicIDs: [], fingerprint: "d", tone: .heavy)
        #expect(JournalDigest.heavyWeeks(undated + [dated], today: "2026-12-10", neverMention: []) == 1)
    }
}
