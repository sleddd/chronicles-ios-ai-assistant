import Foundation
import Synchronization

/// A calendar day as "yyyy-MM-dd", the form Chronicles uses. Strings compare in date order.
public enum Day {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    public static func parse(_ text: String) -> (year: Int, month: Int, day: Int)? {
        let dateParts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        // A real month and day: "2026-11-00" from outside must not become index -1 somewhere
        guard dateParts.count == 3, (1...9999).contains(dateParts[0]), (1...12).contains(dateParts[1]), (1...31).contains(dateParts[2]) else { return nil }
        return (dateParts[0], dateParts[1], dateParts[2])
    }

    public static func isValid(_ text: String?) -> Bool { text.flatMap(parse) != nil }

    /// Exactly "yyyy-MM-dd" and a day that exists (no 30 February, no "2026-1-5").
    /// For days that come from outside (the model's tool inputs) and are about to be saved.
    public static func isReal(_ text: String?) -> Bool {
        guard let text, text.utf8.count == 10 else { return false }
        let bytes = Array(text.utf8)
        for (position, byte) in bytes.enumerated() {
            if position == 4 || position == 7 { guard byte == UInt8(ascii: "-") else { return false } }
            else { guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return false } }
        }
        guard let (year, month, dayOfMonth) = parse(text) else { return false }
        return dayOfMonth <= daysInMonth(year, month)
    }

    static func date(_ text: String) -> Date? {
        guard let (year, month, dayOfMonth) = parse(text) else { return nil }
        return utc.date(from: DateComponents(year: year, month: month, day: dayOfMonth))
    }

    static func string(_ date: Date) -> String {
        let components = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
    }

    /// How many characters a day key has ("yyyy-MM-dd").
    public static let keyLength = 10

    /// Today (or `date`) in the given time zone.
    public static func key(for date: Date = Date(), in timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
    }

    /// The local calendar day of an ISO 8601 timestamp ("2026-12-10T05:00:00.000Z" is
    /// "2026-12-09" in Los Angeles). A bare "yyyy-MM-dd" is already a day and is kept as is.
    /// nil when the text is neither.
    public static func localDay(fromISO timestamp: String, in timeZone: TimeZone = .current) -> String? {
        if isReal(timestamp) { return timestamp }
        guard let moment = parseTimestamp(timestamp) else { return nil }
        return key(for: moment, in: timeZone)
    }

    /// The moment an ISO 8601 timestamp names, with or without fractional seconds.
    static func moment(fromISO timestamp: String) -> Date? {
        isoWithFractionalSeconds.date(from: timestamp) ?? isoWholeSeconds.date(from: timestamp)
    }

    private static func parseTimestamp(_ timestamp: String) -> Date? { moment(fromISO: timestamp) }

    // Made once and shared: ISO8601DateFormatter is documented thread-safe (hence the
    // nonisolated(unsafe): the type is not marked Sendable), and these are never changed
    // after they are set up (making one costs far more than reading with it).
    nonisolated(unsafe) private static let isoWithFractionalSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let isoWholeSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// A full ISO 8601 timestamp in UTC ("2026-12-10T05:00:00Z"), for what the model reads.
    static func isoString(_ moment: Date) -> String { isoWholeSeconds.string(from: moment) }

    public static func addDays(_ day: String, _ count: Int) -> String {
        guard let startDate = date(day), let movedDate = utc.date(byAdding: .day, value: count, to: startDate) else { return day }
        return string(movedDate)
    }

    public static func daysInMonth(_ year: Int, _ month: Int) -> Int {
        let firstOfMonth = utc.date(from: DateComponents(year: year, month: month, day: 1))!
        return utc.range(of: .day, in: .month, for: firstOfMonth)!.count
    }

    /// `day` moved by whole months, keeping its day, clamped to short months (Jan 31 → Feb 28/29).
    public static func addMonthsClamped(_ day: String, _ months: Int) -> String {
        guard let (year, month, dayOfMonth) = parse(day) else { return day }
        let total = (month - 1) + months
        let newYear = year + Int(floor(Double(total) / 12))
        let newMonth = ((total % 12) + 12) % 12 + 1
        return String(format: "%04d-%02d-%02d", newYear, newMonth, min(dayOfMonth, daysInMonth(newYear, newMonth)))
    }

    public static func daysBetween(_ from: String, _ to: String) -> Int {
        guard let fromDate = date(from), let toDate = date(to) else { return 0 }
        return Int((toDate.timeIntervalSince(fromDate) / 86_400).rounded())
    }

    /// 1 = Sunday … 7 = Saturday
    public static func weekday(_ day: String) -> Int {
        guard let parsedDate = date(day) else { return 1 }
        return utc.component(.weekday, from: parsedDate)
    }

    /// "Mon 1 Dec"
    public static func short(_ day: String) -> String {
        guard let parsedDate = date(day) else { return day }
        return shortFormat.string(from: parsedDate)
    }

    /// How long ago a day was, counted from today, with the day itself as a frame of reference:
    /// "today", "yesterday, Fri 11 Dec", "3 days ago, Wed 9 Dec", "2 weeks ago, Mon 23 Nov". A day
    /// still to come reads as `relative` does.
    public static func ago(_ day: String, today: String) -> String {
        let days = daysBetween(day, today)
        let howLongAgo: String
        switch days {
        case ..<0: return relative(day, today: today)
        case 0: return "today"
        case 1: howLongAgo = "yesterday"
        case 2..<14: howLongAgo = "\(days) days ago"
        case 14..<60: howLongAgo = "\(days / 7) weeks ago"
        default: howLongAgo = "\(days / 30) months ago"
        }
        return howLongAgo + ", " + short(day)
    }

    /// "Saturday 12 December 2026"
    public static func long(_ day: String) -> String {
        guard let parsedDate = date(day) else { return day }
        return longFormat.string(from: parsedDate)
    }

    // Made once: these are asked for on every line of a day's review.
    // (DateFormatter is safe to read from any thread once set up.)
    private static let shortFormat = formatter("EEE d MMM")
    private static let weekdayFormat = formatter("EEEE")
    private static let longFormat = formatter("EEEE d MMMM yyyy")
    private static func formatter(_ format: String) -> DateFormatter {
        let dateFormatter = DateFormatter()
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        dateFormatter.locale = Locale(identifier: "en_GB")
        dateFormatter.dateFormat = format
        return dateFormatter
    }

    /// "Tuesday" / "today" / "tomorrow", relative to `today`.
    public static func relative(_ day: String, today: String) -> String {
        switch daysBetween(today, day) {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case 2...6, -6 ... -2:
            guard let parsedDate = date(day) else { return day }
            return weekdayFormat.string(from: parsedDate)
        default: return short(day)
        }
    }
}

/// Weekdays as Chronicles numbers them: 0 = Sunday … 6 = Saturday.
public enum Weekdays {
    public static let range = 0...6

    /// Only real weekdays, each once, in order: a number from outside (9, -1) is never kept,
    /// so nothing indexes past a list of seven names.
    public static func valid(_ days: [Int]) -> [Int] { Array(Set(days.filter(range.contains))).sorted() }

    /// The weekdays in an entry field (numbers, or numbers written as text).
    static func parse(_ field: JSONValue?) -> [Int] {
        valid((field?.array ?? []).compactMap { dayValue in dayValue.int ?? dayValue.string.flatMap { Int($0) } })
    }

    /// Whether `day` falls on one of `days`; no days at all means every day.
    public static func includes(_ days: [Int], _ day: String) -> Bool {
        days.isEmpty || days.contains(Day.weekday(day) - 1)
    }
}

/// Date formatters made once for each pattern, locale and time zone, and shared. A formatter
/// is only read from once made (never changed), which is safe from any thread.
enum SharedDateFormatters {
    private static let made = Mutex<[String: DateFormatter]>([:])

    static func formatter(_ pattern: String, locale: String, timeZone: TimeZone) -> DateFormatter {
        let key = "\(pattern)|\(locale)|\(timeZone.identifier)"
        return made.withLock { formatters in
            if let existing = formatters[key] { return existing }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: locale)
            formatter.timeZone = timeZone
            formatter.dateFormat = pattern
            formatters[key] = formatter
            return formatter
        }
    }
}
