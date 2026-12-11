import SwiftUI
import SmithCore

/// Which task to show in the task sheet.
struct OpenedTask: Identifiable, Equatable {
    let id: String
}

/// A task from Chronicles, opened: its words, whether it's done, when it's planned, its deadline,
/// priority and type to change, and its goal, checklist and what's in its way to read.
/// Saved through the same edit the assistant uses, so a change is checked and can be undone.
struct TaskDetailSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let taskID: String

    @State private var title = ""
    @State private var hasDay = false
    @State private var day = Date()
    @State private var hasTime = false
    @State private var time = Date()
    @State private var hasDeadline = false
    @State private var deadline = Date()
    @State private var priority = "none"
    @State private var taskType = ""
    @State private var isSaving = false
    @State private var problem: String?
    @State private var loadedTask: PlanTask?

    private static let priorities = [("none", "None"), ("low", "Low"), ("medium", "Medium"), ("high", "High"), ("urgent", "Urgent")]

    private var task: PlanTask? { app.store.snapshot?.tasks.first { $0.id == taskID } }

    var body: some View {
        ZStack {
            ScreenBackground()
            if let task {
                ScrollView { form(task) }.scrollIndicators(.hidden)
            } else {
                SmithText("This task isn't in Chronicles any more.", .detail).padding(Theme.Space.extraLarge)
            }
        }
        .foregroundStyle(Theme.text).preferredColorScheme(.dark)
        .onAppear { if let task { fill(from: task) } }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #else
        .presentationDetents([.large])
        #endif
    }

    private func form(_ task: PlanTask) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.tap).font(Theme.openSans(16)).foregroundStyle(Theme.soft)
                Spacer()
                SmithText("Task", .sectionTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { save(task) } label: {
                    if isSaving { ProgressView().controlSize(.small) } else { Text("Save").font(Theme.openSans(16, .medium)) }
                }
                .buttonStyle(.tap).foregroundStyle(canSave(task) ? Theme.planAccent : Theme.faint).disabled(!canSave(task))
            }
            TextField("", text: $title, prompt: Text("What needs doing?").foregroundStyle(Theme.dim), axis: .vertical)
                .textFieldStyle(.plain).font(Theme.workSans(22, .light)).focusEffectDisabled()
                .fieldSurface()
            CheckRow(title: app.ticker.isDone(task) ? "Done" : "Not done yet", isDone: app.ticker.isDone(task), isEnabled: app.ticker.canTick) {
                app.ticker.setTask(task, done: !app.ticker.isDone(task))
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
            LabeledField(label: "Deadline") {
                VStack(alignment: .leading, spacing: Theme.Space.medium) {
                    Toggle(isOn: $hasDeadline.animation()) { SmithText("A deadline", .body) }.toggleStyle(.trailingSwitch)
                    if hasDeadline { DatePicker("Deadline", selection: $deadline, displayedComponents: .date).labelsHidden().datePickerStyle(.compact) }
                }
            }
            LabeledField(label: "Priority") {
                SegmentedChoice(choices: Self.priorities.map(\.0), selection: $priority) { value in Self.priorities.first { $0.0 == value }?.1 ?? value }
            }
            if let types = app.store.snapshot?.taskTypes, !types.isEmpty {
                LabeledField(label: "Type") {
                    Picker("Type", selection: $taskType) {
                        Text("None").tag("")
                        ForEach(types, id: \.self) { type in Text(type).tag(type) }
                    }
                    .labelsHidden().tint(Theme.planAccent)
                }
            }
            details(task)
            if !app.chronicles.isUnlocked { SmithText("Unlock Smith to change tasks in Chronicles.", .detail, color: Theme.amber) }
            if let problem { SmithText(problem, .detail, color: Theme.rose) }
        }
        .padding(Theme.Space.extraLarge)
        .frame(maxWidth: Theme.contentColumn).frame(maxWidth: .infinity)
    }

    /// What can be read but not changed here: its goal, its checklist and what's in its way.
    @ViewBuilder private func details(_ task: PlanTask) -> some View {
        let goal = task.goalID.flatMap { goalID in app.store.snapshot?.goals.first { $0.id == goalID }?.title }
        let blockers = task.blockers.map { blocker in
            blocker.taskID.flatMap { blockingID in app.store.snapshot?.tasks.first { $0.id == blockingID }?.title } ?? blocker.note ?? "Something"
        }
        if goal != nil || task.openChecklistItems > 0 || !blockers.isEmpty {
            LabeledField(label: "Details") {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    if let goal { ValueRow(title: "Goal", detail: goal) { EmptyView() } }
                    if task.openChecklistItems > 0 {
                        ValueRow(title: "Checklist", detail: "\(task.openChecklistItems) item\(task.openChecklistItems == 1 ? "" : "s") left") { EmptyView() }
                    }
                    ForEach(Array(blockers.enumerated()), id: \.offset) { _, blocker in ValueRow(title: "Blocked by", detail: blocker) { EmptyView() } }
                }
            }
        }
    }

    // MARK: reading and saving

    private func fill(from task: PlanTask) {
        loadedTask = task
        title = task.title
        if let plannedDay = task.scheduledDate.flatMap(Self.date) { hasDay = true; day = plannedDay }
        if let plannedTime = task.scheduledTime.flatMap(Self.clockDate) { hasTime = true; time = plannedTime }
        if let due = task.deadline.flatMap({ Self.date(String($0.prefix(10))) }) { hasDeadline = true; deadline = due }
        priority = Self.priorities.contains { $0.0 == task.priority } ? task.priority : "none"
        taskType = task.taskType ?? ""
    }

    /// Only what changed, in the edit's words ("none" clears).
    private func changes(_ task: PlanTask) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [:]
        let newTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !newTitle.isEmpty, newTitle != task.title { fields["title"] = .string(newTitle) }
        let newDay = hasDay ? Day.key(for: day) : nil
        if newDay != task.scheduledDate.map({ String($0.prefix(10)) }) { fields["date"] = .string(newDay ?? "none") }
        let newTime = hasDay && hasTime ? DayPlan.nowText(time) : nil
        if newTime != task.scheduledTime.map({ String($0.prefix(5)) }) {
            fields["time"] = .string(newTime ?? "none")
            if newTime != nil, fields["date"] == nil, let newDay { fields["date"] = .string(newDay) }
        }
        let newDeadline = hasDeadline ? Day.key(for: deadline) : nil
        if newDeadline != task.deadline.map({ String($0.prefix(10)) }) { fields["deadline"] = .string(newDeadline ?? "none") }
        if priority != task.priority { fields["priority"] = .string(priority) }
        if taskType != (task.taskType ?? "") { fields["type"] = .string(taskType.isEmpty ? "none" : taskType) }
        return fields
    }

    private func canSave(_ task: PlanTask) -> Bool {
        app.chronicles.isUnlocked && !isSaving && !title.trimmingCharacters(in: .whitespaces).isEmpty && !changes(task).isEmpty
    }

    private func save(_ task: PlanTask) {
        guard canSave(task) else { return }
        isSaving = true; problem = nil
        let fields = changes(task)
        Task {
            let failure = await app.chronicles.editTask(task.id, fields: fields)
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }

    private static func date(_ day: String) -> Date? {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"; formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.date(from: day)
    }

    private static func clockDate(_ time: String) -> Date? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }
}
