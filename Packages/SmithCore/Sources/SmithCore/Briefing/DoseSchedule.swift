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

    /// "8:00 AM": the clock time it was scheduled at, where they are (the time zone the
    /// schedule was read in), never the device's own.
    public var dueText: String { DoseSchedule.twelveHourText(time) ?? time }
}

/// Their medication schedule against what they have logged: which doses are past due and
/// not logged, and which are still to come. Doses kept from AI in Chronicles leave no logs
/// to compare with, so the caller doesn't ask then.
public enum DoseSchedule {
    /// How long after a dose's time it counts as missed.
    public static let grace: TimeInterval = 30 * 60

    /// Every scheduled dose of active, non-as-needed medications on these days that has no
    /// taken or skipped log.
    public static func unlogged(_ snapshot: ChroniclesSnapshot, days: [String], timeZone: TimeZone = .current) -> [DoseAlert] {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        var alerts: [DoseAlert] = []
        for day in days {
            for medication in snapshot.medications where medication.isActive && medication.frequency != "as_needed" {
                for scheduledTime in medication.scheduleTimes {
                    let time = clockTime(scheduledTime)
                    let logged = snapshot.doseLogs.contains { doseLog in
                        doseLog.medicationID == medication.id && doseLog.date == day && clockTime(doseLog.scheduledTime) == time && !doseLog.asNeeded
                            && (doseLog.status == "taken" || doseLog.status == "skipped")
                    }
                    guard !logged, let due = date(day, time, calendar) else { continue }
                    alerts.append(DoseAlert(medicationID: medication.id, medication: medication.name, dosage: medication.dosage, day: day, time: time, due: due))
                }
            }
        }
        return alerts.sorted { $0.due < $1.due }
    }

    /// Today's doses more than `grace` past their time and not logged.
    public static func missed(_ snapshot: ChroniclesSnapshot, now: Date = Date(), timeZone: TimeZone = .current) -> [DoseAlert] {
        unlogged(snapshot, days: [Day.key(for: now, in: timeZone)], timeZone: timeZone).filter { $0.due.addingTimeInterval(grace) <= now }
    }

    /// Doses today and tomorrow whose missed moment (time + grace) is still ahead: for notifications.
    public static func upcoming(_ snapshot: ChroniclesSnapshot, now: Date = Date(), timeZone: TimeZone = .current) -> [DoseAlert] {
        let today = Day.key(for: now, in: timeZone)
        return unlogged(snapshot, days: [today, Day.addDays(today, 1)], timeZone: timeZone).filter { $0.due.addingTimeInterval(grace) > now }
    }

    /// The line for Smith after a message: facts only.
    public static func note(_ missed: [DoseAlert]) -> String {
        missed.isEmpty ? "Medication doses due so far today are all logged in Chronicles."
            : "Medication doses past their time today and not logged in Chronicles: "
                + missed.map { "\($0.name) (due \($0.dueText))" }.joined(separator: "; ") + "."
    }

    /// A schedule time as "HH:mm": "8:00", "08:00" and "08:00:00" are all "08:00", so a dose
    /// scheduled one way and logged the other still match. Anything else: its first five characters.
    static func clockTime(_ text: String) -> String {
        let timeParts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard timeParts.count >= 2, let hour = Int(timeParts[0]), let minute = Int(timeParts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return String(text.prefix(5)) }
        return String(format: "%02d:%02d", hour, minute)
    }

    /// "08:00" → "8:00 AM", "13:05" → "1:05 PM"; nil when it isn't a clock time.
    static func twelveHourText(_ time: String) -> String? {
        let timeParts = clockTime(time).split(separator: ":")
        guard timeParts.count == 2, let hour = Int(timeParts[0]), let minute = Int(timeParts[1]), (0...23).contains(hour) else { return nil }
        let hourOnDial = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d %@", hourOnDial, minute, hour < 12 ? "AM" : "PM")
    }

    static func date(_ day: String, _ time: String, _ calendar: Calendar) -> Date? {
        let dayParts = day.split(separator: "-").compactMap { Int($0) }, timeParts = time.split(separator: ":").compactMap { Int($0) }
        guard dayParts.count == 3, timeParts.count == 2 else { return nil }
        return calendar.date(from: DateComponents(year: dayParts[0], month: dayParts[1], day: dayParts[2], hour: timeParts[0], minute: timeParts[1]))
    }
}
