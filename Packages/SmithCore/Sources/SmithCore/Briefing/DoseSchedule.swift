import Foundation

/// A scheduled medication dose that hasn't been logged (taken or skipped) in Chronicles.
public struct DoseAlert: Sendable, Equatable, Hashable {
    public var medicationID: String
    public var medication: String
    public var dosage: String
    /// YYYY-MM-DD and HH:MM, as Chronicles schedules it.
    public var day: String
    public var time: String
    /// When the dose was due.
    public var due: Date

    /// For notifications: one per dose.
    public var id: String { "\(medicationID)-\(day)-\(time)" }
    public var name: String { dosage.isEmpty ? medication : "\(medication) \(dosage)" }

    /// "8:00 AM"
    public var dueText: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a"
        return f.string(from: due)
    }
}

/// Their medication schedule against what they have logged: which doses are past due and
/// not logged, and which are still to come. Doses kept from AI in Chronicles leave no logs
/// to compare with, so the caller doesn't ask then.
public enum DoseSchedule {
    /// How long after a dose's time it counts as missed.
    public static let grace: TimeInterval = 30 * 60

    /// Every scheduled dose of active, non-as-needed medications on these days that has no
    /// taken or skipped log.
    public static func unlogged(_ s: ChroniclesSnapshot, days: [String], timeZone: TimeZone = .current) -> [DoseAlert] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        var out: [DoseAlert] = []
        for day in days {
            for m in s.medications where m.isActive && m.frequency != "as_needed" {
                for t in m.scheduleTimes {
                    let time = String(t.prefix(5))
                    let logged = s.doseLogs.contains { l in
                        l.medicationID == m.id && l.date == day && l.scheduledTime == time && !l.asNeeded
                            && (l.status == "taken" || l.status == "skipped")
                    }
                    guard !logged, let due = date(day, time, cal) else { continue }
                    out.append(DoseAlert(medicationID: m.id, medication: m.name, dosage: m.dosage, day: day, time: time, due: due))
                }
            }
        }
        return out.sorted { $0.due < $1.due }
    }

    /// Today's doses more than `grace` past their time and not logged.
    public static func missed(_ s: ChroniclesSnapshot, now: Date = Date(), timeZone: TimeZone = .current) -> [DoseAlert] {
        unlogged(s, days: [Day.key(for: now, in: timeZone)], timeZone: timeZone).filter { $0.due.addingTimeInterval(grace) <= now }
    }

    /// Doses today and tomorrow whose missed moment (time + grace) is still ahead: for notifications.
    public static func upcoming(_ s: ChroniclesSnapshot, now: Date = Date(), timeZone: TimeZone = .current) -> [DoseAlert] {
        let today = Day.key(for: now, in: timeZone)
        return unlogged(s, days: [today, Day.addDays(today, 1)], timeZone: timeZone).filter { $0.due.addingTimeInterval(grace) > now }
    }

    /// The line for Smith after a message: facts only.
    public static func note(_ missed: [DoseAlert]) -> String {
        missed.isEmpty ? "Medication doses due so far today are all logged in Chronicles."
            : "Medication doses past their time today and not logged in Chronicles: "
                + missed.map { "\($0.name) (due \($0.dueText))" }.joined(separator: "; ") + "."
    }

    static func date(_ day: String, _ time: String, _ cal: Calendar) -> Date? {
        let d = day.split(separator: "-").compactMap { Int($0) }, t = time.split(separator: ":").compactMap { Int($0) }
        guard d.count == 3, t.count == 2 else { return nil }
        return cal.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: t[0], minute: t[1]))
    }
}
