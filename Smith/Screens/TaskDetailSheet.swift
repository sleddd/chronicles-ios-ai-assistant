import SwiftUI
import SmithCore

/// Which task to show in the task sheet.
struct OpenedTask: Identifiable, Equatable {
    let id: String
}

/// A task from Chronicles, opened (or a new one): its words, status, when it's planned, its
/// deadline, priority, type, goal and milestone, how long it should take, and its notes, all to
/// change; its checklist and what's in its way to read. Saved as Chronicles' task editor saves:
/// only what changed, on a fresh read, its deadline moving with its day.
struct TaskDetailSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let taskID: String?
    var preset = TaskPreset()

    @State private var title = ""
    @State private var status = PlanTask.Status.todo
    @State private var hasDay = false
    @State private var day = Date()
    @State private var hasTime = false
    @State private var time = Date()
    @State private var hasDeadline = false
    @State private var deadline = Date()
    @State private var priority = "none"
    @State private var taskType = ""
    @State private var goalID = ""
    @State private var milestoneID = ""
    @State private var estimate = 0
    @State private var notes = ""
    @State private var notesLoaded = false
    @State private var original: [String: JSONValue] = [:]
    @State private var isSaving = false
    @State private var problem: String?

    init(taskID: String?, preset: TaskPreset = TaskPreset()) {
        self.taskID = taskID
        self.preset = preset
    }

    private static let priorities = [("none", "None"), ("low", "Low"), ("medium", "Medium"), ("high", "High"), ("urgent", "Urgent")]
    /// How long it should take, in minutes (0: no estimate).
    private static let estimates = [0, 15, 30, 45, 60, 90, 120, 180, 240, 480]

    private var task: PlanTask? { taskID.flatMap { taskID in app.store.snapshot?.tasks.first { $0.id == taskID } } }
    private var isNew: Bool { taskID == nil }
    private var goals: [Goal] { app.store.snapshot?.goals ?? [] }
    /// The milestones to choose from: the chosen goal's, or every one when no goal is chosen.
    private var milestoneChoices: [Milestone] {
        let all = app.store.snapshot?.milestones ?? []
        return goalID.isEmpty ? all : all.filter { $0.goalID == goalID || $0.id == milestoneID }
    }

    var body: some View {
        if !isNew && task == nil {
            PlanSheet(title: "Task", canSave: false, isSaving: false, onSave: {}) {
                SmithText("This task isn't in Chronicles any more.", .detail)
            }
        } else {
            PlanSheet(title: isNew ? "New task" : "Task", saveLabel: isNew ? "Add" : "Save", canSave: canSave, isSaving: isSaving,
                      note: app.chronicles.isUnlocked ? nil : "Unlock Smith to change tasks in Chronicles.", problem: problem,
                      deleteLabel: isNew ? nil : "Delete task", onDelete: delete, onSave: save) {
                PlanTitleField(text: $title, prompt: "What needs doing?")
                PlanChoiceField(label: "Status", choices: PlanningEdits.taskStatuses.map(\.value), selection: $status) { value in
                    PlanningEdits.taskStatuses.first { $0.value == value }?.label ?? ""
                }
                LabeledField(label: "Planned for") {
                    VStack(alignment: .leading, spacing: Theme.Space.medium) {
                        Toggle(isOn: $hasDay.animation()) { SmithText("A day", .body) }.toggleStyle(.trailingSwitch)
                        if hasDay {
                            DatePicker("Day", selection: $day, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
                            Toggle(isOn: $hasTime.animation()) { SmithText("At a time", .body) }.toggleStyle(.trailingSwitch)
                            if hasTime { DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.compact) }
                        }
                    }
                }
                PlanDateField(label: "Deadline", isSet: $hasDeadline, date: $deadline)
                LabeledField(label: "Priority") {
                    SegmentedChoice(choices: Self.priorities.map(\.0), selection: $priority) { value in Self.priorities.first { $0.0 == value }?.1 ?? value }
                }
                PlanChoiceField(label: "Estimate", choices: estimateChoices, selection: $estimate) { minutes in
                    minutes == 0 ? "None" : Planning.estimateLabel(minutes)
                }
                PlanChoiceField(label: "Goal", choices: [""] + goals.map(\.id), selection: $goalID) { goalID in
                    goalID.isEmpty ? "No goal" : goals.first { $0.id == goalID }?.title ?? "A goal no longer there"
                }
                .onChange(of: goalID) {
                    // A milestone of another goal no longer fits
                    if !milestoneID.isEmpty, let milestone = app.store.snapshot?.milestones.first(where: { $0.id == milestoneID }),
                       !goalID.isEmpty, milestone.goalID != goalID { milestoneID = "" }
                }
                PlanChoiceField(label: "Milestone", choices: [""] + milestoneChoices.map(\.id), selection: $milestoneID) { milestoneID in
                    milestoneID.isEmpty ? "No milestone" : app.store.snapshot?.milestones.first { $0.id == milestoneID }?.title ?? "A milestone no longer there"
                }
                .onChange(of: milestoneID) {
                    // A milestone brings its goal
                    if let goal = app.store.snapshot?.milestones.first(where: { $0.id == milestoneID })?.goalID { goalID = goal }
                }
                if let types = app.store.snapshot?.taskTypes, !types.isEmpty {
                    PlanChoiceField(label: "Type", choices: [""] + types, selection: $taskType) { $0.isEmpty ? "None" : $0 }
                }
                PlanNotesField(text: $notes, isLoaded: notesLoaded)
                if let task { details(task) }
            }
            .task { await fill() }
        }
    }

    private var estimateChoices: [Int] { Self.estimates.contains(estimate) ? Self.estimates : (Self.estimates + [estimate]).sorted() }

    /// What can be read but not changed here: its checklist and what's in its way.
    @ViewBuilder private func details(_ task: PlanTask) -> some View {
        let blockers = task.blockers.map { blocker in
            blocker.taskID.flatMap { blockingID in app.store.snapshot?.tasks.first { $0.id == blockingID }?.title } ?? blocker.note ?? "Something"
        }
        if task.openChecklistItems > 0 || !blockers.isEmpty {
            LabeledField(label: "Details") {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    if task.openChecklistItems > 0 {
                        ValueRow(title: "Checklist", detail: "\(task.openChecklistItems) item\(task.openChecklistItems == 1 ? "" : "s") left") { EmptyView() }
                    }
                    ForEach(Array(blockers.enumerated()), id: \.offset) { _, blocker in ValueRow(title: "Blocked by", detail: blocker) { EmptyView() } }
                }
            }
        }
    }

    // MARK: reading and saving

    /// The form as Chronicles' task fields.
    private var fields: [String: JSONValue] {
        var form: [String: JSONValue] = [
            "taskDescription": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "scheduledDate": .string(hasDay ? PlanDates.day(day) : ""),
            "scheduledTime": .string(hasDay && hasTime ? PlanDates.time(time) : ""),
            "deadline": .string(hasDeadline ? PlanDates.day(deadline) : ""),
            "priority": .string(priority), "taskType": .string(taskType),
            "parentGoalId": PlanningEdits.link(goalID.isEmpty ? nil : goalID),
            "parentMilestoneId": PlanningEdits.link(milestoneID.isEmpty ? nil : milestoneID),
            "estimatedMinutes": estimate > 0 ? .number(Double(estimate)) : .null,
        ]
        form.merge(PlanningEdits.taskStatusFields(status)) { _, new in new }
        if notesLoaded { form["notes"] = .string(notes.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return form
    }

    private func fill() async {
        guard original.isEmpty else { return }
        if let task {
            title = task.title
            status = app.ticker.isDone(task) ? .done : task.status
            if let plannedDay = PlanDates.date(task.scheduledDate) { hasDay = true; day = plannedDay }
            if let plannedTime = PlanDates.clock(task.scheduledTime) { hasTime = true; time = plannedTime }
            if let due = PlanDates.date(task.deadline) { hasDeadline = true; deadline = due }
            priority = Self.priorities.contains { $0.0 == task.priority } ? task.priority : "none"
            taskType = task.taskType ?? ""
            milestoneID = task.milestoneID ?? ""
            // Its goal, else its milestone's (what the milestone menu would bring), so opening it isn't a change
            goalID = task.goalID ?? app.store.snapshot?.milestones.first { $0.id == task.milestoneID }?.goalID ?? ""
            estimate = task.estimatedMinutes ?? 0
            original = fields
            // What's saved as the status is what Chronicles has, not a tick still on its way
            original.merge(PlanningEdits.taskStatusFields(task.status)) { _, stored in stored }
            if let stored = await app.chronicles.planEntryFields(task.id) {
                notes = stored["notes"]?.string ?? ""
                notesLoaded = true
                original["notes"] = .string(notes.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } else {
            if let presetDay = PlanDates.date(preset.day) { hasDay = true; day = presetDay }
            if let presetTime = PlanDates.clock(preset.time) { hasTime = true; time = presetTime }
            goalID = preset.goalID ?? ""
            milestoneID = preset.milestoneID ?? ""
            if milestoneID.isEmpty == false, goalID.isEmpty,
               let goal = app.store.snapshot?.milestones.first(where: { $0.id == milestoneID })?.goalID { goalID = goal }
            notesLoaded = true
            original = ["new": true]
        }
    }

    /// Only what changed. A status is four fields, and a planned time goes with its day.
    private var changes: [String: JSONValue] {
        var changed = PlanningEdits.changes(from: original, to: fields)
        let statusKeys = ["isCompleted", "isInProgress", "isInReview", "isBacklog"]
        if statusKeys.contains(where: { changed[$0] != nil }) { changed.merge(PlanningEdits.taskStatusFields(status)) { _, new in new } }
        if changed["scheduledTime"] != nil, let plannedTime = fields["scheduledTime"]?.string, !plannedTime.isEmpty {
            changed["scheduledDate"] = fields["scheduledDate"]
        }
        return changed
    }

    private var canSave: Bool {
        app.chronicles.isUnlocked && !isSaving && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (isNew || !changes.isEmpty)
    }

    private func save() {
        guard canSave else { return }
        isSaving = true; problem = nil
        Task {
            let failure: String?
            if let task {
                failure = await app.chronicles.editPlanEntry(task.id, kind: .task, fields: changes)
            } else {
                let (name, chosenStatus, plannedDay, plannedTime, dueDay, chosenPriority) = (
                    title, status, hasDay ? PlanDates.day(day) : nil, hasDay && hasTime ? PlanDates.time(time) : nil,
                    hasDeadline ? PlanDates.day(deadline) : nil, priority)
                let (goal, milestone, minutes, type, words) = (goalID.isEmpty ? nil : goalID, milestoneID.isEmpty ? nil : milestoneID,
                                                              estimate > 0 ? estimate : nil, taskType.isEmpty ? nil : taskType, notes)
                failure = await app.chronicles.addPlanEntry(.task) { topic in
                    PlanningEdits.newTask(title: name, status: chosenStatus, date: plannedDay, time: plannedTime, deadline: dueDay,
                                          priority: chosenPriority, goalID: goal, milestoneID: milestone, estimatedMinutes: minutes,
                                          taskType: type, notes: words, topicID: topic)
                }
            }
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }

    private func delete() {
        guard let task else { return }
        isSaving = true; problem = nil
        Task {
            let failure = await app.chronicles.deletePlanEntry(task.id)
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}
