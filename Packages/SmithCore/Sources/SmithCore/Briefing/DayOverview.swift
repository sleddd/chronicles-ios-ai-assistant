import Foundation

/// What's going on today, worked out from the snapshot. Used for the home
/// screen chips, the morning briefing and Smith's day context.
public struct DayOverview: Equatable, Sendable {
    public struct Event: Equatable, Sendable {
        public var title: String
        public var time: String?
        public var endTime: String?
        public var allDay: Bool
        public var location: String?
        public var isMeeting: Bool
    }
    public struct Dose: Equatable, Sendable {
        public var medication: String
        public var dosage: String
        public var time: String
        /// taken / skipped / pending
        public var status: String
        public var medicationID: String = ""
    }
    /// A habit due today: check-ins so far and how many it wants.
    public struct HabitToday: Equatable, Sendable {
        public var id: String
        public var name: String
        public var count: Int
        public var target: Int
        /// Done for today: the day's target reached (a weekly habit: checked in today).
        public var done: Bool { count >= target }
    }
    /// One routine at one of its times today.
    public struct ExerciseSlot: Equatable, Sendable {
        public var routine: Routine
        public var time: String
        public var key: String
        /// The Exercise entry logged for it, when it's done.
        public var sessionID: String?
        public var done: Bool { sessionID != nil }
    }

    public var today: String
    public var events: [Event]
    public var tasksToday: [PlanTask]
    public var overdue: [PlanTask]
    /// Open tasks with a deadline in the next 3 days (not already listed for today).
    public var deadlinesSoon: [PlanTask]
    public var doses: [Dose]
    public var bills: [BillDue]
    public var priorities: [String]
    /// An in-progress goal worth a mention, with its nearest target date.
    public var goalMention: Goal?
    /// Today's wellness check-in, if there is one.
    public var wellness: WellnessDay? = nil
    /// Task id → what's still in the way of it, in words ("Get passport", "waiting on Dana").
    public var blockedBy: [String: [String]] = [:]
    /// Today's priorities with whether each is ticked off, in their order.
    public var priorityItems: [PriorityList.Item] = []
    public var wins: [WinsList.Item] = []
    /// Every active shopping list, newest first (the first is the one Chronicles' dashboard shows).
    public var shoppingLists: [ShoppingList] = []
    public var habits: [HabitToday] = []
    public var exercise: [ExerciseSlot] = []

    public var openTasksToday: Int { tasksToday.filter(\.isOpen).count }

    public var nextEvent: Event? {
        events.first { !$0.allDay }
    }

    /// Open tasks for today and overdue ones that something is in the way of.
    public var blockedTasks: [PlanTask] {
        (tasksToday + overdue).filter { $0.isOpen && !(blockedBy[$0.id] ?? []).isEmpty }
    }

    /// The next event still to come at `time` ("HH:MM"), else nil.
    public func nextEvent(after time: String) -> Event? {
        events.first { !$0.allDay && ($0.time ?? "") >= time }
    }

    /// The first open task for today that nothing is blocking: what to get on with.
    public var nextTask: PlanTask? {
        tasksToday.first { $0.isOpen && (blockedBy[$0.id] ?? []).isEmpty }
            ?? overdue.first { (blockedBy[$0.id] ?? []).isEmpty }
    }

    public static func make(_ snapshot: ChroniclesSnapshot, today: String, billDays: Int = 3,
                            privateBillIDs: Set<String> = []) -> DayOverview {
        let events = snapshot.calendar.flatMap { item -> [Event] in
            let occurrences = Recurrence.occurrences(start: item.startDate, rule: item.repeatRule, from: today, to: today)
            // A multi-day event without repeats also covers the days it spans.
            let spans = item.repeatRule == nil && item.startDate <= today && (item.endDate ?? item.startDate) >= today
            guard !occurrences.isEmpty || spans else { return [] }
            return [Event(title: item.title, time: item.allDay ? nil : item.startTime, endTime: item.endTime,
                          allDay: item.allDay || item.startTime == nil, location: item.location, isMeeting: item.isMeeting)]
        }.sorted { ($0.allDay ? "" : $0.time ?? "99") < ($1.allDay ? "" : $1.time ?? "99") }

        let open = snapshot.tasks.filter(\.isOpen)
        let todays = snapshot.tasks.filter { $0.scheduledDate == today || ($0.isOpen && $0.deadline == today) }
            .sorted(by: taskOrder)
        let todayIDs = Set(todays.map(\.id))
        let overdue = open.filter { task in
            // Planned for today although its deadline has gone: it is on today's list, once
            guard task.status != .backlog, !todayIDs.contains(task.id) else { return false }
            if let deadline = task.deadline, deadline < today { return true }
            if let scheduledDay = task.scheduledDate, scheduledDay < today, task.deadline == nil || task.deadline! < today { return true }
            return false
        }.sorted(by: taskOrder)
        let soonEnd = Day.addDays(today, 3)
        let deadlines = open.filter { task in
            guard let deadline = task.deadline else { return false }
            return deadline > today && deadline <= soonEnd && !todayIDs.contains(task.id)
        }.sorted { ($0.deadline ?? "") < ($1.deadline ?? "") }

        var doses: [Dose] = []
        for medication in snapshot.medications where medication.isActive && medication.frequency != "as_needed" {
            for time in medication.scheduleTimes {
                let log = snapshot.doseLogs.last { $0.medicationID == medication.id && $0.date == today && $0.scheduledTime == String(time.prefix(5)) && !$0.asNeeded }
                doses.append(Dose(medication: medication.name, dosage: medication.dosage, time: String(time.prefix(5)), status: log?.status ?? "pending", medicationID: medication.id))
            }
        }
        doses.sort { $0.time < $1.time }

        let priorities = snapshot.priorities.map { $0.items.filter { !$0.done }.map(\.text) } ?? []
        let habits = snapshot.habits.filter { $0.isActive && $0.isScheduled(on: today) }.map { habit in
            HabitToday(id: habit.id, name: habit.name, count: habit.count(on: today), target: habit.targetPeriod == "day" ? max(1, habit.targetCount) : 1)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let exercise = (snapshot.routines ?? []).filter { $0.runs(on: today) }.flatMap { routine in
            routine.times.map { slotTime in
                let key = routine.linkKey(day: today, time: slotTime)
                return ExerciseSlot(routine: routine, time: String(slotTime.prefix(5)), key: key, sessionID: snapshot.routineSessions?[key])
            }
        }.sorted { ($0.time, $0.routine.name) < ($1.time, $1.routine.name) }
        var blocked: [String: [String]] = [:]
        for task in todays + overdue + deadlines {
            let words = task.blockerWords(in: snapshot.tasks)
            if !words.isEmpty { blocked[task.id] = words }
        }

        let goal = snapshot.goals.filter { $0.status == "in_progress" }
            .sorted { ($0.targetDate ?? "9999") < ($1.targetDate ?? "9999") }.first

        return DayOverview(today: today, events: events, tasksToday: todays, overdue: overdue, deadlinesSoon: deadlines,
                           doses: doses, bills: BillsDue.upcoming(snapshot.bills, today: today, days: billDays, privateIDs: privateBillIDs),
                           priorities: priorities, goalMention: goal, wellness: WellnessDay.oneADay(snapshot.wellness.filter { !$0.fromAppleHealth }).first { $0.date == today },
                           blockedBy: blocked, priorityItems: snapshot.priorities?.items ?? [],
                           wins: snapshot.wins?.items ?? [], shoppingLists: snapshot.shoppingLists ?? [],
                           habits: habits, exercise: exercise)
    }

    static func taskOrder(_ first: PlanTask, _ second: PlanTask) -> Bool {
        (first.scheduledTime ?? "99", first.priorityRank, first.title) < (second.scheduledTime ?? "99", second.priorityRank, second.title)
    }

    /// Plain text for Smith's context. Facts only; Smith decides what to say.
    public func contextText(includeGoal: Bool = true) -> String {
        var lines: [String] = []
        lines.append(wellness.map { "Wellness check-in today: \($0.line)." } ?? "Wellness check-in today: not filled in yet.")
        lines.append(events.isEmpty ? "Events today: none." : "Events today:\n" + events.map { event in
            let when = event.allDay ? "all day" : [event.time, event.endTime].compactMap { $0 }.joined(separator: "–")
            return "- \(when): \(event.title)\(event.isMeeting ? " (meeting)" : "")\(event.location.map { " at \($0)" } ?? "")"
        }.joined(separator: "\n"))
        lines.append(tasksToday.isEmpty ? "Tasks planned today: none." : "Tasks planned today:\n" + tasksToday.map(taskLine).joined(separator: "\n"))
        if !overdue.isEmpty { lines.append("Overdue tasks:\n" + overdue.prefix(10).map(taskLine).joined(separator: "\n")) }
        if !deadlinesSoon.isEmpty {
            lines.append("Deadlines in the next 3 days:\n" + deadlinesSoon.map { task in
                "- \(task.title), due \(Day.relative(task.deadline ?? "", today: today))" + ((blockedBy[task.id] ?? []).isEmpty ? "" : " (blocked by: \(blockedBy[task.id]!.joined(separator: "; ")))")
            }.joined(separator: "\n"))
        }
        lines.append(bills.isEmpty ? "Bills due in the next 3 days: none." : "Bills (names and dates only):\n" + bills.map { "- " + $0.line(today: today) }.joined(separator: "\n"))
        // Their priorities list (Chronicles' dashboard), not tasks: always said, so an empty or finished list reads as one
        lines.append(PriorityList.text(priorityItems))
        if !habits.isEmpty {
            lines.append("Habits today: " + habits.map { "\($0.name) \($0.done ? "done" : $0.target > 1 ? "\($0.count) of \($0.target)" : "not yet")" }.joined(separator: "; "))
        }
        if !exercise.isEmpty {
            lines.append("Exercise today: " + exercise.map { "\($0.time) \($0.routine.name) \($0.done ? "done" : "not yet")" }.joined(separator: "; "))
        }
        // Their wins list (Chronicles' dashboard), always said like the priorities
        lines.append(WinsList.text(wins))
        for list in shoppingLists {
            let toGet = list.items.filter { !$0.checked }.map(\.name)
            lines.append("Shopping list (\(list.title)): " + (toGet.isEmpty ? "nothing left to get." : "still to get: " + toGet.joined(separator: ", ")))
        }
        if includeGoal, let goal = goalMention {
            lines.append("A goal in progress: \(goal.title)\(goal.targetDate.map { ", target \(Day.short($0))" } ?? "").")
        }
        return lines.joined(separator: "\n\n")
    }

    /// The key things happening right now, compact, for the guidance: priorities, wins, events and
    /// meetings, what's still on today's agenda, deadlines soon and what's overdue. nil when none.
    public func keyThingsText() -> String? {
        var lines: [String] = []
        if !priorityItems.isEmpty {
            lines.append("- Priorities: " + priorityItems.map { item in item.text + (item.done ? " (done)" : "") }.joined(separator: "; "))
        }
        if !wins.isEmpty { lines.append("- Wins: " + wins.map(\.text).joined(separator: "; ")) }
        if !events.isEmpty {
            lines.append("- Events and meetings today: " + events.map { event in
                let when = event.allDay ? "all day" : [event.time, event.endTime].compactMap { time in time }.joined(separator: "–")
                return (when.isEmpty ? "" : when + " ") + event.title + (event.isMeeting ? " (meeting)" : "")
            }.joined(separator: "; "))
        }
        let agenda = tasksToday.filter(\.isOpen)
        if !agenda.isEmpty {
            lines.append("- Still on today's agenda: " + agenda.prefix(Self.keyThingsTaskLimit).map { task in
                task.title + (task.scheduledTime.map { time in " (\(time))" } ?? "")
            }.joined(separator: "; "))
        }
        if !deadlinesSoon.isEmpty {
            lines.append("- Deadlines soon: " + deadlinesSoon.prefix(Self.keyThingsTaskLimit).map { task in
                task.title + (task.deadline.map { deadline in " (\(Day.relative(deadline, today: today)))" } ?? "")
            }.joined(separator: "; "))
        }
        if !overdue.isEmpty {
            lines.append("- Overdue: " + overdue.prefix(3).map(\.title).joined(separator: "; ")
                         + (overdue.count > 3 ? " and \(overdue.count - 3) more" : ""))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// The most tasks named in each line of the key things.
    static let keyThingsTaskLimit = 8

    func taskLine(_ task: PlanTask) -> String {
        var line = "- \(task.title)"
        var details: [String] = []
        if let time = task.scheduledTime { details.append(time) } else if let part = task.scheduledPart { details.append(part) }
        if task.priority != "none" { details.append("\(task.priority) priority") }
        if task.status == .done { details.append("done") } else if task.status == .inProgress { details.append("in progress") }
        if let deadline = task.deadline, deadline != today { details.append("deadline \(Day.relative(deadline, today: today))") }
        if let blockers = blockedBy[task.id], !blockers.isEmpty, task.isOpen { details.append("blocked by: \(blockers.joined(separator: "; "))") }
        if !details.isEmpty { line += " (\(details.joined(separator: ", ")))" }
        return line
    }
}
