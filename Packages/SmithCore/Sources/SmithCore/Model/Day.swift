import Foundation

/// A calendar day as "yyyy-MM-dd", the form Chronicles uses. Strings compare in date order.
public enum Day {
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    public static func parse(_ s: String) -> (y: Int, m: Int, d: Int)? {
        let p = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        // A real month and day: "2026-11-00" from outside must not become index -1 somewhere
        guard p.count == 3, (1...9999).contains(p[0]), (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return (p[0], p[1], p[2])
    }

    public static func isValid(_ s: String?) -> Bool { s.flatMap(parse) != nil }

    /// Exactly "yyyy-MM-dd" and a day that exists (no 30 February, no "2026-1-5").
    /// For days that come from outside (the model's tool inputs) and are about to be saved.
    public static func isReal(_ s: String?) -> Bool {
        guard let s, s.utf8.count == 10 else { return false }
        let b = Array(s.utf8)
        for (i, c) in b.enumerated() {
            if i == 4 || i == 7 { guard c == UInt8(ascii: "-") else { return false } }
            else { guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(c) else { return false } }
        }
        guard let (y, m, d) = parse(s) else { return false }
        return d <= daysInMonth(y, m)
    }

    static func date(_ s: String) -> Date? {
        guard let (y, m, d) = parse(s) else { return nil }
        return utc.date(from: DateComponents(year: y, month: m, day: d))
    }

    static func string(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Today (or `date`) in the given time zone.
    public static func key(for date: Date = Date(), in tz: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public static func addDays(_ s: String, _ n: Int) -> String {
        guard let d = date(s), let r = utc.date(byAdding: .day, value: n, to: d) else { return s }
        return string(r)
    }

    public static func daysInMonth(_ y: Int, _ m: Int) -> Int {
        let d = utc.date(from: DateComponents(year: y, month: m, day: 1))!
        return utc.range(of: .day, in: .month, for: d)!.count
    }

    /// `s` moved by whole months, keeping its day, clamped to short months (Jan 31 → Feb 28/29).
    public static func addMonthsClamped(_ s: String, _ months: Int) -> String {
        guard let (y, m, d) = parse(s) else { return s }
        let total = (m - 1) + months
        let ny = y + Int(floor(Double(total) / 12))
        let nm = ((total % 12) + 12) % 12 + 1
        return String(format: "%04d-%02d-%02d", ny, nm, min(d, daysInMonth(ny, nm)))
    }

    public static func daysBetween(_ from: String, _ to: String) -> Int {
        guard let a = date(from), let b = date(to) else { return 0 }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    /// 1 = Sunday … 7 = Saturday
    public static func weekday(_ s: String) -> Int {
        guard let d = date(s) else { return 1 }
        return utc.component(.weekday, from: d)
    }

    /// "Mon 1 Dec"
    public static func short(_ s: String) -> String {
        guard let d = date(s) else { return s }
        return shortFormat.string(from: d)
    }

    // Made once: these are asked for on every line of a day's review.
    // (DateFormatter is safe to read from any thread once set up.)
    private static let shortFormat = formatter("EEE d MMM")
    private static let weekdayFormat = formatter("EEEE")
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = format
        return f
    }

    /// "Tuesday" / "today" / "tomorrow", relative to `today`.
    public static func relative(_ s: String, today: String) -> String {
        switch daysBetween(today, s) {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case 2...6, -6 ... -2:
            guard let d = date(s) else { return s }
            return weekdayFormat.string(from: d)
        default: return short(s)
        }
    }
}
