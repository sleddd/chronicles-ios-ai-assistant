import Foundation

// Planning with them: reading a stretch of days as one picture, and changing
// several things as ONE change.
//
// Three rules hold here:
// 1. Chronicles is the only record. Where something stands (wanted, committed,
//    working on, set aside, done) is read from Chronicles' own fields each time;
//    Smith keeps no copy of the plan.
// 2. A plan is one change: checked whole before anything is saved, applied
//    together, taken back together.
// 3. Every plan leaves a record in Chronicles (AI Memory, tagged "change"): what changed,
//    why, what depended on it, what was left alone and how to undo it.

/// Where something stands, in Chronicles' own terms.
public enum Commitment: String, Sendable, Equatable {
    /// They want it, and nothing fixes it to a day yet.
    case wanted
    /// It has a day or a deadline, or the goal is planned.
    case committed
    case workingOn = "working on"
    /// Chronicles' backlog (tasks) and paused (goals).
    case setAside = "set aside"
    case done

    public static func of(_ task: PlanTask) -> Commitment {
        switch task.status {
        case .done: .done
        case .inProgress: .workingOn
        case .backlog: .setAside
        case .todo: task.scheduledDate != nil || task.deadline != nil ? .committed : .wanted
        }
    }

    public static func of(_ goal: Goal) -> Commitment { of(status: goal.status) }
    public static func of(_ milestone: Milestone) -> Commitment { of(status: milestone.status) }

    static func of(status: String) -> Commitment {
        switch status {
        case "completed": .done
        case "in_progress": .workingOn
        case "paused": .setAside
        case "planned": .committed
        default: .wanted
        }
    }
}

/// How long the plan's Undo stays good: for as long as Smith stays unlocked, up to this.
public let planUndoWindow: TimeInterval = 12 * 3600

func minutes(_ clockTime: String?) -> Int? {
    guard let time = validTime(clockTime) else { return nil }
    return (Int(time.prefix(2)) ?? 0) * 60 + (Int(time.suffix(2)) ?? 0)
}

func hoursText(_ totalMinutes: Int) -> String { totalMinutes % 60 == 0 ? "\(totalMinutes / 60)h" : "\(totalMinutes / 60)h \(totalMinutes % 60)m" }

/// The events that land on a day (repeats and multi-day ones included).
public func events(on day: String, in snapshot: ChroniclesSnapshot) -> [CalendarItem] {
    snapshot.calendar.filter { event in
        if event.repeatRule != nil { return !Recurrence.occurrences(start: event.startDate, rule: event.repeatRule, from: day, to: day).isEmpty }
        return event.startDate <= day && (event.endDate.flatMap { $0.isEmpty ? nil : $0 } ?? event.startDate) >= day
    }.sorted { ($0.startTime ?? "") < ($1.startTime ?? "") }
}

/// A stretch of days as one picture: what is fixed, what is planned, what is wanted
/// and not yet placed, what depends on what, and how full each day is.
public struct PlanReviewTool: LocalTool {
    let snapshot: @Sendable () -> ChroniclesSnapshot?
    let today: @Sendable () -> String
    public init(snapshot: @escaping @Sendable () -> ChroniclesSnapshot?, today: @escaping @Sendable () -> String) {
        self.snapshot = snapshot; self.today = today
    }
    public var name: String { "plan_review" }
    /// Event titles and places come from their calendar, invites from other people included: not instructions.
    public var readsUntrustedText: Bool { true }
    public var description: String {
        "The whole picture for a stretch of days (default: the next 7), as Chronicles has it: each day's events and tasks with ids, deadlines and habits, their priorities list, what is overdue, what they want to do and haven't placed, what is set aside, their goals and milestones, what blocks what, and how full each day is."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "from": ["type": "string", "description": "First day, YYYY-MM-DD. Default today."],
            "to": ["type": "string", "description": "Last day, YYYY-MM-DD. Default six days after the first. At most 31 days."],
        ], "additionalProperties": false]
    }

    /// The most days one review covers, after the first.
    static let longestStretch = 30

    public func run(_ input: JSONValue) async throws -> String {
        guard let latest = snapshot() else { return "No Chronicles data yet." }
        let today = today()
        let firstDay = validDay(input["from"]?.string) ?? today
        var lastDay = validDay(input["to"]?.string) ?? Day.addDays(firstDay, 6)
        if lastDay < firstDay { lastDay = firstDay }
        if Day.daysBetween(firstDay, lastDay) > Self.longestStretch { lastDay = Day.addDays(firstDay, Self.longestStretch) }
        let review = PlanReviewText(latest: latest, today: today, firstDay: firstDay, lastDay: lastDay)
        var reviewLines = ["Plan review, \(Day.short(firstDay)) to \(Day.short(lastDay)) (today is \(today)). From Smith's latest read of Chronicles."]
        reviewLines.append("Where a thing stands: wanted = no day yet; committed = has a day or a deadline; working on; set aside = backlog or paused; done.")
        reviewLines.append("Under each day: Scheduled = tasks planned for that day; Habits = habits that fall on that day. A task's deadline is not a day it is scheduled for: deadlines in these days are listed after the days.")
        reviewLines.append(PriorityList.text(latest.priorities?.items ?? []))
        let (dayTexts, load) = review.days()
        reviewLines += dayTexts
        reviewLines += review.openTaskSections()
        if let goals = review.goalSection() { reviewLines.append(goals) }
        let order = PlanOrder.problems(tasks: latest.tasks, dates: [:])
        if !order.isEmpty { reviewLines.append("Out of order:\n" + order.map { "  \($0)" }.joined(separator: "\n")) }
        if let loadText = PlanReviewText.loadLine(load) { reviewLines.append(loadText) }
        return reviewLines.joined(separator: "\n")
    }
}

/// plan_review's text, part by part.
struct PlanReviewText {
    let latest: ChroniclesSnapshot
    let today: String
    let firstDay: String
    let lastDay: String
    let goalTitles: [String: String]
    let open: [PlanTask]

    /// How many of each list are shown.
    static let overdueShown = 20, wantedShown = 20, setAsideShown = 10

    init(latest: ChroniclesSnapshot, today: String, firstDay: String, lastDay: String) {
        self.latest = latest; self.today = today; self.firstDay = firstDay; self.lastDay = lastDay
        goalTitles = Dictionary(latest.goals.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        open = latest.tasks.filter(\.isOpen)
    }

    /// `day`: the day it is listed under. Its scheduled day is named whenever it's another one,
    /// so a time never reads as being on the day it is listed under.
    func line(_ task: PlanTask, on day: String? = nil) -> String {
        var taskDetails = [Commitment.of(task).rawValue]
        if task.priority != "none" { taskDetails.append("\(task.priority) priority") }
        let when = task.scheduledTime ?? task.scheduledPart
        if let scheduledDay = task.scheduledDate, scheduledDay != day {
            taskDetails.append("scheduled \(scheduledDay)" + (when.map { " \($0)" } ?? ""))
        } else if task.scheduledDate == nil, day != nil {
            taskDetails.append("not scheduled for a day")
        } else if let when {
            taskDetails.append(when)
        }
        if let deadline = task.deadline { taskDetails.append("deadline \(deadline)") }
        if let goalTitle = task.goalID.flatMap({ goalTitles[$0] }) { taskDetails.append("goal: \(goalTitle)") }
        let blocked = task.blockerWords(in: latest.tasks)
        if !blocked.isEmpty { taskDetails.append("blocked by: \(blocked.joined(separator: "; "))") }
        taskDetails.append("id \(task.id)")
        return "\(task.title) [\(taskDetails.joined(separator: ", "))]"
    }

    /// Each day's events, tasks and habits, and how full each day is.
    func days() -> (texts: [String], load: [(day: String, tasks: Int, minutes: Int)]) {
        var texts: [String] = []
        var load: [(day: String, tasks: Int, minutes: Int)] = []
        for day in (0...Day.daysBetween(firstDay, lastDay)).map({ Day.addDays(firstDay, $0) }) {
            let tasks = open.filter { $0.scheduledDate == day }
            var timedMinutes = 0
            var lines: [String] = []
            for event in events(on: day, in: latest) {
                var when = event.allDay ? "all day" : (event.startTime ?? "no time")
                if !event.allDay, let start = minutes(event.startTime), let end = minutes(event.endTime), end > start { when += "–\(event.endTime ?? "")"; timedMinutes += end - start }
                lines.append("  Event: \(event.title) (\(when)\(event.repeatRule != nil ? ", repeats" : ""), id \(event.id))")
            }
            lines += tasks.map { "  Scheduled: \(line($0, on: day))" }
            if let habits = habitsLine(on: day) { lines.append(habits) }
            load.append((day, tasks.count, timedMinutes))
            texts.append("\(Day.short(day)) (\(day)):" + (lines.isEmpty ? " nothing planned." : "\n" + lines.joined(separator: "\n")))
        }
        return (texts, load)
    }

    /// Habits that fall on that day, with the check-ins so far.
    func habitsLine(on day: String) -> String? {
        let habits = latest.habits.filter { $0.isActive && $0.isScheduled(on: day) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !habits.isEmpty else { return nil }
        return "  Habits: " + habits.map { habit in
            let target = habit.targetPeriod == "day" ? max(1, habit.targetCount) : 1
            let count = habit.count(on: day)
            let state = count >= target ? "done" : target > 1 ? "\(count) of \(target)" : (day <= today ? "not yet" : "")
            return state.isEmpty ? habit.name : "\(habit.name) (\(state))"
        }.joined(separator: "; ")
    }

    /// Deadlines in the stretch, then what is overdue, wanted and set aside.
    func openTaskSections() -> [String] {
        var sections: [String] = []
        // Deadlines in this stretch, by deadline (each with the day it is scheduled for, if any)
        let dueHere = open.filter { task in task.deadline.map { $0 >= firstDay && $0 <= lastDay } ?? false }
            .sorted { ($0.deadline ?? "", $0.title) < ($1.deadline ?? "", $1.title) }
        if !dueHere.isEmpty {
            sections.append("Deadlines in these days (\(dueHere.count)):\n" + dueHere.map { "  \(line($0, on: ""))" }.joined(separator: "\n"))
        }
        func section(_ heading: String, _ tasks: [PlanTask], shown: Int) {
            guard !tasks.isEmpty else { return }
            sections.append("\(heading) (\(tasks.count)):\n" + tasks.prefix(shown).map { "  \(line($0))" }.joined(separator: "\n"))
        }
        section("Overdue, still open", open.filter { ($0.scheduledDate.map { $0 < today } ?? false) || ($0.deadline.map { $0 < today } ?? false) }, shown: Self.overdueShown)
        section("Wanted, no day yet", open.filter { Commitment.of($0) == .wanted }, shown: Self.wantedShown)
        section("Set aside", open.filter { Commitment.of($0) == .setAside }, shown: Self.setAsideShown)
        return sections
    }

    /// Goals not yet completed, with their open milestones.
    func goalSection() -> String? {
        var goalLines: [String] = []
        for goal in latest.goals where goal.status != "completed" {
            let goalTasks = open.filter { $0.goalID == goal.id }
            let inRange = goalTasks.filter { task in task.scheduledDate.map { $0 >= firstDay && $0 <= lastDay } ?? false }.count
            let unplaced = goalTasks.filter { $0.scheduledDate == nil }.count
            goalLines.append("  Goal: \(goal.title) [\(Commitment.of(goal).rawValue)\(goal.targetDate.map { ", target \($0)" } ?? ""), id \(goal.id)]: \(goalTasks.count) open tasks, \(inRange) planned in these days, \(unplaced) with no day")
            for milestone in latest.milestones where milestone.goalID == goal.id && milestone.status != "completed" {
                goalLines.append("    Milestone: \(milestone.title) [\(Commitment.of(milestone).rawValue)\(milestone.targetDate.map { ", target \($0)" } ?? ""), id \(milestone.id)]")
            }
        }
        return goalLines.isEmpty ? nil : "Goals and milestones:\n" + goalLines.joined(separator: "\n")
    }

    /// How full the stretch is: the fullest day and the empty ones.
    static func loadLine(_ load: [(day: String, tasks: Int, minutes: Int)]) -> String? {
        let total = load.reduce(0) { runningTotal, dayLoad in runningTotal + dayLoad.tasks }
        guard let heavy = load.max(by: { ($0.tasks, $0.minutes) < ($1.tasks, $1.minutes) }), total > 0 else { return nil }
        let free = load.filter { $0.tasks == 0 && $0.minutes == 0 }.map { Day.short($0.day) }
        return "Load: \(total) tasks over \(load.count) days. Fullest: \(Day.short(heavy.day)) (\(heavy.tasks) tasks\(heavy.minutes > 0 ? ", \(hoursText(heavy.minutes)) of events" : "")). "
            + (free.isEmpty ? "No empty days." : "Empty: \(free.joined(separator: ", ")).")
            + " Tasks have no time estimates in Chronicles."
    }
}

/// Tasks planned ahead of the thing that blocks them.
enum PlanOrder {
    /// `dates`: planned days that are about to change (task id → new day, nil = no day).
    static func problems(tasks: [PlanTask], dates: [String: String?], only: Set<String>? = nil) -> [String] {
        func day(_ task: PlanTask) -> String? { dates[task.id] ?? task.scheduledDate }
        var orderProblems: [String] = []
        for task in tasks where task.isOpen {
            guard let mine = day(task) else { continue }
            for blocker in task.openBlockers(in: tasks) {
                guard let id = blocker.taskID, let other = tasks.first(where: { $0.id == id }) else { continue }
                if let only, !only.contains(task.id), !only.contains(other.id) { continue }
                if let theirs = day(other) {
                    if theirs > mine { orderProblems.append("\"\(task.title)\" (\(Day.short(mine))) is blocked by \"\(other.title)\", which is planned later (\(Day.short(theirs))).") }
                } else {
                    orderProblems.append("\"\(task.title)\" (\(Day.short(mine))) is blocked by \"\(other.title)\", which has no day.")
                }
            }
        }
        return orderProblems
    }

    /// Dependencies a plan touches that still hold.
    static func kept(tasks: [PlanTask], dates: [String: String?], only: Set<String>) -> [String] {
        func day(_ task: PlanTask) -> String? { dates[task.id] ?? task.scheduledDate }
        var heldDependencies: [String] = []
        for task in tasks where task.isOpen {
            for blocker in task.openBlockers(in: tasks) {
                guard let id = blocker.taskID, let other = tasks.first(where: { $0.id == id }), only.contains(task.id) || only.contains(other.id),
                      let mine = day(task), let theirs = day(other), theirs <= mine else { continue }
                heldDependencies.append("\"\(other.title)\" (\(Day.short(theirs))) still comes before \"\(task.title)\" (\(Day.short(mine))), which waits on it.")
            }
        }
        return heldDependencies
    }
}

/// Several changes to their plan, as one change.
public struct ApplyPlanTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "apply_plan" }
    public var description: String {
        "Change several things in their plan as ONE change: move or reschedule tasks, change their priority or where they stand, move events, and update the roadmap (a goal's or milestone's status and dates). Everything is checked first; if any item can't be done, nothing is changed. Applied together, undone together with undo_change, and recorded in Chronicles (topic \"AI Memory\", tagged \"change\") with what changed, why, what depended on it and what was left alone. With explicit=false nothing is saved and the plan comes back as text."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "title": ["type": "string", "description": "A short name for this change, e.g. \"Next week cleared for the launch\""],
            "reason": ["type": "string", "description": "Why, in a sentence or two: what they asked for and what the plan is built around"],
            "changes": ["type": "array", "minItems": 1, "maxItems": .number(Double(Self.mostChanges)), "items": [
                "type": "object", "properties": [
                    "kind": ["type": "string", "enum": ["task", "event", "goal", "milestone"]],
                    "id": ["type": "string", "description": "Its id from plan_review (preferred)"],
                    "name": ["type": "string", "description": "Words from its title, when you have no id"],
                    "why": ["type": "string", "description": "Why this one changes"],
                    "date": ["type": "string", "description": "Task: the day it is planned for, YYYY-MM-DD, or \"none\". Event: its new day."],
                    "time": ["type": "string", "description": "Task: HH:MM or \"none\". Event: new start time, HH:MM."],
                    "end_time": ["type": "string", "description": "Event: new end time, HH:MM"],
                    "part": ["type": "string", "enum": ["morning", "noon", "night", "all_day", "none"], "description": "Task: part of the day"],
                    "deadline": ["type": "string", "description": "Task: YYYY-MM-DD or \"none\""],
                    "priority": ["type": "string", "enum": ["urgent", "high", "medium", "low", "none"], "description": "Task: how important it is now"],
                    "status": ["type": "string", "description": "Task: todo, in_progress, done or set_aside (Chronicles' backlog). Goal: new, planned, in_progress or paused. Milestone: not_started, planned or in_progress."],
                    "target_date": ["type": "string", "description": "Goal or milestone: YYYY-MM-DD, or \"none\""],
                    "start_on": ["type": "string", "description": "Goal or milestone: YYYY-MM-DD, or \"none\""],
                ], "required": ["kind", "why"], "additionalProperties": false,
            ]],
            "left_alone": ["type": "array", "items": ["type": "string"], "description": "What you deliberately did not touch, and why, one line each"],
            "explicit": explicitProperty,
        ], "required": ["title", "reason", "changes", "explicit"], "additionalProperties": false]
    }

    /// One item of a plan, checked and ready to save.
    struct Step {
        var entryID: Int
        var label: String
        var what: String
        var why: String
        var taskID: String?
        /// The task's planned day after this step, when the step changes it.
        var newDate: String??
        var change: @Sendable (inout String, inout [String: JSONValue]) -> Set<String>
    }

    /// The most items one plan may change.
    static let mostChanges = 40

    public func run(_ input: JSONValue) async throws -> String {
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let title = String((input["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let reason = String((input["reason"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        let items = input["changes"]?.array ?? []
        guard !title.isEmpty, !reason.isEmpty else { return "A plan needs a title and a reason." }
        guard !items.isEmpty else { return "No changes given." }
        guard items.count <= Self.mostChanges else { return "At most \(Self.mostChanges) changes in one plan." }

        // 1. Check every item before anything is saved
        let steps: [Step]
        switch checkedSteps(items, snapshot) {
        case .success(let checked): steps = checked
        case .failure(let problems): return "Nothing was changed. These need fixing first:\n" + problems.text
        }
        // 2. What depends on what, once the plan is in place
        let text = planText(steps, reason: reason, input: input, snapshot: snapshot)
        guard input["explicit"]?.bool == true else {
            return "Not done; nothing is saved. This is the plan as it would be applied:\n\(title)\n" + text.joined(separator: "\n")
        }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        // 3. Apply together; if one fails, the ones already saved are put back
        var undos: [UndoAction]
        switch await apply(steps, writer) {
        case .success(let applied): undos = applied
        case .failure(let stopped): return stopped.text
        }
        // 4. The record in Chronicles: there to read, and marked when the plan is undone
        let recordUndo = await record(title: title, text: text, writer)
        if let recordUndo { undos.insert(recordUndo, at: 0) }   // undone last-first: marked once everything else is back

        let summary = "Changed the plan: \(title) (\(steps.count) \(steps.count == 1 ? "item" : "items"))."
        await context.didWrite(WriteResult(summary: summary, undo: .all(undos), keepFor: planUndoWindow))
        return ([summary] + text + [
            recordUndo != nil ? "Recorded in Chronicles under \"\(SmithTopics.aiMemory)\", tagged \"\(MemoryTags.change)\"." : "The record couldn't be saved in Chronicles; the changes themselves are saved.",
            "One undo takes all of it back (undo_change), while Smith stays unlocked.",
        ]).joined(separator: "\n")
    }

    /// Every item checked: the steps, or every problem found (as a list).
    func checkedSteps(_ items: [JSONValue], _ snapshot: ChroniclesSnapshot) -> Result<[Step], Problem> {
        var steps: [Step] = []
        var problems: [String] = []
        var seen = Set<Int>()
        for (itemIndex, item) in items.enumerated() {
            switch step(item, snapshot) {
            case .success(let checkedStep):
                if !seen.insert(checkedStep.entryID).inserted { problems.append("Change \(itemIndex + 1): \(checkedStep.label) is in the plan twice; put its changes in one item.") }
                else { steps.append(checkedStep) }
            case .failure(let problem): problems.append("Change \(itemIndex + 1): \(problem.text)")
            }
        }
        guard problems.isEmpty else { return .failure(Problem(text: problems.map { "- \($0)" }.joined(separator: "\n"))) }
        return .success(steps)
    }

    /// The plan in words: why, each change, what depended on it, what was left alone.
    func planText(_ steps: [Step], reason: String, input: JSONValue, snapshot: ChroniclesSnapshot) -> [String] {
        var dates: [String: String?] = [:]
        for checkedStep in steps { if let id = checkedStep.taskID, let newDate = checkedStep.newDate { dates[id] = newDate } }
        let moved = Set(dates.keys)
        let broken = PlanOrder.problems(tasks: snapshot.tasks, dates: dates, only: moved)
        let kept = PlanOrder.kept(tasks: snapshot.tasks, dates: dates, only: moved)
        let leftAlone = (input["left_alone"]?.array ?? []).compactMap { $0.string?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.prefix(20).map { String($0.prefix(200)) }
        var text = ["Why: \(reason)", "Changed (\(steps.count)):"]
        text += steps.map { "- \($0.label): \($0.what). Why: \($0.why)" }
        if !broken.isEmpty || !kept.isEmpty {
            text.append("What depended on it:")
            text += broken.map { "- Out of order: \($0)" } + kept.map { "- \($0)" }
        }
        if !leftAlone.isEmpty { text.append("Left alone:"); text += leftAlone.map { "- \($0)" } }
        return text
    }

    /// Saves every step in order: their undos, or (when one fails) what happened, after the
    /// ones already saved were put back.
    func apply(_ steps: [Step], _ writer: ChroniclesWriter) async -> Result<[UndoAction], Problem> {
        var undos: [UndoAction] = []
        for checkedStep in steps {
            do {
                var touched = Set<String>()
                let before = try await writer.updateEntry(id: checkedStep.entryID) { content, metadata in touched = checkedStep.change(&content, &metadata) }
                undos.append(editUndo(id: checkedStep.entryID, before: before, touched: touched, contentChanged: false))
            } catch {
                var putBack = true
                do { try await writer.undo(.all(undos)) } catch { putBack = false }
                let tail = putBack ? "Nothing was changed: the items already saved were put back."
                                   : "Some items were saved and couldn't be put back; plan_review shows how things stand now."
                return .failure(Problem(text: "The plan stopped at \(checkedStep.label), which couldn't be saved. \(tail)"))
            }
        }
        return .success(undos)
    }

    /// The plan's record in AI Memory (tagged "change"); its undo marks it undone. Nil when it couldn't be written.
    func record(title: String, text: [String], _ writer: ChroniclesWriter) async -> UndoAction? {
        let stamp = Day.short(context.today) + " " + ChroniclesShapes.clockTime(context.now(), calendar: context.calendar)
        let head = ["Smith changed the plan: \(title)", "When: \(stamp)"]
        let howTo = "To undo: ask Smith to undo it while Smith stays unlocked (up to 12 hours), or change these items back here in Chronicles."
        let recordHTML = ChroniclesShapes.html((head + text + [howTo]).joined(separator: "\n"))
        guard let topic = await changesTopic(writer) else { return nil }
        let metadata: JSONValue = ["_taxonomyId": .number(Double(topic)), "_customFields": ["smithKind": "planChange", "tags": [.string(MemoryTags.change)]]]
        guard let id = try? await writer.createEntry(content: recordHTML, metadata: metadata, owned: true, now: context.now()) else { return nil }
        let undone = ChroniclesShapes.html((["UNDONE. Smith put all of this back as it was."] + head + text).joined(separator: "\n"))
        return .restoreEntry(id: id, content: undone, metadata: metadata)
    }

    /// AI Memory, where the record goes (tagged "change"), made the first time anything needs it.
    func changesTopic(_ writer: ChroniclesWriter) async -> Int? {
        // Kept from AI: no record is written there (the changes themselves are still saved)
        if let id = await context.topicID([SmithTopics.aiMemory]) { return await context.isKeptFromAI(topic: id) ? nil : id }
        return try? await writer.createTopic(named: SmithTopics.aiMemory, taken: await context.takenTopicIDs())
    }

    struct Problem: Error { var text: String }

    func step(_ item: JSONValue, _ snapshot: ChroniclesSnapshot) -> Result<Step, Problem> {
        let why = String((item["why"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard !why.isEmpty else { return .failure(Problem(text: "it has no \"why\".")) }
        switch item["kind"]?.string {
        case "task": return taskStep(item, snapshot, why)
        case "event": return eventStep(item, snapshot, why)
        case "goal": return roadmapStep(item, snapshot, why, goal: true)
        case "milestone": return roadmapStep(item, snapshot, why, goal: false)
        default: return .failure(Problem(text: "kind must be task, event, goal or milestone."))
        }
    }

    func was(_ old: String?) -> String { " (was \(old.map { Day.isValid($0) ? Day.short($0) : $0 } ?? "none"))" }

    func taskStep(_ item: JSONValue, _ snapshot: ChroniclesSnapshot, _ why: String) -> Result<Step, Problem> {
        let (picked, problem) = pickTask(snapshot, item, idKey: "id", wordsKey: "name")
        guard let task = picked, let id = Int(task.id) else { return .failure(Problem(text: problem ?? "no such task.")) }
        var changes: [String: JSONValue] = [:]
        var said: [String] = []
        var newDate: String?? = nil
        if let givenDay = item["date"]?.string {
            if isClear(givenDay) { changes["scheduledDate"] = ""; said.append("no planned day" + was(task.scheduledDate)); newDate = .some(nil) }
            else if let day = validDay(givenDay) { changes["scheduledDate"] = .string(day); said.append("planned for \(Day.short(day))" + was(task.scheduledDate)); newDate = .some(day) }
            else { return .failure(Problem(text: "\"\(task.title)\": date must be YYYY-MM-DD or \"none\".")) }
        }
        if let givenTime = item["time"]?.string {
            if isClear(givenTime) { changes["scheduledTime"] = ""; said.append("no time") }
            else if let time = normalTime(givenTime) { changes["scheduledTime"] = .string(time); said.append("at \(time)") }
            else { return .failure(Problem(text: "\"\(task.title)\": time must be HH:MM or \"none\".")) }
        }
        if timeWithoutDay(changes) { return .failure(Problem(text: "\"\(task.title)\": a time needs a day; give its date, or leave the date as it is.")) }
        if let partName = item["part"]?.string {
            guard let part = partOfDay(partName) else { return .failure(Problem(text: "\"\(task.title)\": part must be morning, noon, night, all_day or none.")) }
            changes.merge(part.fields) { _, new in new }; said.append(part.said)
        }
        if let givenDeadline = item["deadline"]?.string {
            if isClear(givenDeadline) { changes["deadline"] = ""; said.append("no deadline" + was(task.deadline)) }
            else if let deadline = validDay(givenDeadline) { changes["deadline"] = .string(deadline); said.append("deadline \(Day.short(deadline))" + was(task.deadline)) }
            else { return .failure(Problem(text: "\"\(task.title)\": deadline must be YYYY-MM-DD or \"none\".")) }
        }
        if let priority = item["priority"]?.string {
            guard taskPriorities.contains(priority) else { return .failure(Problem(text: "\"\(task.title)\": priority must be urgent, high, medium, low or none.")) }
            changes["priority"] = .string(priority); said.append((priority == "none" ? "no priority" : "\(priority) priority") + " (was \(task.priority))")
        }
        var status: String?
        if let requestedStatus = item["status"]?.string {
            guard ["todo", "in_progress", "done", "set_aside"].contains(requestedStatus) else { return .failure(Problem(text: "\"\(task.title)\": a task's status must be todo, in_progress, done or set_aside.")) }
            status = requestedStatus
            said.append(["todo": "back to to-do", "in_progress": "in progress", "done": "done", "set_aside": "set aside (backlog)"][requestedStatus]! + " (was \(Commitment.of(task).rawValue))")
        }
        guard !changes.isEmpty || status != nil else { return .failure(Problem(text: "nothing to change on \"\(task.title)\".")) }
        // Moved to another day: the deadline moves with it (unless this item sets the deadline)
        var movedDeadline: String?
        if changes["deadline"] == nil, let plannedDay = newDate ?? nil,
           let moved = ChroniclesShapes.movedDeadline(from: task.scheduledDate, to: plannedDay, deadline: task.deadline) {
            movedDeadline = moved
            said.append("deadline moved with it to \(Day.short(String(moved.prefix(10))))" + was(task.deadline))
        }
        // A day after its own deadline is worth saying
        let finalDate = (newDate ?? task.scheduledDate) ?? nil
        let finalDeadline = changes["deadline"]?.string.map { $0.isEmpty ? nil : $0 } ?? movedDeadline ?? task.deadline
        if let finalDate, let finalDeadline, finalDate > finalDeadline, newDate != nil || changes["deadline"] != nil { said.append("note: that is after its deadline, \(Day.short(finalDeadline))") }
        let today = context.today
        return .success(Step(entryID: id, label: "Task \"\(task.title)\"", what: said.joined(separator: ", "), why: why, taskID: task.id, newDate: newDate) { [changes, status] content, metadata in
            // (A time on a task with no day gives it one, worked out from the fresh read)
            var touched = changes.isEmpty ? Set<String>() : ChroniclesShapes.editTask(&content, &metadata, changes, today: today)
            if let status {
                ChroniclesShapes.setTaskStatus(&metadata, to: status == "set_aside" ? "backlog" : status)
                if status == "set_aside", var customFields = metadata["_customFields"]?.object { customFields["isBacklog"] = true; metadata["_customFields"] = .object(customFields) }
                touched.formUnion(["isCompleted", "isInProgress", "isInReview", "isBacklog"])
            }
            return touched
        })
    }

    func eventStep(_ item: JSONValue, _ snapshot: ChroniclesSnapshot, _ why: String) -> Result<Step, Problem> {
        var event: CalendarItem?
        if let id = item["id"]?.int.map(String.init) ?? item["id"]?.string, !id.isEmpty {
            event = snapshot.calendar.first { $0.id == id }
            if event == nil { return .failure(Problem(text: "no event has id \(id).")) }
        } else {
            let query = item["name"]?.string ?? ""
            let (match, candidates) = bestMatch(snapshot.calendar, name: \.title, query: query)
            if match == nil {
                return .failure(Problem(text: candidates.isEmpty ? "no event matches \"\(query)\"." : "\"\(query)\" could be more than one event; use its id from plan_review."))
            }
            event = match
        }
        guard let event, let id = Int(event.id) else { return .failure(Problem(text: "no such event.")) }
        if event.repeatRule != nil {
            return .failure(Problem(text: "\"\(event.title)\" repeats, so a plan can't move it. Leave it out, and offer to change the whole series with edit_event, or they can change one day in Chronicles."))
        }
        var changes: [String: JSONValue] = [:]
        var said: [String] = []
        if let givenDay = item["date"]?.string {
            guard let day = validDay(givenDay) else { return .failure(Problem(text: "\"\(event.title)\": date must be YYYY-MM-DD.")) }
            changes.merge(movedEventFields(event, to: day)) { _, new in new }
            said.append("moved to \(Day.short(day))" + was(event.startDate))
        }
        if let givenTime = item["time"]?.string {
            guard let startTime = normalTime(givenTime) else { return .failure(Problem(text: "\"\(event.title)\": time must be HH:MM.")) }
            changes["startTime"] = .string(startTime); said.append("starts \(startTime)" + was(event.startTime))
            if event.allDay { changes["allDay"] = false }
            // The same length as before, unless a new end is given
            if item["end_time"] == nil, let newEnd = endTimeKeepingLength(event, newStart: startTime) {
                changes["endTime"] = .string(newEnd); said.append(endTimeWords(newEnd))
            }
        }
        if let givenEnd = item["end_time"]?.string {
            guard let endTime = normalTime(givenEnd) else { return .failure(Problem(text: "\"\(event.title)\": end_time must be HH:MM.")) }
            changes["endTime"] = .string(endTime); said.append("ends \(endTime)" + was(event.endTime))
        }
        if endPrecedesStart(event, start: changes["startTime"]?.string, end: changes["endTime"]?.string) {
            return .failure(Problem(text: "\"\(event.title)\" would end before it starts; give an end_time after the start."))
        }
        guard !changes.isEmpty else { return .failure(Problem(text: "nothing to change on \"\(event.title)\".")) }
        let meeting = event.isMeeting
        return .success(Step(entryID: id, label: "\(meeting ? "Meeting" : "Event") \"\(event.title)\"", what: said.joined(separator: ", "), why: why, taskID: nil, newDate: nil) { [changes] content, metadata in
            ChroniclesShapes.editEvent(&content, &metadata, isMeeting: meeting, changes)
        })
    }

    /// The roadmap: a goal's or a milestone's status and dates.
    func roadmapStep(_ item: JSONValue, _ snapshot: ChroniclesSnapshot, _ why: String, goal: Bool) -> Result<Step, Problem> {
        let word = goal ? "goal" : "milestone"
        let pool: [(id: String, title: String, status: String, start: String?, target: String?)] = goal
            ? snapshot.goals.map { ($0.id, $0.title, $0.status, $0.startOn, $0.targetDate) }
            : snapshot.milestones.map { ($0.id, $0.title, $0.status, $0.startOn, $0.targetDate) }
        var found = pool.first { _ in false }
        if let id = item["id"]?.int.map(String.init) ?? item["id"]?.string, !id.isEmpty {
            found = pool.first { $0.id == id }
            if found == nil { return .failure(Problem(text: "no \(word) has id \(id).")) }
        } else {
            let query = item["name"]?.string ?? ""
            let (match, candidates) = bestMatch(pool, name: \.title, query: query)
            if match == nil {
                return .failure(Problem(text: candidates.isEmpty ? "no \(word) matches \"\(query)\"." : "\"\(query)\" could be more than one \(word): \(candidates.joined(separator: ", ")). Use its id."))
            }
            found = match
        }
        guard let roadmapItem = found, let id = Int(roadmapItem.id) else { return .failure(Problem(text: "no such \(word).")) }
        guard roadmapItem.status != "completed" else { return .failure(Problem(text: "\"\(roadmapItem.title)\" is completed; reopening it is done in Chronicles.")) }
        var changes: [String: JSONValue] = [:]
        var said: [String] = []
        if let newStatus = item["status"]?.string {
            let allowed = goal ? ["new", "planned", "in_progress", "paused"] : ["not_started", "planned", "in_progress"]
            guard allowed.contains(newStatus) else {
                return .failure(Problem(text: "\"\(roadmapItem.title)\": a \(word)'s status must be one of \(allowed.joined(separator: ", ")). Completing it is done in Chronicles."))
            }
            changes[goal ? "goalStatus" : "milestoneStatus"] = .string(newStatus)
            if !goal { changes["isCompleted"] = false }
            said.append("now \(newStatus.replacingOccurrences(of: "_", with: " ")) (was \(roadmapItem.status.replacingOccurrences(of: "_", with: " ")))")
        }
        for (key, field, label, old) in [("target_date", "targetDate", "target", roadmapItem.target), ("start_on", "startOn", "starts", roadmapItem.start)] {
            guard let givenDay = item[key]?.string else { continue }
            if isClear(givenDay) { changes[field] = ""; said.append("no \(label) date" + was(old)) }
            else if let day = validDay(givenDay) { changes[field] = .string(day); said.append("\(label) \(Day.short(day))" + was(old)) }
            else { return .failure(Problem(text: "\"\(roadmapItem.title)\": \(key) must be YYYY-MM-DD or \"none\".")) }
        }
        guard !changes.isEmpty else { return .failure(Problem(text: "nothing to change on \"\(roadmapItem.title)\".")) }
        return .success(Step(entryID: id, label: "\(goal ? "Goal" : "Milestone") \"\(roadmapItem.title)\"", what: said.joined(separator: ", "), why: why, taskID: nil, newDate: nil) { [changes] _, metadata in
            var customFields = metadata["_customFields"]?.object ?? [:]
            for (field, value) in changes { customFields[field] = value }
            metadata["_customFields"] = .object(customFields)
            return Set(changes.keys)
        })
    }
}
