import SwiftUI
import SmithCore

// A goal and a milestone, opened to change or made new: the same fields as Chronicles' forms.
// Each form compares what it shows with what it read, and saves only the fields that changed,
// on a fresh read of the entry (so a change made meanwhile in Chronicles isn't undone).

/// A goal: its name, status, short or long term, area, start, deadline and notes.
struct GoalEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let goalID: String?
    let area: String?

    @State private var title = ""
    @State private var status = "new"
    @State private var longTerm = false
    @State private var areaName = ""
    @State private var hasStart = false
    @State private var start = Date()
    @State private var hasDeadline = false
    @State private var deadline = Date()
    @State private var notes = ""
    @State private var notesLoaded = false
    @State private var original: [String: JSONValue] = [:]
    @State private var isSaving = false
    @State private var problem: String?

    private var goal: Goal? { goalID.flatMap { goalID in app.store.snapshot?.goals.first { $0.id == goalID } } }
    private var isNew: Bool { goalID == nil }

    /// The areas to choose from: theirs in order, any a goal names, and the one it's in now.
    private var areaChoices: [String] {
        guard let snapshot = app.store.snapshot else { return [""] }
        var names = snapshot.vision.areas.map(\.name)
        for name in snapshot.goals.compactMap(\.category) + [areaName] where !name.isEmpty {
            if !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { names.append(name) }
        }
        return [""] + names
    }

    var body: some View {
        if !isNew && goal == nil {
            PlanSheet(title: "Goal", canSave: false, isSaving: false, onSave: {}) {
                SmithText("This goal isn't in Chronicles any more.", .detail)
            }
        } else {
            PlanSheet(title: isNew ? "New goal" : "Goal", saveLabel: isNew ? "Add" : "Save", canSave: canSave, isSaving: isSaving,
                      note: app.chronicles.isUnlocked ? nil : "Unlock Smith to change your goals in Chronicles.", problem: problem,
                      deleteLabel: isNew ? nil : "Delete goal", onDelete: delete, onSave: save) {
                PlanTitleField(text: $title, prompt: "What do you want to achieve?")
                PlanChoiceField(label: "Status", choices: PlanningEdits.goalStatuses.map(\.value), selection: $status) { value in
                    PlanningEdits.goalStatuses.first { $0.value == value }?.label ?? value
                }
                LabeledField(label: "Kind") {
                    SegmentedChoice(choices: [false, true], selection: $longTerm) { $0 ? "Long term" : "Short term" }
                }
                PlanChoiceField(label: "Area", choices: areaChoices, selection: $areaName) { $0.isEmpty ? "No area" : $0 }
                PlanDateField(label: "Starts", isSet: $hasStart, date: $start)
                PlanDateField(label: "Deadline", isSet: $hasDeadline, date: $deadline)
                PlanNotesField(text: $notes, isLoaded: notesLoaded)
                if let goal { milestoneList(goal) }
            }
            .task { await fill() }
        }
    }

    /// Its milestones, each opening to change, and one to add.
    private func milestoneList(_ goal: Goal) -> some View {
        let milestones = app.store.snapshot?.milestones.filter { $0.goalID == goal.id } ?? []
        return LabeledField(label: "Milestones") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(milestones) { milestone in
                    Button { app.openPlanItem = .milestone(id: milestone.id, goalID: goal.id) } label: {
                        HStack(spacing: 8) {
                            MilestoneMark(isDone: milestone.status == "completed")
                            Text(verbatim: milestone.title).font(Theme.openSans(15)).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.soft)
                        }
                        .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button { app.openPlanItem = .milestone(id: nil, goalID: goal.id) } label: {
                    Label("Add a milestone", systemImage: "plus").font(Theme.openSans(15, .medium)).foregroundStyle(Theme.planAccent)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.tap)
            }
        }
    }

    // MARK: reading and saving

    /// The form as Chronicles' fields.
    private var fields: [String: JSONValue] {
        var form: [String: JSONValue] = [
            "goalObjective": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "goalStatus": .string(status), "goalType": longTerm ? "long_term" : "short_term",
            "goalCategory": .string(areaName),
            "startOn": .string(hasStart ? PlanDates.day(start) : ""), "targetDate": .string(hasDeadline ? PlanDates.day(deadline) : ""),
        ]
        if notesLoaded { form["notes"] = .string(notes.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return form
    }

    private func fill() async {
        guard original.isEmpty else { return }
        if let goal {
            title = goal.title
            status = PlanningEdits.goalStatuses.contains { $0.value == goal.status } ? goal.status : "new"
            longTerm = goal.longTerm
            areaName = goal.category ?? ""
            if let day = PlanDates.date(goal.startOn) { hasStart = true; start = day }
            if let day = PlanDates.date(goal.targetDate) { hasDeadline = true; deadline = day }
            original = fields
            // Its notes are only in Chronicles: read fresh
            if let stored = await app.chronicles.planEntryFields(goal.id) {
                notes = stored["notes"]?.string ?? ""
                notesLoaded = true
                original["notes"] = .string(notes.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } else {
            areaName = area ?? ""
            notesLoaded = true
            original = ["new": true]
        }
    }

    private var changes: [String: JSONValue] { PlanningEdits.changes(from: original, to: fields) }

    private var canSave: Bool {
        app.chronicles.isUnlocked && !isSaving && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (isNew || !changes.isEmpty)
    }

    private func save() {
        guard canSave else { return }
        isSaving = true; problem = nil
        Task {
            let failure: String?
            if let goal {
                failure = await app.chronicles.editPlanEntry(goal.id, kind: .goal, fields: changes)
            } else {
                let (name, kind, area, startDay, deadlineDay, words) = (title, longTerm, areaName, hasStart ? PlanDates.day(start) : nil,
                                                                        hasDeadline ? PlanDates.day(deadline) : nil, notes)
                let chosenStatus = status
                failure = await app.chronicles.addPlanEntry(.goal) { topic in
                    PlanningEdits.newGoal(title: name, area: area, status: chosenStatus, longTerm: kind, startOn: startDay,
                                          targetDate: deadlineDay, notes: words, topicID: topic)
                }
            }
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }

    private func delete() {
        guard let goal else { return }
        isSaving = true; problem = nil
        Task {
            let failure = await app.chronicles.deletePlanEntry(goal.id)
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}

/// A milestone: its name, status, goal, start, deadline and notes.
struct MilestoneEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let milestoneID: String?
    let goalID: String?

    @State private var title = ""
    @State private var status = "not_started"
    @State private var chosenGoal = ""
    @State private var hasStart = false
    @State private var start = Date()
    @State private var hasDeadline = false
    @State private var deadline = Date()
    @State private var notes = ""
    @State private var notesLoaded = false
    @State private var original: [String: JSONValue] = [:]
    @State private var isSaving = false
    @State private var problem: String?

    private var milestone: Milestone? { milestoneID.flatMap { milestoneID in app.store.snapshot?.milestones.first { $0.id == milestoneID } } }
    private var isNew: Bool { milestoneID == nil }
    private var goals: [Goal] { app.store.snapshot?.goals ?? [] }

    var body: some View {
        if !isNew && milestone == nil {
            PlanSheet(title: "Milestone", canSave: false, isSaving: false, onSave: {}) {
                SmithText("This milestone isn't in Chronicles any more.", .detail)
            }
        } else {
            PlanSheet(title: isNew ? "New milestone" : "Milestone", saveLabel: isNew ? "Add" : "Save", canSave: canSave, isSaving: isSaving,
                      note: app.chronicles.isUnlocked ? nil : "Unlock Smith to change your milestones in Chronicles.", problem: problem,
                      deleteLabel: isNew ? nil : "Delete milestone", onDelete: delete, onSave: save) {
                PlanTitleField(text: $title, prompt: "What marks the way?")
                LabeledField(label: "Status") {
                    SegmentedChoice(choices: PlanningEdits.milestoneStatuses.map(\.value), selection: $status) { value in
                        PlanningEdits.milestoneStatuses.first { $0.value == value }?.label ?? value
                    }
                }
                PlanChoiceField(label: "Goal", choices: [""] + goals.map(\.id), selection: $chosenGoal) { goalID in
                    goalID.isEmpty ? "No goal" : goals.first { $0.id == goalID }?.title ?? "A goal no longer there"
                }
                PlanDateField(label: "Starts", isSet: $hasStart, date: $start)
                PlanDateField(label: "Deadline", isSet: $hasDeadline, date: $deadline)
                PlanNotesField(text: $notes, isLoaded: notesLoaded)
                if let milestone { taskList(milestone) }
            }
            .task { await fill() }
        }
    }

    /// Its tasks, each ticking, and one to add (a task opens from Planning's lists: one sheet at a time).
    private func taskList(_ milestone: Milestone) -> some View {
        let tasks = app.store.snapshot?.tasks.filter { $0.milestoneID == milestone.id } ?? []
        return LabeledField(label: "Tasks") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tasks) { task in
                    HStack(spacing: 4) {
                        PlanTaskTick(task: task)
                        Text(verbatim: task.title).font(Theme.openSans(15))
                            .foregroundStyle(app.ticker.isDone(task) ? Theme.soft : Theme.text)
                            .strikethrough(app.ticker.isDone(task), color: Theme.soft)
                        Spacer(minLength: 0)
                    }
                }
                Button { app.openPlanItem = .newTask(TaskPreset(goalID: milestone.goalID, milestoneID: milestone.id)) } label: {
                    Label("Add a task", systemImage: "plus").font(Theme.openSans(15, .medium)).foregroundStyle(Theme.planAccent)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.tap)
            }
        }
    }

    // MARK: reading and saving

    private var fields: [String: JSONValue] {
        var form: [String: JSONValue] = [
            "milestoneObjective": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "parentGoalId": PlanningEdits.link(chosenGoal.isEmpty ? nil : chosenGoal),
            "startOn": .string(hasStart ? PlanDates.day(start) : ""), "targetDate": .string(hasDeadline ? PlanDates.day(deadline) : ""),
        ]
        form.merge(PlanningEdits.milestoneStatusFields(status)) { _, new in new }
        if notesLoaded { form["notes"] = .string(notes.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return form
    }

    private func fill() async {
        guard original.isEmpty else { return }
        if let milestone {
            title = milestone.title
            status = PlanningEdits.milestoneStatus(milestone.status)
            chosenGoal = milestone.goalID ?? ""
            if let day = PlanDates.date(milestone.startOn) { hasStart = true; start = day }
            if let day = PlanDates.date(milestone.targetDate) { hasDeadline = true; deadline = day }
            original = fields
            if let stored = await app.chronicles.planEntryFields(milestone.id) {
                notes = stored["notes"]?.string ?? ""
                notesLoaded = true
                original["notes"] = .string(notes.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } else {
            chosenGoal = goalID ?? ""
            notesLoaded = true
            original = ["new": true]
        }
    }

    private var changes: [String: JSONValue] {
        var changed = PlanningEdits.changes(from: original, to: fields)
        // A status is two fields: both go together
        if changed["milestoneStatus"] != nil || changed["isCompleted"] != nil { changed.merge(PlanningEdits.milestoneStatusFields(status)) { _, new in new } }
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
            if let milestone {
                failure = await app.chronicles.editPlanEntry(milestone.id, kind: .milestone, fields: changes)
            } else {
                let (name, goal, chosenStatus, startDay, deadlineDay, words) = (title, chosenGoal.isEmpty ? nil : chosenGoal, status,
                                                                                hasStart ? PlanDates.day(start) : nil,
                                                                                hasDeadline ? PlanDates.day(deadline) : nil, notes)
                failure = await app.chronicles.addPlanEntry(.milestone) { topic in
                    PlanningEdits.newMilestone(title: name, goalID: goal, status: chosenStatus, startOn: startDay, targetDate: deadlineDay,
                                               notes: words, topicID: topic)
                }
            }
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }

    private func delete() {
        guard let milestone else { return }
        isSaving = true; problem = nil
        Task {
            let failure = await app.chronicles.deletePlanEntry(milestone.id)
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}
