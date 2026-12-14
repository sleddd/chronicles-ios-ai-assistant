import Foundation

// Changing their plan from Planning, the way Chronicles' own forms change it: a goal's and a
// milestone's fields (client/src/types/fields.ts, types/goals.ts), new ones in the shape its
// editor saves, a bar on the roadmap moved or stretched, and the vision and areas (the sealed
// `goalCategories` setting, utils/goalCategories.ts). Pure; ChroniclesWriter saves the results.

public enum PlanningEdits {
    /// A goal's statuses as Chronicles names them (Achieved = completed).
    public static let goalStatuses: [(value: String, label: String)] = [
        ("new", "New"), ("planned", "Planned"), ("in_progress", "In progress"), ("paused", "Paused"), ("completed", "Achieved"),
    ]
    /// A milestone's, as its form offers them (a board-only "planned" shows as Not started).
    public static let milestoneStatuses: [(value: String, label: String)] = [
        ("not_started", "Not started"), ("in_progress", "In progress"), ("completed", "Done"),
    ]
    /// A task's, as its status menu offers them.
    public static let taskStatuses: [(value: PlanTask.Status, label: String)] = [
        (.todo, "To do"), (.inProgress, "In progress"), (.done, "Done"), (.backlog, "Idea"),
    ]

    /// The longest title Chronicles keeps for one.
    public static let titleLimit = 200
    /// The longest notes saved from here.
    public static let notesLimit = 4000

    /// A milestone's status as its form shows it: done wins, then in progress, else not started.
    public static func milestoneStatus(_ stored: String) -> String {
        stored == "completed" ? "completed" : stored == "in_progress" ? "in_progress" : "not_started"
    }

    /// The fields a milestone's status is stored in (types/goals.ts milestoneFieldsForStatus).
    public static func milestoneStatusFields(_ status: String) -> [String: JSONValue] {
        switch status {
        case "completed": ["milestoneStatus": "completed", "isCompleted": true]
        case "in_progress": ["milestoneStatus": "in_progress", "isCompleted": false]
        default: ["milestoneStatus": "not_started", "isCompleted": false]
        }
    }

    /// The fields a task's status is stored in (Chronicles' taskFieldsForStatus).
    public static func taskStatusFields(_ status: PlanTask.Status) -> [String: JSONValue] {
        [
            "isCompleted": .bool(status == .done), "isInProgress": .bool(status == .inProgress),
            "isInReview": false, "isBacklog": .bool(status == .backlog),
        ]
    }

    /// An id as Chronicles stores a link to another entry (a number), or null for none.
    public static func link(_ entryID: String?) -> JSONValue {
        entryID.flatMap(Int.init).map { .number(Double($0)) } ?? .null
    }

    /// A day as stored: the day, or "" for none.
    public static func dayField(_ day: String?) -> JSONValue { .string(day.flatMap { Day.isReal($0) ? $0 : nil } ?? "") }

    static func clean(_ text: String, limit: Int) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    // MARK: new ones

    /// A new goal, as Chronicles' goal form saves one.
    public static func newGoal(title: String, area: String?, status: String, longTerm: Bool, startOn: String?, targetDate: String?,
                               notes: String, topicID: Int) -> (content: String, metadata: JSONValue) {
        let name = clean(title, limit: titleLimit)
        let customFields: [String: JSONValue] = [
            "goalObjective": .string(name), "goalType": longTerm ? "long_term" : "short_term",
            "goalStatus": .string(goalStatuses.contains { $0.value == status } ? status : "new"),
            "goalCategory": .string(clean(area ?? "", limit: 40)), "startOn": dayField(startOn), "targetDate": dayField(targetDate),
            "notes": .string(clean(notes, limit: notesLimit)),
        ]
        return (ChroniclesShapes.html(name), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(customFields)])
    }

    /// A new milestone, as Chronicles' milestone form saves one.
    public static func newMilestone(title: String, goalID: String?, status: String, startOn: String?, targetDate: String?,
                                    notes: String, topicID: Int) -> (content: String, metadata: JSONValue) {
        let name = clean(title, limit: titleLimit)
        var customFields: [String: JSONValue] = [
            "milestoneObjective": .string(name), "parentGoalId": link(goalID), "startOn": dayField(startOn),
            "targetDate": dayField(targetDate), "notes": .string(clean(notes, limit: notesLimit)),
        ]
        customFields.merge(milestoneStatusFields(status)) { _, new in new }
        return (ChroniclesShapes.html(name), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(customFields)])
    }

    /// A new task, with everything the Planning form can give it (Chronicles' task shape).
    public static func newTask(title: String, status: PlanTask.Status, date: String?, time: String?, deadline: String?, priority: String,
                               goalID: String?, milestoneID: String?, estimatedMinutes: Int?, taskType: String?, notes: String,
                               topicID: Int) -> (content: String, metadata: JSONValue) {
        let name = clean(title, limit: titleLimit)
        let day = date.flatMap { Day.isReal($0) ? $0 : nil }
        var customFields: [String: JSONValue] = [
            "taskDescription": .string(name), "priority": .string(priority), "deadline": dayField(deadline),
            "parentGoalId": link(goalID), "parentMilestoneId": link(milestoneID), "isAutoMigrating": false,
            "notes": .string(clean(notes, limit: notesLimit)),
        ]
        customFields.merge(taskStatusFields(status)) { _, new in new }
        if let day { customFields["scheduledDate"] = .string(day) }
        // A time needs a day
        if day != nil, let time { customFields["scheduledTime"] = .string(time) }
        if let estimatedMinutes, estimatedMinutes > 0 { customFields["estimatedMinutes"] = .number(Double(estimatedMinutes)) }
        if let taskType, !taskType.isEmpty { customFields["taskType"] = .string(taskType) }
        return (ChroniclesShapes.html(name), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(customFields)])
    }

    // MARK: changing one

    /// A goal's or milestone's fields changed: only the keys given (`titleKey` is its name's
    /// field). A new name becomes its text too when the text was only the old name. Returns the
    /// keys changed.
    @discardableResult
    public static func edit(_ content: inout String, _ metadataFields: inout [String: JSONValue], _ set: [String: JSONValue],
                            titleKey: String) -> Set<String> {
        var customFields = metadataFields["_customFields"]?.object ?? [:]
        var touched = Set<String>()
        for (fieldKey, fieldValue) in set { customFields[fieldKey] = fieldValue; touched.insert(fieldKey) }
        if let title = set[titleKey]?.string {
            let oldText = ExportParser.plainText(fromHTML: content)
            let oldTitle = metadataFields["_customFields"]?[titleKey]?.string ?? ""
            if oldText.isEmpty || oldText == oldTitle { content = ChroniclesShapes.html(title) }
        }
        metadataFields["_customFields"] = .object(customFields)
        return touched
    }

    /// The fields that changed between a goal or milestone as it was read and as the form has it.
    public static func changes(from before: [String: JSONValue], to after: [String: JSONValue]) -> [String: JSONValue] {
        after.filter { key, value in before[key] != value }
    }

    // MARK: the roadmap

    /// What a bar is dragged by: the whole bar, or one of its ends.
    public enum BarDrag: Sendable { case move, start, end }

    /// A bar dragged `days` days: its new start and target date. Moving shifts both (a bar with no
    /// target keeps none); an end stretches only that end, never past the other. The start is
    /// always written out, since one that was only the day it was made would otherwise not move.
    /// nil: nothing changes.
    public static func dragged(startOn: String?, targetDate: String?, createdDay: String?, today: String,
                               by days: Int, _ drag: BarDrag) -> (startOn: String, targetDate: String?)? {
        guard days != 0 else { return nil }
        let bar = Planning.barDates(startOn: startOn, targetDate: targetDate, createdDay: createdDay, today: today)
        let target = targetDate.flatMap { Day.isReal($0) ? $0 : nil }
        switch drag {
        case .move:
            return (Day.addDays(bar.start, days), target.map { Day.addDays($0, days) })
        case .start:
            let newStart = Day.addDays(bar.start, days)
            if let target, newStart > target { return (target, target) }
            return (newStart, target)
        case .end:
            // An open bar's end is where it is drawn to; dragging it gives it a target date
            let from = target ?? bar.end ?? bar.start
            let newEnd = max(bar.start, Day.addDays(from, days))
            return newEnd == target ? nil : (bar.start, newEnd)
        }
    }

    // MARK: the vision and areas

    /// An area's name as the setting keys it: spaces trimmed and joined, lower case.
    public static func areaKey(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// The longest vision Chronicles keeps: the overall one, and an area's.
    public static let visionLimit = 1200
    public static let areaVisionLimit = 600
    /// The longest area name.
    public static let areaNameLimit = 40

    /// The setting with the overall vision set ("" takes it away).
    public static func withVision(_ config: JSONValue, _ text: String) -> JSONValue {
        var fields = config.object ?? [:]
        let vision = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(visionLimit))
        fields["vision"] = vision.isEmpty ? nil : .string(vision)
        return .object(fields)
    }

    /// The setting with one area's vision, photo or place on the Vision page changed (nil: left as
    /// it is). Everything else on the area (their own photo, kept sealed) stays.
    public static func withArea(_ config: JSONValue, _ name: String, vision: String? = nil, photo: String? = nil, shown: Bool? = nil) -> JSONValue {
        var fields = config.object ?? [:]
        var areas = fields["areas"]?.object ?? [:]
        let key = areaKey(name)
        var area = areas[key]?.object ?? [:]
        if let vision { area["vision"] = .string(String(vision.trimmingCharacters(in: .whitespacesAndNewlines).prefix(areaVisionLimit))) }
        if let photo { area["photo"] = .string(String(photo.prefix(80))) }
        if let shown { area["shown"] = shown ? true : nil }
        areas[key] = .object(area)
        fields["areas"] = .object(areas)
        return .object(fields)
    }

    /// The setting with the areas in this order.
    public static func withAreaOrder(_ config: JSONValue, _ names: [String]) -> JSONValue {
        var fields = config.object ?? [:]
        fields["areaOrder"] = .array(names.map { .string(areaKey($0)) })
        return .object(fields)
    }

    /// The setting with an area made on the Vision page (addGoalCategory, then shown): a built-in
    /// one that was hidden comes back; a new name is added to their own. nil: no name.
    public static func addingArea(_ config: JSONValue, _ name: String) -> JSONValue? {
        let areaName = String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(areaNameLimit))
        guard !areaName.isEmpty else { return nil }
        var fields = config.object ?? [:]
        let key = areaKey(areaName)
        let hidden = (fields["hidden"]?.array ?? []).filter { areaKey($0.string ?? "") != key }
        var added = fields["added"]?.array ?? []
        let isBuiltIn = builtInAreas.contains { areaKey($0) == key }
        if !isBuiltIn, !added.contains(where: { areaKey($0.string ?? "") == key }) { added.append(.string(areaName)) }
        fields["hidden"] = .array(hidden)
        fields["added"] = .array(added)
        return withArea(.object(fields), areaName, shown: true)
    }

    /// The areas Chronicles starts everyone with.
    public static let builtInAreas = ["Health", "Career", "Finances", "Relationships", "Growth", "Home"]
}
