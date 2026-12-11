import Foundation

/// A bill as Smith keeps it: the schedule only. No amounts, notes, categories
/// or payment details ever reach this type (plan, section 10).
public struct BillSchedule: Codable, Equatable, Sendable, Identifiable {
    public enum Frequency: String, Codable, Sendable { case weekly, biweekly, monthly, quarterly, yearly, once }

    public var id: String
    public var name: String
    public var isSubscription: Bool
    public var frequency: Frequency
    /// Any one due date; the schedule repeats from it.
    public var anchorDue: String
    public var autopay: Bool
    public var paused: Bool
    /// Due dates marked paid in Chronicles. Worked out at import (part payments
    /// count once they add up), then the amounts are dropped.
    public var paidDues: Set<String>

    public init(id: String, name: String, isSubscription: Bool, frequency: Frequency, anchorDue: String,
                autopay: Bool, paused: Bool, paidDues: Set<String>) {
        self.id = id; self.name = name; self.isSubscription = isSubscription; self.frequency = frequency
        self.anchorDue = anchorDue; self.autopay = autopay; self.paused = paused; self.paidDues = paidDues
    }

    private var monthStep: Int? { [.monthly: 1, .quarterly: 3, .yearly: 12][frequency] }
    private var dayStep: Int? { [.weekly: 7, .biweekly: 14][frequency] }

    func occurrence(_ index: Int) -> String {
        if let monthsPerStep = monthStep { return Day.addMonthsClamped(anchorDue, index * monthsPerStep) }
        if let daysPerStep = dayStep { return Day.addDays(anchorDue, index * daysPerStep) }
        return anchorDue
    }

    /// The most due dates one call returns.
    static let maxDueDates = 400
    /// The most occurrences one call steps through (finding the start and walking to the end),
    /// so no due date or range from outside can keep it looping.
    static let maxSteps = 5000
    /// The average month in days, to guess where a month-stepped schedule reaches a day.
    static let averageMonthDays = 30.44

    /// Every due date in [start, end], inclusive. Same rules as Chronicles' `billDueDates`.
    /// Nothing for a due date or range that isn't a real day.
    public func dueDates(from start: String, to end: String) -> [String] {
        guard Day.isReal(anchorDue), Day.isReal(start), Day.isReal(end), start <= end else { return [] }
        if frequency == .once { return anchorDue >= start && anchorDue <= end ? [anchorDue] : [] }
        let stepDays = dayStep.map(Double.init) ?? Double(monthStep ?? 1) * Self.averageMonthDays
        var startIndex = Int(floor(Double(Day.daysBetween(anchorDue, start)) / stepDays)) - 1
        var steps = 0
        while occurrence(startIndex) >= start {
            startIndex -= 1; steps += 1
            if steps > Self.maxSteps { return [] }
        }
        var dueDays: [String] = []
        var occurrenceIndex = startIndex + 1
        while steps <= Self.maxSteps, dueDays.count < Self.maxDueDates {
            let day = occurrence(occurrenceIndex)
            if day > end { break }
            if day >= start { dueDays.append(day) }
            occurrenceIndex += 1; steps += 1
        }
        return dueDays
    }

    public func nextDue(from day: String) -> String? {
        if frequency == .once { return anchorDue >= day ? anchorDue : nil }
        return dueDates(from: day, to: Day.addMonthsClamped(day, 13)).first
    }

    /// How far back an unpaid due date is still raised as overdue, in days. Older ones are
    /// not: a bill paid outside Chronicles and never marked would otherwise stay overdue forever.
    public static let overdueLookbackDays = 31

    /// The next due date not marked paid: after the last paid one, or (before any
    /// payment) the next one from a week ago, so a bill that just came due shows as overdue.
    /// (Chronicles' rule: marking a bill paid records this date.)
    public func nextUnpaidDue(today: String) -> String? {
        let last = paidDues.max()
        if frequency == .once { return last == nil ? anchorDue : nil }
        if let last { return nextDue(from: Day.addDays(last, 1)) }
        return nextDue(from: Day.addDays(today, -7))
    }

    /// The unpaid due date before today to raise as overdue, if any: never for autopay (it pays
    /// itself; not marking it paid in Chronicles doesn't make it late), and only within the
    /// last `overdueLookbackDays` (the oldest unpaid date in that window).
    public func overdue(today: String) -> String? {
        guard !autopay else { return nil }
        let earliest = Day.addDays(today, -Self.overdueLookbackDays)
        if frequency == .once {
            guard paidDues.isEmpty, anchorDue >= earliest, anchorDue < today else { return nil }
            return anchorDue
        }
        guard let unpaid = nextUnpaidDue(today: today), unpaid < today else { return nil }
        if unpaid >= earliest { return unpaid }
        // Long unpaid: the first due date inside the window that isn't marked paid
        return dueDates(from: earliest, to: Day.addDays(today, -1)).first { dueDay in !paidDues.contains(dueDay) }
    }
}

/// What the AI sees about one upcoming bill.
public struct BillDue: Equatable, Sendable {
    public var name: String
    public var due: String
    public var paid: Bool
    public var autopay: Bool

    /// "Rent, due Monday 1 Dec, not paid yet" — never an amount.
    public func line(today: String) -> String {
        let relativeDay = Day.relative(due, today: today)
        let when = relativeDay == Day.short(due) ? relativeDay : "\(relativeDay) (\(Day.short(due)))"
        let dueText = due < today ? "was due \(when)" : "due \(when)"
        let status = paid ? "paid" : (autopay ? "autopay" : "not marked paid yet")
        return "\(name), \(dueText), \(status)"
    }
}

public enum BillsDue {
    /// Bills due in the next `days` days, plus any unpaid ones already overdue.
    /// Bills marked private are named "a bill".
    public static func upcoming(_ bills: [BillSchedule], today: String, days: Int, privateIDs: Set<String> = []) -> [BillDue] {
        let end = Day.addDays(today, days)
        var upcomingDues: [BillDue] = []
        for bill in bills where !bill.paused {
            let name = privateIDs.contains(bill.id) ? "a bill" : bill.name
            if let unpaid = bill.overdue(today: today) {
                upcomingDues.append(BillDue(name: name, due: unpaid, paid: false, autopay: bill.autopay))
            }
            for dueDay in bill.dueDates(from: today, to: end) {
                upcomingDues.append(BillDue(name: name, due: dueDay, paid: bill.paidDues.contains(dueDay), autopay: bill.autopay))
            }
        }
        return upcomingDues.sorted { ($0.due, $0.name) < ($1.due, $1.name) }
    }
}
