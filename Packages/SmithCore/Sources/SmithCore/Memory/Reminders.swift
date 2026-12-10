import Foundation

/// Something to be reminded of. Kept in Chronicles (topic "Smith reminders") like Smith's
/// other records, so the Mac and the iPad agree and it can be read and edited there.
public struct Reminder: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var text: String
    /// YYYY-MM-DD, in their own time zone; nil = no particular day.
    public var day: String?
    /// HH:MM (24-hour); only with a day.
    public var time: String?
    public var done: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), text: String, day: String? = nil, time: String? = nil, done: Bool = false, at date: Date = Date()) {
        self.id = id; self.text = text; self.day = day; self.time = day == nil ? nil : time; self.done = done
        self.createdAt = date; self.updatedAt = date
    }

    /// A day with no time is announced at this hour.
    public static let defaultTime = "09:00"

    /// When to announce it: its day and time (09:00 when it has only a day); nil without a day.
    public func fireDate(calendar: Calendar) -> Date? {
        guard let day, let parsedDay = Day.parse(day) else { return nil }
        let fireTime = validTime(time) ?? Self.defaultTime
        return calendar.date(from: DateComponents(year: parsedDay.year, month: parsedDay.month, day: parsedDay.day, hour: Int(fireTime.prefix(2)), minute: Int(fireTime.suffix(2))))
    }

    /// "Fri 27 Nov, 15:00", "Fri 27 Nov" or "".
    public var whenText: String {
        guard let day else { return "" }
        return Day.short(day) + (time.map { ", \($0)" } ?? "")
    }

    /// Still to come first (soonest first), then the ones with no day (newest first).
    public static func ordered(_ items: [Reminder]) -> [Reminder] {
        items.sorted { first, second in
            switch (first.day, second.day) {
            case (let firstDay?, let secondDay?): (firstDay, first.time ?? "") < (secondDay, second.time ?? "")
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): first.createdAt > second.createdAt
            }
        }
    }

    public static let maxText = 300
}

/// Their reminders: add one, list them, tick one off, change or remove one.
public struct RemindersTool: LocalTool {
    let list: @Sendable () async -> [Reminder]
    /// Adds it, or replaces the one with the same id.
    let save: @Sendable (Reminder) async -> Void
    let remove: @Sendable (UUID) async -> Void
    let today: @Sendable () -> String
    let now: @Sendable () -> Date

    public init(list: @escaping @Sendable () async -> [Reminder], save: @escaping @Sendable (Reminder) async -> Void,
                remove: @escaping @Sendable (UUID) async -> Void, today: @escaping @Sendable () -> String,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.list = list; self.save = save; self.remove = remove; self.today = today; self.now = now
    }

    public var changesData: Bool { true }
    public var name: String { "reminders" }
    public var description: String {
        "Their reminders (the Reminders page). add: something to be reminded of, with a day and time when they gave one; it notifies them then (09:00 when there is a day and no time). list: what's on the list. done: tick one off. change: its words, day or time. remove: delete one. A reminder is a nudge at a moment; something to do goes in tasks, and something to know about them goes in memory."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["add", "list", "done", "change", "remove"]],
            "text": ["type": "string", "description": "add: what to remind them of, in their words. change: the new words."],
            "reminder": ["type": "string", "description": "done, change, remove: words from the reminder"],
            "date": ["type": "string", "description": "YYYY-MM-DD, or \"none\""],
            "time": ["type": "string", "description": "HH:MM (24-hour), or \"none\""],
            "explicit": explicitProperty,
        ], "required": ["action", "explicit"], "additionalProperties": false]
    }

    func line(_ reminder: Reminder) -> String { reminder.whenText.isEmpty ? reminder.text : "\(reminder.text) (\(reminder.whenText))" }

    /// A time with no day means the next time that hour comes round: today, or tomorrow
    /// when it has already passed.
    func nextDay(for time: String) -> String {
        time > ChroniclesShapes.clockTime(now(), calendar: .current) ? today() : Day.addDays(today(), 1)
    }

    /// A reminder for a moment that has gone would never notify: said plainly, not saved.
    /// (One for today with no time stays on today's list; see `quietToday`.)
    func alreadyPast(_ reminder: Reminder) -> String? {
        guard let day = reminder.day else { return nil }
        let gone = reminder.time == nil ? day < today() : (reminder.fireDate(calendar: .current).map { $0 <= now() } ?? false)
        guard gone else { return nil }
        return "That time has already passed (\(reminder.whenText)), so no reminder was set. Ask them when they'd like it instead."
    }

    /// For today with no time, after the hour a day-only reminder is announced: it is
    /// on today's list, and the model is told there will be no notification.
    func quietToday(_ reminder: Reminder) -> String {
        guard reminder.time == nil, reminder.day == today(), let announceAt = reminder.fireDate(calendar: .current), announceAt <= now() else { return "" }
        return " It is on today's list; \(Reminder.defaultTime) has passed, so it won't notify. Give it a time if they want a nudge."
    }

    public func run(_ input: JSONValue) async throws -> String {
        let all = await list()
        let open = Reminder.ordered(all.filter { !$0.done })
        let action = input["action"]?.string ?? "list"
        if action == "list" {
            guard !open.isEmpty else { return "No reminders." }
            let today = today()
            return open.map { reminder in
                let late = reminder.day.map { $0 < today } ?? false
                return "- \(line(reminder))\(late ? " [past]" : reminder.day == today ? " [today]" : "")"
            }.joined(separator: "\n")
        }

        // A day and a time, as given
        var day: String?? = nil, time: String?? = nil
        if let dateText = input["date"]?.string {
            if isClear(dateText) { day = .some(nil) } else if let validatedDay = validDay(dateText) { day = .some(validatedDay) } else { return "date must be YYYY-MM-DD or \"none\"." }
        }
        if let timeText = input["time"]?.string {
            if isClear(timeText) { time = .some(nil) } else if let validatedTime = validTime(timeText) { time = .some(validatedTime) } else { return "time must be HH:MM (24-hour) or \"none\"." }
        }
        let text = String((input["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(Reminder.maxText))

        if action == "add" {
            guard !text.isEmpty else { return "What should the reminder say?" }
            var reminderDay = day ?? nil
            let reminderTime = time ?? nil
            if reminderDay == nil, let reminderTime { reminderDay = nextDay(for: reminderTime) }
            let newReminder = Reminder(text: text, day: reminderDay, time: reminderTime, at: now())
            if let problem = alreadyPast(newReminder) { return problem }
            guard input["explicit"]?.bool == true else { return askFirst("set a reminder: \(line(newReminder))") }
            await save(newReminder)
            return "Reminder set: \(line(newReminder))." + (reminderDay == nil ? " It has no day, so it sits on the list without a notification." : quietToday(newReminder))
        }

        let query = input["reminder"]?.string ?? ""
        let (match, candidates) = bestMatch(open, name: \.text, query: query)
        guard var reminder = match else {
            return candidates.isEmpty ? "No reminder matches \"\(query)\"." : "Which one? \(candidates.joined(separator: " | "))"
        }
        switch action {
        case "done":
            guard input["explicit"]?.bool == true else { return askFirst("tick off the reminder \"\(reminder.text)\"") }
            reminder.done = true; reminder.updatedAt = now()
            await save(reminder)
            return "Ticked off: \(reminder.text)."
        case "remove":
            guard input["explicit"]?.bool == true else { return askFirst("delete the reminder \"\(reminder.text)\"") }
            await remove(reminder.id)
            return "Removed the reminder: \(reminder.text)."
        case "change":
            let was = line(reminder)
            if !text.isEmpty { reminder.text = text }
            if let day { reminder.day = day; if day == nil { reminder.time = nil } }
            if let time { reminder.time = time }
            if let reminderTime = reminder.time, reminder.day == nil { reminder.day = nextDay(for: reminderTime) }
            // Only a new time for one that is on today: later today, or tomorrow if that hour has gone
            else if let newTime = time ?? nil, day == nil, reminder.day == today() { reminder.day = nextDay(for: newTime) }
            if day != nil || time != nil, let problem = alreadyPast(reminder) { return problem }
            guard line(reminder) != was else { return "Nothing to change on \"\(reminder.text)\"." }
            guard input["explicit"]?.bool == true else { return askFirst("change the reminder to: \(line(reminder))") }
            reminder.updatedAt = now()
            await save(reminder)
            return "Reminder changed: \(line(reminder))." + quietToday(reminder)
        default:
            return "action must be add, list, done, change or remove."
        }
    }
}
