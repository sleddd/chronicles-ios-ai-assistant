import Foundation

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

    /// Today (or `date`) in the given time zone.
    public static func key(for date: Date = Date(), in timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
    }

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

    // Made once: these are asked for on every line of a day's review.
    // (DateFormatter is safe to read from any thread once set up.)
    private static let shortFormat = formatter("EEE d MMM")
    private static let weekdayFormat = formatter("EEEE")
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
