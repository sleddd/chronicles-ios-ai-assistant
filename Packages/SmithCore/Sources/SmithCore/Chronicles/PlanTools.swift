import Foundation

// Changing their plan in Chronicles: a task's details, its blockers, deleting a
// task, today's priorities, calendar events, and the tags on their entries.
// Same rules as the other action tools: `explicit` or ask first, a fresh read
// before every save, and an Undo for two minutes.

/// A task by `task_id` (from find_tasks) or by words from its title.
/// Open tasks first; done ones only when no open task matches.
func pickTask(_ snapshot: ChroniclesSnapshot, _ input: JSONValue, idKey: String = "task_id", wordsKey: String = "task") -> (PlanTask?, String?) {
    if let id = input[idKey]?.int.map(String.init) ?? input[idKey]?.string, !id.isEmpty {
        if let matchedTask = snapshot.tasks.first(where: { $0.id == id }) { return (matchedTask, nil) }
        return (nil, "No task has that id.")
    }
    let query = input[wordsKey]?.string ?? ""
    guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return (nil, "Which task? Give words from its title.") }
    var (task, candidates) = bestMatch(snapshot.tasks.filter(\.isOpen), name: \.title, query: query)
    if task == nil, candidates.isEmpty { (task, candidates) = bestMatch(snapshot.tasks, name: \.title, query: query) }
    if let task { return (task, nil) }
    return (nil, candidates.isEmpty ? "No task matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", ")). (find_tasks gives each one's id.)")
}

/// A day from outside (the model, a record read back): exactly YYYY-MM-DD and a day that exists.
func validDay(_ day: String?) -> String? { day.flatMap { Day.isReal($0) ? $0 : nil } }

func validTime(_ time: String?) -> String? {
    guard let time, time.utf8.count == 5, time.dropFirst(2).first == ":", time.allSatisfy({ $0 == ":" || ("0"..."9").contains($0) }),
          let hour = Int(time.prefix(2)), let minute = Int(time.suffix(2)), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
    return time
}

/// A time as someone might give it ("7:30", "07:30") made HH:MM; nil when it isn't a time of day.
func normalTime(_ time: String?) -> String? {
    guard let trimmed = time?.trimmingCharacters(in: .whitespaces) else { return nil }
    return validTime(trimmed.utf8.count == 4 ? "0" + trimmed : trimmed)
}

let taskPriorities = ["urgent", "high", "medium", "low", "none"]

/// A task's "part of the day" as Chronicles stores it, and how to say it; nil when `part` isn't one.
func partOfDay(_ part: String) -> (fields: [String: JSONValue], said: String)? {
    switch part {
    case "all_day": (["scheduledPart": "morning", "scheduledPartEnd": "night"], "all day")
    case "none": (["scheduledPart": "", "scheduledPartEnd": ""], "no part of the day")
    case "morning", "noon", "night":
        (["scheduledPart": .string(part), "scheduledPartEnd": ""], "in the \(part == "noon" ? "afternoon" : part == "night" ? "evening" : part)")
    default: nil
    }
}

/// An event moved to another day: its start, and its end kept the same number of days after.
func movedEventFields(_ event: CalendarItem, to day: String) -> [String: JSONValue] {
    var changes: [String: JSONValue] = ["startDate": .string(day)]
    if let end = event.endDate, end > event.startDate { changes["endDate"] = .string(Day.addDays(day, Day.daysBetween(event.startDate, end))) }
    else if event.endDate != nil { changes["endDate"] = .string(day) }
    return changes
}

/// Minutes in a day: an event's end can't be later than this on its own day.
let minutesInDay = 24 * 60

/// "HH:MM" for minutes after midnight.
func clockText(_ totalMinutes: Int) -> String { String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60) }

/// The event runs over more than one day (its end time can then be earlier than its start).
func spansDays(_ event: CalendarItem) -> Bool {
    guard let end = event.endDate, !end.isEmpty else { return false }
    return end > event.startDate
}

/// The end an event takes when only its start moves: the same length as before. "" (no end)
/// when that would run past midnight, or when its old times give no length and the old end
/// would now come before the new start. nil: the end needs no change.
func endTimeKeepingLength(_ event: CalendarItem, newStart: String) -> String? {
    guard !spansDays(event), let newStartMinutes = minutes(newStart), let oldEnd = minutes(event.endTime) else { return nil }
    if let oldStart = minutes(event.startTime), oldEnd > oldStart {
        let newEnd = newStartMinutes + (oldEnd - oldStart)
        return newEnd < minutesInDay ? clockText(newEnd) : ""
    }
    return oldEnd > newStartMinutes ? nil : ""
}

/// A one-day event whose end (as it would be after a change) comes before its start.
func endPrecedesStart(_ event: CalendarItem, start: String?, end: String?) -> Bool {
    guard !spansDays(event), let startMinutes = minutes(start ?? event.startTime), let endMinutes = minutes(end) else { return false }
    return endMinutes < startMinutes
}

/// What a kept-length end says ("ends 15:30", or "no end time").
func endTimeWords(_ endTime: String) -> String { endTime.isEmpty ? "no end time (the old one would have come before the new start or run past midnight)" : "ends \(endTime)" }

/// Taking the day off a task while giving it a time can't both be done: a time needs a day.
func timeWithoutDay(_ changes: [String: JSONValue]) -> Bool {
    changes["scheduledDate"]?.string == "" && !(changes["scheduledTime"]?.string ?? "").isEmpty
}

/// "none", "clear" or "" means take it off.
func isClear(_ text: String?) -> Bool {
    guard let answer = text?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
    return answer.isEmpty || answer == "none" || answer == "clear" || answer == "no"
}

/// Undo for an edit: the fields as they were, and the text too when that changed.
func editUndo(id: Int, before: (content: String, metadata: JSONValue), touched: Set<String>, contentChanged: Bool) -> UndoAction {
    if contentChanged { return .restoreEntry(id: id, content: before.content, metadata: before.metadata) }
    let fieldsBefore = before.metadata["_customFields"]?.object ?? [:]
    return .restoreFields(id: id, fields: Dictionary(uniqueKeysWithValues: touched.map { ($0, fieldsBefore[$0]) }))
}

public struct EditTaskTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "edit_task" }
    public var description: String {
        "Change a Chronicles task: move or reschedule it (date, time, part of the day), or change its title, deadline, priority, goal or type. Fields left out stay as they are; \"none\" clears a field. For status use set_task_status."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "task": ["type": "string", "description": "Words from the task's title"],
            "task_id": ["type": "string", "description": "The task's id from find_tasks, when words aren't enough"],
            "title": ["type": "string"],
            "date": ["type": "string", "description": "YYYY-MM-DD to plan it for, or \"none\""],
            "time": ["type": "string", "description": "HH:MM (24-hour), or \"none\""],
            "part": ["type": "string", "enum": ["morning", "noon", "night", "all_day", "none"], "description": "Part of the day"],
            "deadline": ["type": "string", "description": "YYYY-MM-DD, or \"none\""],
            "deadline_time": ["type": "string", "description": "HH:MM, or \"none\""],
            "priority": ["type": "string", "enum": ["urgent", "high", "medium", "low", "none"]],
            "goal": ["type": "string", "description": "A goal by name, or \"none\""],
            "type": ["type": "string", "description": "A task type by name (see find_tasks), or \"none\""],
            "explicit": explicitProperty,
        ], "required": ["explicit"], "additionalProperties": false]
    }

    public func run(_ input: JSONValue) async throws -> String {
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let (picked, problem) = pickTask(snapshot, input)
        guard let task = picked, let id = Int(task.id) else { return problem ?? "No such task." }

        var changes: [String: JSONValue] = [:]
        var said: [String] = []
        if let newTitle = input["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !newTitle.isEmpty {
            changes["taskDescription"] = .string(String(newTitle.prefix(200))); said.append("renamed to \"\(newTitle.prefix(200))\"")
        }
        for (key, field, label) in [("date", "scheduledDate", "planned for"), ("deadline", "deadline", "deadline")] {
            guard let givenDay = input[key]?.string else { continue }
            if isClear(givenDay) { changes[field] = ""; said.append("no \(key == "date" ? "planned date" : "deadline")") }
            else if let day = validDay(givenDay) { changes[field] = .string(day); said.append("\(label) \(Day.short(day))") }
            else { return "\(key) must be YYYY-MM-DD." }
        }
        for (key, field, label) in [("time", "scheduledTime", "at"), ("deadline_time", "deadlineTime", "due by")] {
            guard let givenTime = input[key]?.string else { continue }
            if isClear(givenTime) { changes[field] = ""; said.append("no \(key == "time" ? "time" : "deadline time")") }
            else if let time = normalTime(givenTime) { changes[field] = .string(time); said.append("\(label) \(time)") }
            else { return "\(key) must be HH:MM (24-hour)." }
        }
        if timeWithoutDay(changes) { return "A time needs a day: give the date it's planned for, or leave the date as it is." }
        if changes["deadline"] == nil, let plannedDay = changes["scheduledDate"]?.string, !plannedDay.isEmpty,
           let moved = ChroniclesShapes.movedDeadline(from: task.scheduledDate, to: plannedDay, deadline: task.deadline) {
            said.append("deadline moved with it to \(Day.short(String(moved.prefix(10)))) (was \(Day.short(String((task.deadline ?? "").prefix(10)))))")
        }
        if let partName = input["part"]?.string {
            guard let part = partOfDay(partName) else { return "part must be morning, noon, night, all_day or none." }
            changes.merge(part.fields) { _, new in new }; said.append(part.said)
        }
        if let priority = input["priority"]?.string, taskPriorities.contains(priority) {
            changes["priority"] = .string(priority); said.append(priority == "none" ? "no priority" : "\(priority) priority")
        }
        if let goalName = input["goal"]?.string {
            if isClear(goalName) { changes["parentGoalId"] = .null; changes["parentMilestoneId"] = .null; said.append("no goal") }
            else {
                let (goal, candidates) = bestMatch(snapshot.goals, name: \.title, query: goalName)
                guard let goal, let goalNumber = Int(goal.id) else {
                    return candidates.isEmpty ? "No goal matches \"\(goalName)\"." : "Which goal? \(candidates.joined(separator: ", "))."
                }
                changes["parentGoalId"] = .number(Double(goalNumber))
                if task.goalID != goal.id { changes["parentMilestoneId"] = .null }
                said.append("goal \(goal.title)")
            }
        }
        if let typeName = input["type"]?.string {
            if isClear(typeName) { changes["taskType"] = ""; said.append("no type") }
            else if let match = snapshot.taskTypes.first(where: { $0.lowercased() == typeName.trimmingCharacters(in: .whitespaces).lowercased() }) {
                changes["taskType"] = .string(match); said.append("type \(match)")
            } else {
                return "There's no task type called \"\(typeName)\". Their types: \(snapshot.taskTypes.joined(separator: ", "))."
            }
        }
        guard !changes.isEmpty else { return "Nothing to change on \"\(task.title)\"." }
        let what = said.joined(separator: ", ")
        guard input["explicit"]?.bool == true else { return askFirst("change \"\(task.title)\" (\(what))") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        var touched = Set<String>()
        var newContent = ""
        let today = context.today
        let before = try await writer.updateEntry(id: id) { content, metadata in
            // (A time on a task with no day gives it one, worked out from the fresh read)
            touched = ChroniclesShapes.editTask(&content, &metadata, changes, today: today)
            newContent = content
        }
        let writeResult = WriteResult(summary: "Changed \"\(task.title)\": \(what).",
                            undo: editUndo(id: id, before: before, touched: touched, contentChanged: newContent != before.content))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct DeleteTaskTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "delete_task" }
    public var description: String {
        "Delete a Chronicles task. Chronicles keeps a copy they can put back for two weeks, and Undo works for two minutes. Tasks only."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "task": ["type": "string", "description": "Words from the task's title"],
            "task_id": ["type": "string", "description": "The task's id from find_tasks"],
            "explicit": explicitProperty,
        ], "required": ["explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let (picked, problem) = pickTask(snapshot, input)
        guard let task = picked, let id = Int(task.id) else { return problem ?? "No such task." }
        guard input["explicit"]?.bool == true else { return askFirst("delete the task \"\(task.title)\"") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        let kept: Int?
        do { kept = try await writer.deleteEntry(id: id) } catch ChroniclesError.refused {
            return "Chronicles didn't let Smith delete it (Chronicles may need updating first). They can delete it in Chronicles."
        }
        let writeResult = WriteResult(summary: "Deleted the task \"\(task.title)\". Chronicles keeps a copy for two weeks.",
                            undo: kept.map { .restoreDeleted(changeID: $0) })
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct TaskBlockersTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "task_blockers" }
    public var description: String {
        "A task's \"Blocked by\" line in Chronicles. Add a blocker (another task that has to be done first, or a short note like \"waiting on Dana's reply\"), remove one, or clear them all. A task blocker clears itself once that task is done."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "task": ["type": "string", "description": "Words from the blocked task's title"],
            "task_id": ["type": "string", "description": "The blocked task's id from find_tasks"],
            "action": ["type": "string", "enum": ["add", "remove", "clear"]],
            "blocked_by_task": ["type": "string", "description": "add: words from the title of the task in the way"],
            "blocked_by_task_id": ["type": "string", "description": "add: that task's id from find_tasks"],
            "note": ["type": "string", "description": "add: a short note instead of a task (at most 200 characters)"],
            "which": ["type": "string", "description": "remove: words from the blocker (its note or its task's title)"],
            "explicit": explicitProperty,
        ], "required": ["action", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let (picked, problem) = pickTask(snapshot, input)
        guard let task = picked, let id = Int(task.id) else { return problem ?? "No such task." }
        let action = input["action"]?.string ?? ""
        let title = { (blocker: TaskBlocker) in blocker.note ?? snapshot.tasks.first { $0.id == blocker.taskID }?.title ?? "another task" }

        // Worked out from what Smith holds, then applied to a fresh read
        var adding: TaskBlocker?
        var removing: TaskBlocker?
        var what: String
        switch action {
        case "add":
            if input["blocked_by_task"] != nil || input["blocked_by_task_id"] != nil {
                let (other, otherProblem) = pickTask(snapshot, input, idKey: "blocked_by_task_id", wordsKey: "blocked_by_task")
                guard let other else { return otherProblem ?? "No such task." }
                guard other.id != task.id else { return "A task can't block itself." }
                adding = TaskBlocker(taskID: other.id); what = "mark \"\(task.title)\" blocked by \"\(other.title)\""
            } else if let note = input["note"]?.string.map(TaskBlocker.cleanNote), !note.isEmpty {
                adding = TaskBlocker(note: note); what = "mark \"\(task.title)\" blocked: \(note)"
            } else { return "Say what's in the way: another task, or a short note." }
            if task.blockers.count >= TaskBlocker.maxPerTask { return "\"\(task.title)\" already has \(TaskBlocker.maxPerTask) blockers, the most it can have." }
        case "remove":
            let query = input["which"]?.string ?? ""
            let (blocker, candidates) = bestMatch(task.blockers, name: title, query: query)
            guard let blocker else {
                if task.blockers.isEmpty { return "\"\(task.title)\" has no blockers." }
                return candidates.isEmpty ? "Its blockers: \(task.blockers.map(title).joined(separator: "; ")). Which one?" : "Which one? \(candidates.joined(separator: ", "))."
            }
            removing = blocker; what = "take \"\(title(blocker))\" off what's blocking \"\(task.title)\""
        case "clear":
            if task.blockers.isEmpty { return "\"\(task.title)\" has no blockers." }
            what = "clear everything blocking \"\(task.title)\""
        default: return "action must be add, remove or clear."
        }
        guard input["explicit"]?.bool == true else { return askFirst(what) }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        var removed = true
        // nil = added; otherwise why the fresh read wouldn't take it
        var notAdded: String?
        let before = try await writer.updateEntry(id: id) { _, metadata in
            var customFields = metadata["_customFields"]?.object ?? [:]
            var list = TaskBlocker.list(from: customFields["blockers"])
            switch action {
            case "add":
                guard let blockerToAdd = adding else { break }
                if list.contains(where: { existing in (existing.taskID != nil && existing.taskID == blockerToAdd.taskID) || (existing.note != nil && existing.note?.lowercased() == blockerToAdd.note?.lowercased()) }) {
                    notAdded = "That was already blocking \"\(task.title)\"; nothing was changed."
                } else if list.count >= TaskBlocker.maxPerTask {
                    notAdded = "\"\(task.title)\" already has \(TaskBlocker.maxPerTask) blockers, the most it can have; nothing was changed."
                } else {
                    list.append(blockerToAdd)
                }
            case "remove":
                let count = list.count
                if let blockerToRemove = removing { list.removeAll { $0.same(blockerToRemove) } }
                removed = list.count < count
            default: list = []
            }
            customFields["blockers"] = .array(list.map(\.json))
            metadata["_customFields"] = .object(customFields)
        }
        // Gone from Chronicles since Smith last looked: say so rather than claim it
        if action == "remove", !removed { return "That blocker wasn't on \"\(task.title)\" any more; nothing was changed." }
        if action == "add", let notAdded { return notAdded }
        let summary: String
        switch action {
        case "add": summary = "\"\(task.title)\" is now blocked by \(adding.map(title).map { "\"\($0)\"" } ?? "that")."
        case "remove": summary = "Took that blocker off \"\(task.title)\"."
        default: summary = "Cleared the blockers on \"\(task.title)\"."
        }
        let writeResult = WriteResult(summary: summary, undo: .restoreFields(id: id, fields: ["blockers": before.metadata["_customFields"]?["blockers"]]))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct EditPrioritiesTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "edit_priorities" }
    public var description: String {
        "Their priorities list in Chronicles (the one on the dashboard): add an item, reword it, tick it off or untick it, move it to another place, or remove it. new_list starts a fresh list (the old one stays in Chronicles), with text as its first item if given."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["add", "rename", "done", "undone", "move", "remove", "new_list"]],
            "item": ["type": "string", "description": "Words from the item, or its number in the list (1 = first). Not for add or new_list."],
            "text": ["type": "string", "description": "add / rename: the item's words; new_list: the first item (optional)"],
            "position": ["type": "integer", "minimum": 1, "description": "add / move: where it goes (1 = top). Default: the end for add."],
            "explicit": explicitProperty,
        ], "required": ["action", "explicit"], "additionalProperties": false]
    }

    /// The list after the change, and what it did in words (nil list = a problem, in the words).
    /// The item meant by `item` (its number, or words from it), or what's wrong, in words.
    static func resolve(_ item: String?, in list: [PriorityList.Item]) -> (Int?, String) {
        let query = item?.trimmingCharacters(in: .whitespaces) ?? ""
        if let number = Int(query) { return (1...max(1, list.count)).contains(number) && number <= list.count ? (number - 1, "") : (nil, "There's no number \(number) on the list.") }
        let (match, candidates) = bestMatch(Array(list.enumerated()), name: { $0.element.text }, query: query)
        if let match { return (match.offset, "") }
        if list.isEmpty { return (nil, "The priorities list is empty.") }
        return (nil, candidates.isEmpty ? "Nothing on the list matches \"\(query)\". The list: \(list.map(\.text).joined(separator: "; "))." : "Which one? \(candidates.joined(separator: ", ")).")
    }

    static func apply(_ action: String, to items: [PriorityList.Item], item: String?, text: String?, position: Int?) -> ([PriorityList.Item]?, String) {
        var list = items
        func index() -> (Int?, String) { resolve(item, in: list) }
        let words = text.map { $0.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) } ?? ""
        switch action {
        case "add":
            guard !words.isEmpty else { return (nil, "What should the priority say?") }
            let insertIndex = min(max((position ?? list.count + 1) - 1, 0), list.count)
            list.insert(.init(text: words, done: false, id: UUID().uuidString.lowercased()), at: insertIndex)
            return (list, "added \"\(words)\" to the priorities")
        case "rename":
            guard !words.isEmpty else { return (nil, "What should it say instead?") }
            let (itemIndex, problem) = index(); guard let itemIndex else { return (nil, problem) }
            let old = list[itemIndex].text; list[itemIndex].text = words
            return (list, "reworded \"\(old)\" to \"\(words)\"")
        case "done", "undone":
            let (itemIndex, problem) = index(); guard let itemIndex else { return (nil, problem) }
            list[itemIndex].done = action == "done"
            return (list, action == "done" ? "ticked off \"\(list[itemIndex].text)\"" : "unticked \"\(list[itemIndex].text)\"")
        case "move":
            let (itemIndex, problem) = index(); guard let itemIndex else { return (nil, problem) }
            guard let position else { return (nil, "Where should it go? Give a position (1 = top).") }
            let movedItem = list.remove(at: itemIndex)
            list.insert(movedItem, at: min(max(position - 1, 0), list.count))
            return (list, "moved \"\(movedItem.text)\" to number \(min(max(position, 1), list.count))")
        case "remove":
            let (itemIndex, problem) = index(); guard let itemIndex else { return (nil, problem) }
            let removedItem = list.remove(at: itemIndex)
            return (list, "removed \"\(removedItem.text)\" from the priorities")
        case "new_list":
            guard !words.isEmpty else { return ([], "started a new priorities list") }
            return ([.init(text: words, done: false, id: UUID().uuidString.lowercased())], "started a new priorities list with \"\(words)\"")
        default: return (nil, "action must be add, rename, done, undone, move, remove or new_list.")
        }
    }

    public func run(_ input: JSONValue) async throws -> String {
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let action = input["action"]?.string ?? ""
        let item = input["item"]?.string ?? input["item"]?.int.map(String.init)
        let text = input["text"]?.string, position = input["position"]?.int
        // Checked against what Smith holds first, so the question it asks is the right one
        let (preview, said) = Self.apply(action, to: snapshot.priorities?.items ?? [], item: item, text: text, position: position)
        guard preview != nil else { return said }
        guard input["explicit"]?.bool == true else {
            // "ticked off \"Call Mum\"" → "tick off \"Call Mum\"", for the question
            let verbs = [("added", "add"), ("reworded", "reword"), ("ticked off", "tick off"), ("unticked", "untick"), ("moved", "move"), ("removed", "remove"),
                         ("started", "start")]
            let ask = verbs.first { said.hasPrefix($0.0) }.map { verbPair in verbPair.1 + said.dropFirst(verbPair.0.count) } ?? said
            return askFirst(ask)
        }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        // The item they confirmed, as Smith holds it: found again in the fresh read by its
        // id, so a list reordered in Chronicles since can't turn "number 2" into another item
        let target: PriorityList.Item? = action == "add" ? nil
            : Self.resolve(item, in: snapshot.priorities?.items ?? []).0.map { (snapshot.priorities?.items ?? [])[$0] }

        // One new list a day at a time: an add that waited while another made the list goes on that list
        return try await WriteQueue.shared.run(WriteQueue.prioritiesKey(day: context.today)) {
            // A fresh list: a new Priorities entry, which becomes the one on the dashboard
            if action == "new_list", let list = preview { return try await startList(list, said: said, writer) }
            var listEntryID = snapshot.priorities?.entryID.flatMap(Int.init)
            if listEntryID == nil { listEntryID = await context.snapshot()?.priorities?.entryID.flatMap(Int.init) }
            guard let entryID = listEntryID else {
                // No list yet: a new Priorities entry, as Chronicles' dashboard makes one
                guard action == "add", let list = preview else { return "There's no priorities list yet." }
                return try await startList(list, said: said, writer)
            }
            return try await change(entryID: entryID, action: action, item: item, target: target, text: text, position: position, said: said, writer)
        }
    }

    /// A new Priorities list holding `list`, unless Priorities is kept from AI.
    func startList(_ list: [PriorityList.Item], said: String, _ writer: ChroniclesWriter) async throws -> String {
        guard let topic = await context.topicID(["Priorities"]) else { return "There's no Priorities topic in Chronicles yet." }
        if await context.isKeptFromAI(topic: topic) { return "They keep Priorities from AI, so you can't start a list. They can do it in Chronicles." }
        let shape = ChroniclesShapes.newPriorities(list, day: context.today, topicID: topic)
        let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: context.now())
        let summary = said.hasPrefix("started") ? said.prefix(1).uppercased() + said.dropFirst() + "." : "Started a priorities list: \(said)."
        let writeResult = WriteResult(summary: summary, undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary
    }

    /// The change made to the list as Chronicles has it now (read fresh); `target` is found again by its id.
    func change(entryID: Int, action: String, item: String?, target: PriorityList.Item?, text: String?, position: Int?,
                said: String, _ writer: ChroniclesWriter) async throws -> String {
        var result = said
        var failed = false
        let before = try await writer.updateEntry(id: entryID) { _, metadata in
            var customFields = metadata["_customFields"]?.object ?? [:]
            let fresh = PriorityList.items(from: customFields["priorities"])
            var which = item
            if let target {
                guard let freshIndex = fresh.firstIndex(where: { $0.same(target) }) else {
                    failed = true; result = "\"\(target.text)\" isn't on the priorities list any more; nothing was changed."; return
                }
                which = String(freshIndex + 1)
            }
            let (list, words) = Self.apply(action, to: fresh, item: which, text: text, position: position)
            guard let list else { failed = true; result = words; return }
            result = words
            customFields["priorities"] = ChroniclesShapes.priorities(list)
            metadata["_customFields"] = .object(customFields)
        }
        // The list changed in Chronicles since Smith last looked, and the item isn't there now: nothing was changed
        if failed { return result }
        let writeResult = WriteResult(summary: result.prefix(1).uppercased() + result.dropFirst() + ".",
                            undo: .restoreFields(id: entryID, fields: ["priorities": before.metadata["_customFields"]?["priorities"]]))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct EditEventTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "edit_event" }
    public var description: String {
        "Move or change an event or meeting in their Chronicles calendar: its title, day, start and end time, all-day or not, or place. Fields left out stay as they are."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "event": ["type": "string", "description": "Words from the event's title"],
            "event_id": ["type": "string", "description": "The event's id (from plan_review), when words and the day aren't enough"],
            "on": ["type": "string", "description": "YYYY-MM-DD it's on now, to tell events with the same name apart"],
            "title": ["type": "string"],
            "date": ["type": "string", "description": "New day, YYYY-MM-DD"],
            "start_time": ["type": "string", "description": "HH:MM (24-hour)"],
            "end_time": ["type": "string", "description": "HH:MM (24-hour), or \"none\""],
            "all_day": ["type": "boolean"],
            "location": ["type": "string", "description": "Where, or \"none\""],
            "whole_series": ["type": "boolean", "description": "true only after they confirm a change to a repeating event should change every time it repeats"],
            "explicit": explicitProperty,
        ], "required": ["explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let query = input["event"]?.string ?? ""
        var picked: CalendarItem?
        if let wanted = input["event_id"]?.int.map(String.init) ?? input["event_id"]?.string, !wanted.isEmpty {
            picked = snapshot.calendar.first { $0.id == wanted }
            if picked == nil { return "No event has that id." }
        } else {
            var pool = snapshot.calendar
            if let onDay = validDay(input["on"]?.string) {
                pool = pool.filter { candidate in
                    !Recurrence.occurrences(start: candidate.startDate, rule: candidate.repeatRule, from: onDay, to: onDay).isEmpty
                        || (candidate.repeatRule == nil && candidate.startDate <= onDay && (candidate.endDate ?? candidate.startDate) >= onDay)
                }
            }
            let (match, candidates) = bestMatch(pool, name: \.title, query: query)
            if match == nil {
                guard !candidates.isEmpty else { return "No event matches \"\(query)\"." }
                let days = pool.filter { candidates.contains($0.title) }.prefix(5).map { candidate in "\(candidate.title) (\(Day.short(candidate.startDate)), id \(candidate.id))" }
                return "Which one? \(days.joined(separator: ", ")). Give the day it's on, or its id."
            }
            picked = match
        }
        guard let event = picked, let id = Int(event.id) else { return "No such event." }

        var changes: [String: JSONValue] = [:]
        var said: [String] = []
        if let newTitle = input["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !newTitle.isEmpty {
            changes["title"] = .string(String(newTitle.prefix(200))); said.append("renamed to \"\(newTitle.prefix(200))\"")
        }
        if let givenDay = input["date"]?.string {
            guard let day = validDay(givenDay) else { return "date must be a real date, YYYY-MM-DD." }
            // A multi-day event keeps its length
            changes.merge(movedEventFields(event, to: day)) { _, new in new }
            said.append("moved to \(Day.short(day))")
        }
        if let givenStart = input["start_time"]?.string {
            guard let startTime = normalTime(givenStart) else { return "start_time must be HH:MM (24-hour)." }
            changes["startTime"] = .string(startTime); said.append("starts \(startTime)")
            if input["all_day"] == nil, event.allDay { changes["allDay"] = false }
            // The same length as before, unless a new end is given
            if input["end_time"] == nil, let newEnd = endTimeKeepingLength(event, newStart: startTime) {
                changes["endTime"] = .string(newEnd); said.append(endTimeWords(newEnd))
            }
        }
        if let givenEnd = input["end_time"]?.string {
            if isClear(givenEnd) { changes["endTime"] = ""; said.append("no end time") }
            else if let endTime = normalTime(givenEnd) { changes["endTime"] = .string(endTime); said.append("ends \(endTime)") }
            else { return "end_time must be HH:MM (24-hour)." }
        }
        if endPrecedesStart(event, start: changes["startTime"]?.string, end: changes["endTime"]?.string) {
            return "Not done: \"\(event.title)\" would end before it starts. Give an end_time after the start, or \"none\"."
        }
        if let allDay = input["all_day"]?.bool { changes["allDay"] = .bool(allDay); said.append(allDay ? "all day" : "not all day") }
        if let location = input["location"]?.string {
            if isClear(location) { changes["location"] = ""; said.append("no place") } else { changes["location"] = .string(String(location.prefix(200))); said.append("at \(location.prefix(200))") }
        }
        guard !changes.isEmpty else { return "Nothing to change on \"\(event.title)\"." }
        if event.repeatRule != nil, input["whole_series"]?.bool != true {
            return "Not done. \"\(event.title)\" repeats, and this would change every time it repeats. whole_series=true changes the whole series. Changing just one day is done in Chronicles."
        }
        let what = said.joined(separator: ", ")
        guard input["explicit"]?.bool == true else { return askFirst("change \"\(event.title)\" (\(what))") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        var touched = Set<String>()
        var newContent = ""
        let before = try await writer.updateEntry(id: id) { content, metadata in
            touched = ChroniclesShapes.editEvent(&content, &metadata, isMeeting: event.isMeeting, changes)
            newContent = content
        }
        let writeResult = WriteResult(summary: "Changed \"\(event.title)\": \(what).",
                            undo: editUndo(id: id, before: before, touched: touched, contentChanged: newContent != before.content))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

/// Tags on their journal and topic entries. Read-only; works while locked.
public struct FindTagsTool: LocalTool {
    let entries: @Sendable () async -> [TaggedEntry]
    public init(entries: @escaping @Sendable () async -> [TaggedEntry]) { self.entries = entries }
    public var name: String { "find_tags" }
    public var description: String {
        "The tags on their journal and topic entries in Chronicles. With no tag: every tag in use and how often. With a tag: the entries that have it (day, topic, id and other tags; never the entry's text). Tasks don't have tags."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "tag": ["type": "string", "description": "A tag to list entries for. Optional."],
            "from": ["type": "string", "description": "First day, YYYY-MM-DD. Optional."],
            "to": ["type": "string", "description": "Last day, YYYY-MM-DD. Optional."],
            "untagged": ["type": "boolean", "description": "List entries with no tags instead. Optional."],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        var list = await entries()
        guard !list.isEmpty else { return "No journal or topic entries Smith may look at (their journal sharing may be off)." }
        if let fromDay = validDay(input["from"]?.string) { list = list.filter { $0.day >= fromDay } }
        if let toDay = validDay(input["to"]?.string) { list = list.filter { $0.day <= toDay } }
        func line(_ entry: TaggedEntry) -> String {
            "- \(Day.short(entry.day)) (\(entry.day)), \(entry.topic), id \(entry.id)" + (entry.tags.isEmpty ? ", no tags" : ", tags: \(entry.tags.joined(separator: ", "))")
        }
        if input["untagged"]?.bool == true {
            let untagged = list.filter(\.tags.isEmpty)
            return untagged.isEmpty ? "Every entry in that range has a tag." : untagged.prefix(25).map(line).joined(separator: "\n")
        }
        if let tag = input["tag"]?.string, !tag.trimmingCharacters(in: .whitespaces).isEmpty {
            let hits = list.filter { entry in entry.tags.contains { EntryTags.same($0, tag) } }
            return hits.isEmpty ? "No entries are tagged \"\(tag)\"." : "\(hits.count) tagged \"\(tag)\" (newest first):\n" + hits.prefix(25).map(line).joined(separator: "\n")
        }
        let used = TaggedEntry.inUse(list)
        let recent = list.prefix(10).map(line).joined(separator: "\n")
        return (used.isEmpty ? "No tags in use yet." : "Tags in use: " + used.map { "\($0.tag) (\($0.count))" }.joined(separator: ", "))
            + "\n\nMost recent entries:\n" + recent
    }
}

public struct TagEntryTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "tag_entry" }
    public var description: String {
        "Add or remove tags on one of their journal or topic entries in Chronicles. Find the entry's id with find_tags first."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "entry_id": ["type": "string", "description": "The entry's id from find_tags"],
            "add": ["type": "array", "items": ["type": "string"], "description": "Tags to add (at most 40 characters each)"],
            "remove": ["type": "array", "items": ["type": "string"], "description": "Tags to take off"],
            "explicit": explicitProperty,
        ], "required": ["entry_id", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let key = input["entry_id"]?.string ?? input["entry_id"]?.int.map(String.init) ?? ""
        // Only an entry Smith may see (sharing on, not a "never mention" topic)
        guard let entry = await context.taggedEntries().first(where: { $0.id == key }), let id = Int(key) else {
            return "No entry with that id that Smith may change. Use find_tags to find it."
        }
        let add = (input["add"]?.array ?? []).compactMap(\.string).map(EntryTags.clean).filter { !$0.isEmpty }
        let remove = (input["remove"]?.array ?? []).compactMap(\.string)
        guard !add.isEmpty || !remove.isEmpty else { return "Which tags to add or remove?" }
        var said: [String] = []
        if !add.isEmpty { said.append("add \(add.map { "\"\($0)\"" }.joined(separator: ", "))") }
        if !remove.isEmpty { said.append("remove \(remove.map { "\"\($0)\"" }.joined(separator: ", "))") }
        let label = "\(entry.topic) entry from \(Day.short(entry.day))"
        guard input["explicit"]?.bool == true else { return askFirst("\(said.joined(separator: " and ")) on the \(label)") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        var after: [String] = []
        let before = try await writer.updateEntry(id: id) { _, metadata in
            // Kept from AI since Smith last looked: leave it alone
            guard metadata["_aiHidden"]?.bool != true else { throw ChroniclesError.notFound("hidden") }
            var customFields = metadata["_customFields"]?.object ?? [:]
            var tags = EntryTags.of(metadata["_customFields"])
            for tagToRemove in remove { tags = EntryTags.removing(tagToRemove, from: tags) }
            for tagToAdd in add { tags = EntryTags.adding(tagToAdd, to: tags) }
            after = tags
            customFields["tags"] = .array(tags.map { .string($0) })
            metadata["_customFields"] = .object(customFields)
        }
        let writeResult = WriteResult(summary: "The \(label) is now tagged: \(after.isEmpty ? "no tags" : after.joined(separator: ", ")).",
                            undo: .restoreFields(id: id, fields: ["tags": before.metadata["_customFields"]?["tags"]]))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}
