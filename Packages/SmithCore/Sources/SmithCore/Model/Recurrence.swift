import Foundation

/// Repeating events and meetings. A port of Chronicles' `utils/recurrence.ts`:
/// daily/weekly step from the start; weekly lands on the chosen weekdays (the
/// start's weekday when none); monthly keeps the start's day (clamped to short
/// months); yearly the same month and day (Feb 29 → Feb 28). Until is inclusive.
public struct RepeatRule: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case daily, weekly, monthly, yearly }
    public var kind: Kind
    public var every: Int
    /// Weekly: 0 = Sunday … 6 = Saturday
    public var days: [Int]
    /// Last day it may land on, "" = no end
    public var until: String

    public init(kind: Kind, every: Int = 1, days: [Int] = [], until: String = "") {
        self.kind = kind; self.every = every; self.days = days; self.until = until
    }

    /// From an entry's custom fields; nil when it doesn't repeat.
    public init?(fields customFields: JSONValue) {
        guard let raw = customFields["repeat"]?.string, let kind = Kind(rawValue: raw) else { return nil }
        let everyRaw = customFields["repeatEvery"].flatMap { $0.double ?? $0.string.flatMap(Double.init) } ?? 1
        // Clamped as a Double first: Int(1e30) would stop the app
        let every = Int(max(1, min(99, everyRaw.isFinite ? everyRaw : 1)))
        let days = Array(Set((customFields["repeatDays"]?.array ?? []).compactMap { $0.int ?? $0.string.flatMap(Int.init) }
            .filter { (0...6).contains($0) })).sorted()
        let until = customFields["repeatUntil"]?.string.flatMap { Day.isValid($0) && $0.count == 10 ? $0 : nil } ?? ""
        self.init(kind: kind, every: every, days: days, until: until)
    }
}

public enum Recurrence {
    /// The days in [from, to] (inclusive) an entry starting on `start` lands on, oldest first.
    public static func occurrences(start: String, rule: RepeatRule?, from: String, to: String, limit: Int = 1000) -> [String] {
        guard Day.isValid(start), start.count == 10 else { return [] }
        guard let rule else { return start >= from && start <= to ? [start] : [] }
        let last = !rule.until.isEmpty && rule.until < to ? rule.until : to
        let first = start > from ? start : from
        if first > last { return [] }
        var occurrenceDays: [String] = []
        func push(_ day: String) { if day >= first && day <= last && occurrenceDays.count < limit { occurrenceDays.append(day) } }
        // A decoded rule could carry 0 or less, which would divide by zero or never advance
        let every = max(1, rule.every)

        switch rule.kind {
        case .daily:
            let skip = max(0, Int(ceil(Double(Day.daysBetween(start, first)) / Double(every))))
            var occurrenceDay = Day.addDays(start, skip * every)
            while occurrenceDay <= last && occurrenceDays.count < limit { push(occurrenceDay); occurrenceDay = Day.addDays(occurrenceDay, every) }
        case .weekly:
            let weekdayIndex = { (date: String) in Day.weekday(date) - 1 } // 0 = Sunday
            let days = rule.days.isEmpty ? [weekdayIndex(start)] : rule.days
            let weekOf = { (date: String) in Day.addDays(date, -weekdayIndex(date)) }
            let startWeek = weekOf(start)
            let weeks = max(0, Int(floor(Double(Day.daysBetween(startWeek, weekOf(first))) / 7 / Double(every))))
            var weekStart = Day.addDays(startWeek, weeks * 7 * every)
            while weekStart <= last && occurrenceDays.count < limit {
                for day in days { push(Day.addDays(weekStart, day)) }
                weekStart = Day.addDays(weekStart, 7 * every)
            }
        case .monthly:
            guard let startParts = Day.parse(start), let firstParts = Day.parse(first) else { return [] }
            var monthOffset = max(0, Int(floor(Double((firstParts.year - startParts.year) * 12 + firstParts.month - startParts.month) / Double(every))) - 1) * every
            while true {
                let occurrenceDay = dayOfMonth(startParts.year, startParts.month + monthOffset, startParts.day)
                if occurrenceDay > last || occurrenceDays.count >= limit { break }
                push(occurrenceDay); monthOffset += every
            }
        case .yearly:
            guard let startParts = Day.parse(start), let firstParts = Day.parse(first) else { return [] }
            var yearOffset = max(0, Int(floor(Double(firstParts.year - startParts.year) / Double(every))) - 1) * every
            while true {
                let occurrenceDay = dayOfMonth(startParts.year + yearOffset, startParts.month, startParts.day)
                if occurrenceDay > last || occurrenceDays.count >= limit { break }
                push(occurrenceDay); yearOffset += every
            }
        }
        return occurrenceDays
    }

    /// Day `day` of month `month` (may overflow past 12) in year `year`, clamped to the month's last day.
    static func dayOfMonth(_ year: Int, _ month: Int, _ day: Int) -> String {
        let total = month - 1
        let normalizedYear = year + Int(floor(Double(total) / 12))
        let normalizedMonth = ((total % 12) + 12) % 12 + 1
        return String(format: "%04d-%02d-%02d", normalizedYear, normalizedMonth, min(day, Day.daysInMonth(normalizedYear, normalizedMonth)))
    }
}
