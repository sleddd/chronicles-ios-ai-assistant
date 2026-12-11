import Foundation

/// Patterns worth a gentle word (plan: "The exception: when he's genuinely
/// concerned"). Simple rules on the device; Smith raises each at most once a week.
public struct Concern: Equatable, Sendable, Identifiable {
    public enum Area: String, Codable, CaseIterable, Sendable {
        case habits, medication, deadlines, goals, mood
        public var label: String {
            switch self {
            case .habits: "Habits"; case .medication: "Medication"; case .deadlines: "Overdue deadlines"
            case .goals: "Stalled goals"; case .mood: "Heavy weeks"
            }
        }
    }
    /// Stable key, e.g. "habit:123", so the once-a-week rule tracks it.
    public var id: String
    public var area: Area
    /// A note for Smith's context, not words to say verbatim.
    public var note: String
}

public struct ConcernSettings: Codable, Equatable, Sendable {
    public var disabledAreas: Set<Concern.Area> = []
    /// Concern id → day it was last raised.
    public var lastRaised: [String: String] = [:]
    /// Concern id → day the person said "not now" / "I know".
    public var dismissed: [String: String] = [:]
    public init() {}
}

public enum Concerns {
    public static let quietDays = 7
    /// How long a habit that was being done goes unchecked before it is a concern.
    static let habitQuietDays = 14

    public static func find(in snapshot: ChroniclesSnapshot, journal: [JournalRecord], today: String,
                            neverMention: Set<String>) -> [Concern] {
        var concerns: [Concern] = []
        for habit in snapshot.habits where habit.isActive {
            // Only for habits that were being done at some point, and only after two weeks.
            guard let lastDoneDay = habit.lastDone(before: today) else { continue }
            let daysSince = Day.daysBetween(lastDoneDay, today)
            guard daysSince >= Self.habitQuietDays else { continue }
            let weeks = daysSince / 7
            concerns.append(Concern(id: "habit:\(habit.id)", area: .habits,
                               note: "\(habit.name) hasn't been checked off in \(weeks) weeks (last \(Day.short(lastDoneDay)))."))
        }
        let weekAgo = Day.addDays(today, -7)
        let missed = snapshot.doseLogs.filter { doseLog in doseLog.date >= weekAgo && doseLog.date < today && doseLog.status == "skipped" && !doseLog.asNeeded }
        if missed.count >= 2 {
            let names = Set(missed.compactMap { doseLog in snapshot.medications.first { $0.id == doseLog.medicationID }?.name }).sorted()
            concerns.append(Concern(id: "doses:\(names.joined(separator: ","))", area: .medication,
                               note: "\(missed.count) medication doses marked skipped in the past week (\(names.joined(separator: ", ")))."))
        }
        let overdue = snapshot.tasks.filter { task in task.isOpen && task.status != .backlog && (task.deadline ?? "9999") < today }
        if overdue.count >= 3 {
            concerns.append(Concern(id: "overdue", area: .deadlines, note: "\(overdue.count) tasks are past their deadline."))
        }
        for goal in snapshot.goals where goal.status != "completed" && goal.status != "paused" {
            if let targetDate = goal.targetDate, targetDate < today {
                concerns.append(Concern(id: "goal:\(goal.id)", area: .goals,
                                   note: "The goal \"\(goal.title)\" passed its target date (\(Day.short(targetDate))) and isn't complete."))
            }
        }
        let heavy = JournalDigest.heavyWeeks(journal, today: today, neverMention: neverMention)
        if heavy >= 2 {
            concerns.append(Concern(id: "mood", area: .mood, note: "They've had a lot on for \(heavy) weeks, going by a rough automatic read of their journal. Not a sign of "
                               + "anything wrong with them. If you mention it at all, do it once and lightly, as a friend who has noticed "
                               + "they've been carrying a lot: never as worry about their mood or mental health."))
        }
        return concerns
    }

    /// The ones Smith may raise today: area on, not raised or dismissed in the last week.
    public static func raisable(_ all: [Concern], settings: ConcernSettings, today: String) -> [Concern] {
        all.filter { concern in
            guard !settings.disabledAreas.contains(concern.area) else { return false }
            let recent = { (day: String?) in day.map { Day.daysBetween($0, today) < quietDays } ?? false }
            return !recent(settings.lastRaised[concern.id]) && !recent(settings.dismissed[concern.id])
        }
    }
}
