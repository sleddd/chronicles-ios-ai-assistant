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

    public static func of(_ t: PlanTask) -> Commitment {
        switch t.status {
        case .done: .done
        case .inProgress: .workingOn
        case .backlog: .setAside
        case .todo: t.scheduledDate != nil || t.deadline != nil ? .committed : .wanted
        }
    }

    public static func of(_ g: Goal) -> Commitment { of(status: g.status) }
    public static func of(_ m: Milestone) -> Commitment { of(status: m.status) }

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

func minutes(_ hhmm: String?) -> Int? {
    guard let t = validTime(hhmm) else { return nil }
    return (Int(t.prefix(2)) ?? 0) * 60 + (Int(t.suffix(2)) ?? 0)
}

func hoursText(_ m: Int) -> String { m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" }

/// The events that land on a day (repeats and multi-day ones included).
func events(on day: String, in snap: ChroniclesSnapshot) -> [CalendarItem] {
    snap.calendar.filter { e in
        if e.repeatRule != nil { return !Recurrence.occurrences(start: e.startDate, rule: e.repeatRule, from: day, to: day).isEmpty }
        return e.startDate <= day && (e.endDate.flatMap { $0.isEmpty ? nil : $0 } ?? e.startDate) >= day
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
    public var description: String {
        "The whole picture for a stretch of days (default: the next 7), as Chronicles has it: each day's events and tasks with ids, deadlines and habits, their priorities list, what is overdue, what they want to do and haven't placed, what is set aside, their goals and milestones, what blocks what, and how full each day is."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "from": ["type": "string", "description": "First day, YYYY-MM-DD. Default today."],
            "to": ["type": "string", "description": "Last day, YYYY-MM-DD. Default six days after the first. At most 31 days."],
        ], "additionalProperties": false]
    }

    public func run(_ input: JSONValue) async throws -> String {
        guard let s = snapshot() else { return "No Chronicles data yet." }
        let today = today()
        let from = validDay(input["from"]?.string) ?? today
        var to = validDay(input["to"]?.string) ?? Day.addDays(from, 6)
        if to < from { to = from }
        if Day.daysBetween(from, to) > 30 { to = Day.addDays(from, 30) }
        let days = (0...Day.daysBetween(from, to)).map { Day.addDays(from, $0) }
        let goals = Dictionary(s.goals.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let open = s.tasks.filter(\.isOpen)

        /// `on`: the day it is listed under. Its scheduled day is named whenever it's another one,
        /// so a time never reads as being on the day it is listed under.
        func line(_ t: PlanTask, on day: String? = nil) -> String {
            var bits = [Commitment.of(t).rawValue]
            if t.priority != "none" { bits.append("\(t.priority) priority") }
            let when = t.scheduledTime ?? t.scheduledPart
            if let d = t.scheduledDate, d != day {
                bits.append("scheduled \(d)" + (when.map { " \($0)" } ?? ""))
            } else if t.scheduledDate == nil, day != nil {
                bits.append("not scheduled for a day")
            } else if let when {
                bits.append(when)
            }
            if let d = t.deadline { bits.append("deadline \(d)") }
            if let g = t.goalID.flatMap({ goals[$0] }) { bits.append("goal: \(g)") }
            let blocked = t.blockerWords(in: s.tasks)
            if !blocked.isEmpty { bits.append("blocked by: \(blocked.joined(separator: "; "))") }
            bits.append("id \(t.id)")
            return "\(t.title) [\(bits.joined(separator: ", "))]"
        }

        var out = ["Plan review, \(Day.short(from)) to \(Day.short(to)) (today is \(today)). From Smith's latest read of Chronicles."]
        out.append("Where a thing stands: wanted = no day yet; committed = has a day or a deadline; working on; set aside = backlog or paused; done.")
        out.append("Under each day: Scheduled = tasks planned for that day; Habits = habits that fall on that day. A task's deadline is not a day it is scheduled for: deadlines in these days are listed after the days.")
        out.append(PriorityList.text(s.priorities?.items ?? []))
        var load: [(day: String, tasks: Int, minutes: Int)] = []
        for day in days {
            let evs = events(on: day, in: s)
            let tasks = open.filter { $0.scheduledDate == day }
            var timed = 0
            var lines: [String] = []
            for e in evs {
                var when = e.allDay ? "all day" : (e.startTime ?? "no time")
                if !e.allDay, let a = minutes(e.startTime), let b = minutes(e.endTime), b > a { when += "–\(e.endTime ?? "")"; timed += b - a }
                lines.append("  Event: \(e.title) (\(when)\(e.repeatRule != nil ? ", repeats" : ""), id \(e.id))")
            }
            lines += tasks.map { "  Scheduled: \(line($0, on: day))" }
            // Habits that fall on that day, with the check-ins so far
            let habits = s.habits.filter { $0.isActive && $0.isScheduled(on: day) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            if !habits.isEmpty {
                lines.append("  Habits: " + habits.map { h in
                    let target = h.targetPeriod == "day" ? max(1, h.targetCount) : 1
                    let count = h.count(on: day)
                    let state = count >= target ? "done" : target > 1 ? "\(count) of \(target)" : (day <= today ? "not yet" : "")
                    return state.isEmpty ? h.name : "\(h.name) (\(state))"
                }.joined(separator: "; "))
            }
            load.append((day, tasks.count, timed))
            out.append("\(Day.short(day)) (\(day)):" + (lines.isEmpty ? " nothing planned." : "\n" + lines.joined(separator: "\n")))
        }

        // Deadlines in this stretch, by deadline (each with the day it is scheduled for, if any)
        let dueHere = open.filter { t in t.deadline.map { $0 >= from && $0 <= to } ?? false }
            .sorted { ($0.deadline ?? "", $0.title) < ($1.deadline ?? "", $1.title) }
        if !dueHere.isEmpty {
            out.append("Deadlines in these days (\(dueHere.count)):\n" + dueHere.map { "  \(line($0, on: ""))" }.joined(separator: "\n"))
        }

        let overdue = open.filter { ($0.scheduledDate.map { $0 < today } ?? false) || ($0.deadline.map { $0 < today } ?? false) }
        if !overdue.isEmpty { out.append("Overdue, still open (\(overdue.count)):\n" + overdue.prefix(20).map { "  \(line($0))" }.joined(separator: "\n")) }
        let wanted = open.filter { Commitment.of($0) == .wanted }
        if !wanted.isEmpty { out.append("Wanted, no day yet (\(wanted.count)):\n" + wanted.prefix(20).map { "  \(line($0))" }.joined(separator: "\n")) }
        let aside = open.filter { Commitment.of($0) == .setAside }
        if !aside.isEmpty { out.append("Set aside (\(aside.count)):\n" + aside.prefix(10).map { "  \(line($0))" }.joined(separator: "\n")) }

        var goalLines: [String] = []
        for g in s.goals where g.status != "completed" {
            let mine = open.filter { $0.goalID == g.id }
            let inRange = mine.filter { t in t.scheduledDate.map { $0 >= from && $0 <= to } ?? false }.count
            let unplaced = mine.filter { $0.scheduledDate == nil }.count
            goalLines.append("  Goal: \(g.title) [\(Commitment.of(g).rawValue)\(g.targetDate.map { ", target \($0)" } ?? ""), id \(g.id)]: \(mine.count) open tasks, \(inRange) planned in these days, \(unplaced) with no day")
            for m in s.milestones where m.goalID == g.id && m.status != "completed" {
                goalLines.append("    Milestone: \(m.title) [\(Commitment.of(m).rawValue)\(m.targetDate.map { ", target \($0)" } ?? ""), id \(m.id)]")
            }
        }
        if !goalLines.isEmpty { out.append("Goals and milestones:\n" + goalLines.joined(separator: "\n")) }

        let order = PlanOrder.problems(tasks: s.tasks, dates: [:])
        if !order.isEmpty { out.append("Out of order:\n" + order.map { "  \($0)" }.joined(separator: "\n")) }

        let total = load.reduce(0) { $0 + $1.tasks }
        if let heavy = load.max(by: { ($0.tasks, $0.minutes) < ($1.tasks, $1.minutes) }), total > 0 {
            let free = load.filter { $0.tasks == 0 && $0.minutes == 0 }.map { Day.short($0.day) }
            out.append("Load: \(total) tasks over \(days.count) days. Fullest: \(Day.short(heavy.day)) (\(heavy.tasks) tasks\(heavy.minutes > 0 ? ", \(hoursText(heavy.minutes)) of events" : "")). "
                       + (free.isEmpty ? "No empty days." : "Empty: \(free.joined(separator: ", ")).")
                       + " Tasks have no time estimates in Chronicles.")
        }
        return out.joined(separator: "\n")
    }
}

/// Tasks planned ahead of the thing that blocks them.
enum PlanOrder {
    /// `dates`: planned days that are about to change (task id → new day, nil = no day).
    static func problems(tasks: [PlanTask], dates: [String: String?], only: Set<String>? = nil) -> [String] {
        func day(_ t: PlanTask) -> String? { dates[t.id] ?? t.scheduledDate }
        var out: [String] = []
        for t in tasks where t.isOpen {
            guard let mine = day(t) else { continue }
            for b in t.openBlockers(in: tasks) {
                guard let id = b.taskID, let other = tasks.first(where: { $0.id == id }) else { continue }
                if let only, !only.contains(t.id), !only.contains(other.id) { continue }
                if let theirs = day(other) {
                    if theirs > mine { out.append("\"\(t.title)\" (\(Day.short(mine))) is blocked by \"\(other.title)\", which is planned later (\(Day.short(theirs))).") }
                } else {
                    out.append("\"\(t.title)\" (\(Day.short(mine))) is blocked by \"\(other.title)\", which has no day.")
                }
            }
        }
        return out
    }

    /// Dependencies a plan touches that still hold.
    static func kept(tasks: [PlanTask], dates: [String: String?], only: Set<String>) -> [String] {
        func day(_ t: PlanTask) -> String? { dates[t.id] ?? t.scheduledDate }
        var out: [String] = []
        for t in tasks where t.isOpen {
            for b in t.openBlockers(in: tasks) {
                guard let id = b.taskID, let other = tasks.first(where: { $0.id == id }), only.contains(t.id) || only.contains(other.id),
                      let mine = day(t), let theirs = day(other), theirs <= mine else { continue }
                out.append("\"\(other.title)\" (\(Day.short(theirs))) still comes before \"\(t.title)\" (\(Day.short(mine))), which waits on it.")
            }
        }
        return out
    }
}

/// Several changes to their plan, as one change.
public struct ApplyPlanTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var changesData: Bool { true }
    public var name: String { "apply_plan" }
    public var description: String {
        "Change several things in their plan as ONE change: move or reschedule tasks, change their priority or where they stand, move events, and update the roadmap (a goal's or milestone's status and dates). Everything is checked first; if any item can't be done, nothing is changed. Applied together, undone together with undo_change, and recorded in Chronicles (topic \"AI Memory\", tagged \"change\") with what changed, why, what depended on it and what was left alone. With explicit=false nothing is saved and the plan comes back as text."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "title": ["type": "string", "description": "A short name for this change, e.g. \"Next week cleared for the launch\""],
            "reason": ["type": "string", "description": "Why, in a sentence or two: what they asked for and what the plan is built around"],
            "changes": ["type": "array", "minItems": 1, "maxItems": 40, "items": [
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

    public func run(_ input: JSONValue) async throws -> String {
        guard let snap = await ctx.snapshot() else { return "No Chronicles data yet." }
        let title = String((input["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let reason = String((input["reason"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        let items = input["changes"]?.array ?? []
        guard !title.isEmpty, !reason.isEmpty else { return "A plan needs a title and a reason." }
        guard !items.isEmpty else { return "No changes given." }
        guard items.count <= 40 else { return "At most 40 changes in one plan." }

        // 1. Check every item before anything is saved
        var steps: [Step] = []
        var problems: [String] = []
        var seen = Set<Int>()
        for (i, item) in items.enumerated() {
            switch step(item, snap) {
            case .success(let s):
                if !seen.insert(s.entryID).inserted { problems.append("Change \(i + 1): \(s.label) is in the plan twice; put its changes in one item.") }
                else { steps.append(s) }
            case .failure(let p): problems.append("Change \(i + 1): \(p.text)")
            }
        }
        guard problems.isEmpty else {
            return "Nothing was changed. These need fixing first:\n" + problems.map { "- \($0)" }.joined(separator: "\n")
        }

        // 2. What depends on what, once the plan is in place
        var dates: [String: String?] = [:]
        for s in steps { if let id = s.taskID, let d = s.newDate { dates[id] = d } }
        let moved = Set(dates.keys)
        let broken = PlanOrder.problems(tasks: snap.tasks, dates: dates, only: moved)
        let kept = PlanOrder.kept(tasks: snap.tasks, dates: dates, only: moved)
        let leftAlone = (input["left_alone"]?.array ?? []).compactMap { $0.string?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.prefix(20).map { String($0.prefix(200)) }

        var text = ["Why: \(reason)", "Changed (\(steps.count)):"]
        text += steps.map { "- \($0.label): \($0.what). Why: \($0.why)" }
        if !broken.isEmpty || !kept.isEmpty {
            text.append("What depended on it:")
            text += broken.map { "- Out of order: \($0)" } + kept.map { "- \($0)" }
        }
        if !leftAlone.isEmpty { text.append("Left alone:"); text += leftAlone.map { "- \($0)" } }

        guard input["explicit"]?.bool == true else {
            return "Not done; nothing is saved. This is the plan as it would be applied:\n\(title)\n" + text.joined(separator: "\n")
        }
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }

        // 3. Apply together; if one fails, the ones already saved are put back
        var undos: [UndoAction] = []
        for s in steps {
            do {
                var touched = Set<String>()
                let before = try await writer.updateEntry(id: s.entryID) { content, meta in touched = s.change(&content, &meta) }
                undos.append(editUndo(id: s.entryID, before: before, touched: touched, contentChanged: false))
            } catch {
                var putBack = true
                do { try await writer.undo(.all(undos)) } catch { putBack = false }
                let tail = putBack ? "Nothing was changed: the items already saved were put back."
                                   : "Some items were saved and couldn't be put back; plan_review shows how things stand now."
                return "The plan stopped at \(s.label), which couldn't be saved. \(tail)"
            }
        }

        // 4. The record in Chronicles: there to read, and marked when the plan is undone
        let stamp = Day.short(ctx.today) + " " + ChroniclesShapes.hhmm(ctx.now(), calendar: ctx.calendar)
        let head = ["Smith changed the plan: \(title)", "When: \(stamp)"]
        let howTo = "To undo: ask Smith to undo it while Smith stays unlocked (up to 12 hours), or change these items back here in Chronicles."
        let record = ChroniclesShapes.html((head + text + [howTo]).joined(separator: "\n"))
        var recorded = false
        if let topic = await changesTopic(writer) {
            let meta: JSONValue = ["_taxonomyId": .number(Double(topic)), "_customFields": ["smithKind": "planChange", "tags": [.string(MemoryTags.change)]]]
            if let id = try? await writer.createEntry(content: record, metadata: meta, owned: true, now: ctx.now()) {
                recorded = true
                let undone = ChroniclesShapes.html((["UNDONE. Smith put all of this back as it was."] + head + text).joined(separator: "\n"))
                // Undone last-first: the record is marked once everything else is back
                undos.insert(.restoreEntry(id: id, content: undone, metadata: meta), at: 0)
            }
        }

        let summary = "Changed the plan: \(title) (\(steps.count) \(steps.count == 1 ? "item" : "items"))."
        await ctx.didWrite(WriteResult(summary: summary, undo: .all(undos), keepFor: planUndoWindow))
        return ([summary] + text + [
            recorded ? "Recorded in Chronicles under \"\(SmithTopics.aiMemory)\", tagged \"\(MemoryTags.change)\"." : "The record couldn't be saved in Chronicles; the changes themselves are saved.",
            "One undo takes all of it back (undo_change), while Smith stays unlocked.",
        ]).joined(separator: "\n")
    }

    /// AI Memory, where the record goes (tagged "change"), made the first time anything needs it.
    func changesTopic(_ writer: ChroniclesWriter) async -> Int? {
        // Kept from AI: no record is written there (the changes themselves are still saved)
        if let id = await ctx.topicID([SmithTopics.aiMemory]) { return await ctx.isKeptFromAI(topic: id) ? nil : id }
        return try? await writer.createTopic(named: SmithTopics.aiMemory, taken: await ctx.takenTopicIDs())
    }

    struct Problem: Error { var text: String }

    func step(_ item: JSONValue, _ snap: ChroniclesSnapshot) -> Result<Step, Problem> {
        let why = String((item["why"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard !why.isEmpty else { return .failure(Problem(text: "it has no \"why\".")) }
        switch item["kind"]?.string {
        case "task": return taskStep(item, snap, why)
        case "event": return eventStep(item, snap, why)
        case "goal": return roadmapStep(item, snap, why, goal: true)
        case "milestone": return roadmapStep(item, snap, why, goal: false)
        default: return .failure(Problem(text: "kind must be task, event, goal or milestone."))
        }
    }

    func was(_ old: String?) -> String { " (was \(old.map { Day.isValid($0) ? Day.short($0) : $0 } ?? "none"))" }

    func taskStep(_ item: JSONValue, _ snap: ChroniclesSnapshot, _ why: String) -> Result<Step, Problem> {
        let (picked, problem) = pickTask(snap, item, idKey: "id", wordsKey: "name")
        guard let task = picked, let id = Int(task.id) else { return .failure(Problem(text: problem ?? "no such task.")) }
        var set: [String: JSONValue] = [:]
        var said: [String] = []
        var newDate: String?? = nil
        if let v = item["date"]?.string {
            if isClear(v) { set["scheduledDate"] = ""; said.append("no planned day" + was(task.scheduledDate)); newDate = .some(nil) }
            else if let d = validDay(v) { set["scheduledDate"] = .string(d); said.append("planned for \(Day.short(d))" + was(task.scheduledDate)); newDate = .some(d) }
            else { return .failure(Problem(text: "\"\(task.title)\": date must be YYYY-MM-DD or \"none\".")) }
        }
        if let v = item["time"]?.string {
            if isClear(v) { set["scheduledTime"] = ""; said.append("no time") }
            else if let t = normalTime(v) { set["scheduledTime"] = .string(t); said.append("at \(t)") }
            else { return .failure(Problem(text: "\"\(task.title)\": time must be HH:MM or \"none\".")) }
        }
        if timeWithoutDay(set) { return .failure(Problem(text: "\"\(task.title)\": a time needs a day; give its date, or leave the date as it is.")) }
        if let p = item["part"]?.string {
            guard let part = partOfDay(p) else { return .failure(Problem(text: "\"\(task.title)\": part must be morning, noon, night, all_day or none.")) }
            set.merge(part.fields) { _, new in new }; said.append(part.said)
        }
        if let v = item["deadline"]?.string {
            if isClear(v) { set["deadline"] = ""; said.append("no deadline" + was(task.deadline)) }
            else if let d = validDay(v) { set["deadline"] = .string(d); said.append("deadline \(Day.short(d))" + was(task.deadline)) }
            else { return .failure(Problem(text: "\"\(task.title)\": deadline must be YYYY-MM-DD or \"none\".")) }
        }
        if let p = item["priority"]?.string {
            guard taskPriorities.contains(p) else { return .failure(Problem(text: "\"\(task.title)\": priority must be urgent, high, medium, low or none.")) }
            set["priority"] = .string(p); said.append((p == "none" ? "no priority" : "\(p) priority") + " (was \(task.priority))")
        }
        var status: String?
        if let s = item["status"]?.string {
            guard ["todo", "in_progress", "done", "set_aside"].contains(s) else { return .failure(Problem(text: "\"\(task.title)\": a task's status must be todo, in_progress, done or set_aside.")) }
            status = s
            said.append(["todo": "back to to-do", "in_progress": "in progress", "done": "done", "set_aside": "set aside (backlog)"][s]! + " (was \(Commitment.of(task).rawValue))")
        }
        guard !set.isEmpty || status != nil else { return .failure(Problem(text: "nothing to change on \"\(task.title)\".")) }
        // Moved to another day: the deadline moves with it (unless this item sets the deadline)
        var movedDeadline: String?
        if set["deadline"] == nil, let d = newDate ?? nil,
           let moved = ChroniclesShapes.movedDeadline(from: task.scheduledDate, to: d, deadline: task.deadline) {
            movedDeadline = moved
            said.append("deadline moved with it to \(Day.short(String(moved.prefix(10))))" + was(task.deadline))
        }
        // A day after its own deadline is worth saying
        let finalDate = (newDate ?? task.scheduledDate) ?? nil
        let finalDeadline = set["deadline"]?.string.map { $0.isEmpty ? nil : $0 } ?? movedDeadline ?? task.deadline
        if let d = finalDate, let dl = finalDeadline, d > dl, newDate != nil || set["deadline"] != nil { said.append("note: that is after its deadline, \(Day.short(dl))") }
        let today = ctx.today
        return .success(Step(entryID: id, label: "Task \"\(task.title)\"", what: said.joined(separator: ", "), why: why, taskID: task.id, newDate: newDate) { [set, status] content, meta in
            // (A time on a task with no day gives it one, worked out from the fresh read)
            var touched = set.isEmpty ? Set<String>() : ChroniclesShapes.editTask(&content, &meta, set, today: today)
            if let status {
                ChroniclesShapes.setTaskStatus(&meta, to: status == "set_aside" ? "backlog" : status)
                if status == "set_aside", var cf = meta["_customFields"]?.object { cf["isBacklog"] = true; meta["_customFields"] = .object(cf) }
                touched.formUnion(["isCompleted", "isInProgress", "isInReview", "isBacklog"])
            }
            return touched
        })
    }

    func eventStep(_ item: JSONValue, _ snap: ChroniclesSnapshot, _ why: String) -> Result<Step, Problem> {
        var ev: CalendarItem?
        if let id = item["id"]?.int.map(String.init) ?? item["id"]?.string, !id.isEmpty {
            ev = snap.calendar.first { $0.id == id }
            if ev == nil { return .failure(Problem(text: "no event has id \(id).")) }
        } else {
            let q = item["name"]?.string ?? ""
            let (match, candidates) = bestMatch(snap.calendar, name: \.title, query: q)
            if match == nil {
                return .failure(Problem(text: candidates.isEmpty ? "no event matches \"\(q)\"." : "\"\(q)\" could be more than one event; use its id from plan_review."))
            }
            ev = match
        }
        guard let ev, let id = Int(ev.id) else { return .failure(Problem(text: "no such event.")) }
        if ev.repeatRule != nil {
            return .failure(Problem(text: "\"\(ev.title)\" repeats, so a plan can't move it. Leave it out, and offer to change the whole series with edit_event, or they can change one day in Chronicles."))
        }
        var set: [String: JSONValue] = [:]
        var said: [String] = []
        if let v = item["date"]?.string {
            guard let d = validDay(v) else { return .failure(Problem(text: "\"\(ev.title)\": date must be YYYY-MM-DD.")) }
            set.merge(movedEventFields(ev, to: d)) { _, new in new }
            said.append("moved to \(Day.short(d))" + was(ev.startDate))
        }
        if let v = item["time"]?.string {
            guard let t = normalTime(v) else { return .failure(Problem(text: "\"\(ev.title)\": time must be HH:MM.")) }
            set["startTime"] = .string(t); said.append("starts \(t)" + was(ev.startTime))
            if ev.allDay { set["allDay"] = false }
            // The same length as before, unless a new end is given
            if item["end_time"] == nil, let a = minutes(ev.startTime), let b = minutes(ev.endTime), b > a, let n = minutes(t), n + (b - a) < 24 * 60 {
                let e = n + (b - a)
                set["endTime"] = .string(String(format: "%02d:%02d", e / 60, e % 60)); said.append("ends \(set["endTime"]?.string ?? "")")
            }
        }
        if let v = item["end_time"]?.string {
            guard let t = normalTime(v) else { return .failure(Problem(text: "\"\(ev.title)\": end_time must be HH:MM.")) }
            set["endTime"] = .string(t); said.append("ends \(t)" + was(ev.endTime))
        }
        guard !set.isEmpty else { return .failure(Problem(text: "nothing to change on \"\(ev.title)\".")) }
        let meeting = ev.isMeeting
        return .success(Step(entryID: id, label: "\(meeting ? "Meeting" : "Event") \"\(ev.title)\"", what: said.joined(separator: ", "), why: why, taskID: nil, newDate: nil) { [set] content, meta in
            ChroniclesShapes.editEvent(&content, &meta, isMeeting: meeting, set)
        })
    }

    /// The roadmap: a goal's or a milestone's status and dates.
    func roadmapStep(_ item: JSONValue, _ snap: ChroniclesSnapshot, _ why: String, goal: Bool) -> Result<Step, Problem> {
        let word = goal ? "goal" : "milestone"
        let pool: [(id: String, title: String, status: String, start: String?, target: String?)] = goal
            ? snap.goals.map { ($0.id, $0.title, $0.status, $0.startOn, $0.targetDate) }
            : snap.milestones.map { ($0.id, $0.title, $0.status, $0.startOn, $0.targetDate) }
        var found = pool.first { _ in false }
        if let id = item["id"]?.int.map(String.init) ?? item["id"]?.string, !id.isEmpty {
            found = pool.first { $0.id == id }
            if found == nil { return .failure(Problem(text: "no \(word) has id \(id).")) }
        } else {
            let q = item["name"]?.string ?? ""
            let (match, candidates) = bestMatch(pool, name: \.title, query: q)
            if match == nil {
                return .failure(Problem(text: candidates.isEmpty ? "no \(word) matches \"\(q)\"." : "\"\(q)\" could be more than one \(word): \(candidates.joined(separator: ", ")). Use its id."))
            }
            found = match
        }
        guard let it = found, let id = Int(it.id) else { return .failure(Problem(text: "no such \(word).")) }
        guard it.status != "completed" else { return .failure(Problem(text: "\"\(it.title)\" is completed; reopening it is done in Chronicles.")) }
        var set: [String: JSONValue] = [:]
        var said: [String] = []
        if let s = item["status"]?.string {
            let allowed = goal ? ["new", "planned", "in_progress", "paused"] : ["not_started", "planned", "in_progress"]
            guard allowed.contains(s) else {
                return .failure(Problem(text: "\"\(it.title)\": a \(word)'s status must be one of \(allowed.joined(separator: ", ")). Completing it is done in Chronicles."))
            }
            set[goal ? "goalStatus" : "milestoneStatus"] = .string(s)
            if !goal { set["isCompleted"] = false }
            said.append("now \(s.replacingOccurrences(of: "_", with: " ")) (was \(it.status.replacingOccurrences(of: "_", with: " ")))")
        }
        for (key, field, label, old) in [("target_date", "targetDate", "target", it.target), ("start_on", "startOn", "starts", it.start)] {
            guard let v = item[key]?.string else { continue }
            if isClear(v) { set[field] = ""; said.append("no \(label) date" + was(old)) }
            else if let d = validDay(v) { set[field] = .string(d); said.append("\(label) \(Day.short(d))" + was(old)) }
            else { return .failure(Problem(text: "\"\(it.title)\": \(key) must be YYYY-MM-DD or \"none\".")) }
        }
        guard !set.isEmpty else { return .failure(Problem(text: "nothing to change on \"\(it.title)\".")) }
        return .success(Step(entryID: id, label: "\(goal ? "Goal" : "Milestone") \"\(it.title)\"", what: said.joined(separator: ", "), why: why, taskID: nil, newDate: nil) { [set] _, meta in
            var cf = meta["_customFields"]?.object ?? [:]
            for (k, v) in set { cf[k] = v }
            meta["_customFields"] = .object(cf)
            return Set(set.keys)
        })
    }
}
