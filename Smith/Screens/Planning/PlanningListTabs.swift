import SwiftUI
import SmithCore

// Planning's three lists, as Chronicles has them: goals grouped by area, each opening to its
// milestones; milestones grouped by goal, each opening to its tasks; and tasks grouped by goal or
// milestone. On a wide screen each is a table; on a phone a row's facts sit under its title.

/// Which of the list's things show.
enum PlanStatusFilter: String, CaseIterable, Hashable {
    case all, open, done
    var title: String { switch self { case .all: "All"; case .open: "Open"; case .done: "Done" } }
    func keeps(isDone: Bool) -> Bool { self == .all || (self == .done) == isDone }
}

// MARK: Goals

struct PlanningGoalsTab: View {
    enum Grouping: String, CaseIterable, Hashable { case area, none
        var title: String { self == .area ? "Area" : "None" }
    }

    @Environment(AppModel.self) private var app
    let board: PlanningBoard
    let isWide: Bool
    @State private var grouping = Grouping.area
    @State private var status = PlanStatusFilter.all
    @State private var openGoals: Set<String> = []
    @State private var folded = FoldedGroups()

    private static let columns = [PlanColumn(label: "Goal", width: nil), PlanColumn(label: "Progress", width: 100), PlanColumn(label: "Start", width: 100),
                                  PlanColumn(label: "Deadline", width: 190), PlanColumn(label: "Tasks", width: 56, alignsEnd: true)]

    var body: some View {
        let goals = board.goals.filter { status.keeps(isDone: board.isDone($0)) }
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            PlanControls(note: note(goals)) {
                PlanMenuPill(label: "Group", choices: Grouping.allCases, selection: $grouping) { $0.title }
                PlanMenuPill(label: "Status", choices: PlanStatusFilter.allCases, selection: $status) { $0.title }
                PlanNewPill(title: "New goal") { app.openPlanItem = .goal(id: nil, area: nil) }
            }
            if goals.isEmpty {
                PlanEmpty(text: board.goals.isEmpty ? "No goals yet. Press New goal to set your first." : "No goals to show.")
            } else {
                VStack(spacing: 0) {
                    if isWide { PlanColumnHeadings(columns: Self.columns) }
                    if grouping == .area {
                        ForEach(board.byArea(goals) { board.area(of: $0) }, id: \.area) { group in
                            let key = group.area
                            PlanGroupHeading(title: group.area.isEmpty ? "No area" : group.area,
                                             aside: "\(group.items.count) \(group.items.count == 1 ? "goal" : "goals")",
                                             isOpen: folded.isOpen(key)) { withAnimation(.easeInOut(duration: 0.2)) { folded.toggle(key) } }
                            if folded.isOpen(key) { ForEach(group.items) { row($0) } }
                        }
                    } else {
                        ForEach(goals) { row($0) }
                    }
                }
            }
        }
    }

    /// "18 goals · 1 due this month".
    private func note(_ goals: [Goal]) -> String {
        let month = board.today.prefix(7)
        let dueThisMonth = goals.filter { !board.isDone($0) && $0.targetDate?.prefix(7) == month }.count
        let count = "\(goals.count) \(goals.count == 1 ? "goal" : "goals")"
        return dueThisMonth > 0 ? "\(count) · \(dueThisMonth) due this month" : count
    }

    @ViewBuilder private func row(_ goal: Goal) -> some View {
        let milestones = board.milestones(of: goal)
        let progress = board.progress(goal)
        let isOpen = openGoals.contains(goal.id)
        let isDone = board.isDone(goal)
        let taskCount = progress.tasksTotal > 0 ? "\(progress.tasksDone) / \(progress.tasksTotal)" : "0"
        PlanRow(title: goal.title, isDone: isDone, isWide: isWide, columns: Self.columns,
                cells: [AnyView(PlanProgressLabel(percent: progress.percent)),
                        AnyView(PlanDayText(day: goal.startOn, today: board.today)),
                        AnyView(PlanDueText(deadline: goal.targetDate, today: board.today, isDone: isDone)),
                        AnyView(Text(verbatim: taskCount).font(Theme.openSans(13)).foregroundStyle(Theme.planText).monospacedDigit())],
                narrowDetail: AnyView(narrowFacts(goal, taskCount: taskCount, isDone: isDone)),
                onOpen: { app.openPlanItem = .goal(id: goal.id, area: nil) }) {
            PlanDisclosure(isOpen: isOpen, title: goal.title) { toggle(goal.id) }
        } narrowTrailing: {
            PlanProgressLabel(percent: progress.percent)
        }
        .contextMenu { goalMenu(goal) }
        if isOpen {
            ForEach(milestones) { milestone in
                let figures = board.figures(milestone)
                let milestoneDone = board.isDone(milestone)
                PlanRow(title: milestone.title, isDone: milestoneDone, indent: 1, isWide: isWide, columns: Self.columns,
                        cells: [AnyView(PlanProgressLabel(percent: figures.percent)),
                                AnyView(PlanDayText(day: milestone.startOn, today: board.today)),
                                AnyView(PlanDueText(deadline: milestone.targetDate, today: board.today, isDone: milestoneDone)),
                                AnyView(Text(verbatim: figures.count).font(Theme.openSans(13)).foregroundStyle(Theme.planText).monospacedDigit())],
                        narrowDetail: milestone.targetDate.map { AnyView(PlanDueText(deadline: $0, today: board.today, isDone: milestoneDone)) },
                        onOpen: { app.openPlanItem = .milestone(id: milestone.id, goalID: goal.id) }) {
                    MilestoneTick(milestone: milestone)
                } narrowTrailing: {
                    PlanProgressLabel(percent: figures.percent)
                }
            }
            PlanAddRow(title: "Add a milestone", indent: 1) { app.openPlanItem = .milestone(id: nil, goalID: goal.id) }
        }
    }

    /// A goal's menu: open it, add to it, or change its status.
    @ViewBuilder private func goalMenu(_ goal: Goal) -> some View {
        Button("Open", systemImage: "pencil") { app.openPlanItem = .goal(id: goal.id, area: nil) }
        Button("Add a milestone", systemImage: "diamond") { app.openPlanItem = .milestone(id: nil, goalID: goal.id) }
        Button("Add a task", systemImage: "checkmark.circle") { app.openPlanItem = .newTask(TaskPreset(goalID: goal.id)) }
        Menu("Status") {
            ForEach(PlanningEdits.goalStatuses, id: \.value) { choice in
                Button { PlanQuickEdit.setGoalStatus(goal, choice.value, app: app) } label: {
                    if goal.status == choice.value { Label(choice.label, systemImage: "checkmark") } else { Text(choice.label) }
                }
            }
        }
    }

    /// Under a goal's title on a phone: its deadline and tasks.
    private func narrowFacts(_ goal: Goal, taskCount: String, isDone: Bool) -> some View {
        HStack(spacing: 6) {
            if goal.targetDate != nil { PlanDueText(deadline: goal.targetDate, today: board.today, isDone: isDone) }
            if taskCount != "0" {
                if goal.targetDate != nil { Text(verbatim: "·").foregroundStyle(Theme.planSecondary) }
                Text(verbatim: "\(taskCount) tasks").foregroundStyle(Theme.planSecondary)
            }
        }
        .font(Theme.openSans(12))
    }

    private func toggle(_ goalID: String) {
        withAnimation(.easeInOut(duration: 0.2)) { if openGoals.contains(goalID) { openGoals.remove(goalID) } else { openGoals.insert(goalID) } }
    }
}

// MARK: Milestones

struct PlanningMilestonesTab: View {
    enum Grouping: String, CaseIterable, Hashable { case goal, area, none
        var title: String { switch self { case .goal: "Goal"; case .area: "Area"; case .none: "None" } }
    }

    @Environment(AppModel.self) private var app
    let board: PlanningBoard
    let isWide: Bool
    @State private var grouping = Grouping.goal
    @State private var status = PlanStatusFilter.all
    @State private var openMilestones: Set<String> = []
    @State private var folded = FoldedGroups()

    private static let columns = [PlanColumn(label: "Milestone", width: nil), PlanColumn(label: "Progress", width: 100), PlanColumn(label: "Start", width: 100),
                                  PlanColumn(label: "Deadline", width: 190), PlanColumn(label: "Tasks", width: 56, alignsEnd: true)]

    var body: some View {
        let milestones = board.milestones.filter { status.keeps(isDone: board.isDone($0)) }
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            PlanControls(note: note(milestones)) {
                PlanMenuPill(label: "Group", choices: Grouping.allCases, selection: $grouping) { $0.title }
                PlanMenuPill(label: "Status", choices: PlanStatusFilter.allCases, selection: $status) { $0.title }
                PlanNewPill(title: "New milestone") { app.openPlanItem = .milestone(id: nil, goalID: nil) }
            }
            if milestones.isEmpty {
                PlanEmpty(text: board.milestones.isEmpty ? "No milestones yet. Press New milestone to mark the way to a goal." : "No milestones to show.")
            } else {
                VStack(spacing: 0) {
                    if isWide { PlanColumnHeadings(columns: Self.columns) }
                    switch grouping {
                    case .goal: goalGroups(milestones)
                    case .area:
                        ForEach(board.byArea(milestones) { board.area(of: $0.goalID.flatMap { board.goalByID[$0] }) }, id: \.area) { group in
                            heading(key: "area:\(group.area)", title: group.area.isEmpty ? "No area" : group.area,
                                    aside: "\(group.items.count) \(group.items.count == 1 ? "milestone" : "milestones")", trailing: nil, items: group.items)
                        }
                    case .none: ForEach(milestones) { row($0, showsGoal: true) }
                    }
                }
            }
        }
    }

    /// Under each goal in the goals' order, those with none (or whose goal was deleted) last.
    @ViewBuilder private func goalGroups(_ milestones: [Milestone]) -> some View {
        let byGoal = Dictionary(grouping: milestones) { milestone in milestone.goalID.flatMap { board.goalByID[$0] == nil ? nil : $0 } ?? "" }
        let order = board.goals.map(\.id).filter { byGoal[$0] != nil } + (byGoal[""] == nil ? [] : [""])
        ForEach(order, id: \.self) { goalID in
            let goal = board.goalByID[goalID]
            let all = goal.map { board.milestones(of: $0) } ?? []
            heading(key: "goal:\(goalID)", title: goal?.title ?? "No goal", aside: goal.flatMap(\.category),
                    trailing: goal == nil || all.isEmpty ? nil : "\(all.filter(board.isDone).count) of \(all.count)", items: byGoal[goalID] ?? [])
        }
    }

    @ViewBuilder private func heading(key: String, title: String, aside: String?, trailing: String?, items: [Milestone]) -> some View {
        PlanGroupHeading(title: title, aside: aside, trailing: trailing, isOpen: folded.isOpen(key)) {
            withAnimation(.easeInOut(duration: 0.2)) { folded.toggle(key) }
        }
        if folded.isOpen(key) { ForEach(items) { row($0, showsGoal: grouping != .goal) } }
    }

    /// "28 milestones · 4 due this month".
    private func note(_ milestones: [Milestone]) -> String {
        let month = board.today.prefix(7)
        let dueThisMonth = milestones.filter { !board.isDone($0) && $0.targetDate?.prefix(7) == month }.count
        let count = "\(milestones.count) \(milestones.count == 1 ? "milestone" : "milestones")"
        return dueThisMonth > 0 ? "\(count) · \(dueThisMonth) due this month" : count
    }

    @ViewBuilder private func row(_ milestone: Milestone, showsGoal: Bool) -> some View {
        let tasks = board.tasks(of: milestone)
        let figures = board.figures(milestone)
        let isOpen = openMilestones.contains(milestone.id)
        let isDone = board.isDone(milestone)
        PlanRow(title: milestone.title, note: showsGoal ? milestone.goalID.flatMap { board.goalByID[$0]?.title } : nil, isDone: isDone,
                isWide: isWide, columns: Self.columns,
                cells: [AnyView(PlanProgressLabel(percent: figures.percent)),
                        AnyView(PlanDayText(day: milestone.startOn, today: board.today)),
                        AnyView(PlanDueText(deadline: milestone.targetDate, today: board.today, isDone: isDone)),
                        AnyView(Text(verbatim: figures.count).font(Theme.openSans(13)).foregroundStyle(Theme.planText).monospacedDigit())],
                narrowDetail: milestone.targetDate.map { AnyView(PlanDueText(deadline: $0, today: board.today, isDone: isDone)) },
                onOpen: { app.openPlanItem = .milestone(id: milestone.id, goalID: nil) }) {
            HStack(spacing: 0) {
                PlanDisclosure(isOpen: isOpen, title: milestone.title) { toggle(milestone.id) }
                MilestoneTick(milestone: milestone)
            }
        } narrowTrailing: {
            PlanProgressLabel(percent: figures.percent)
        }
        .contextMenu {
            Button("Open", systemImage: "pencil") { app.openPlanItem = .milestone(id: milestone.id, goalID: nil) }
            Button("Add a task", systemImage: "checkmark.circle") {
                app.openPlanItem = .newTask(TaskPreset(goalID: milestone.goalID, milestoneID: milestone.id))
            }
        }
        if isOpen {
            ForEach(tasks) { task in
                let taskDone = board.isDone(task)
                PlanRow(title: task.title, isDone: taskDone, indent: 1, isWide: isWide, columns: Self.columns,
                        cells: [AnyView(PlanPriorityText(priority: task.priority)),
                                AnyView(PlanPlannedText(day: task.scheduledDate, today: board.today, isDone: taskDone)),
                                AnyView(PlanDueText(deadline: task.deadline, today: board.today, isDone: taskDone)),
                                AnyView(EmptyView())],
                        narrowDetail: AnyView(PlanTaskFacts(task: task, today: board.today, isDone: taskDone)),
                        onOpen: { app.openTask = OpenedTask(id: task.id) }) {
                    PlanTaskTick(task: task)
                } narrowTrailing: { EmptyView() }
                .contextMenu { PlanTaskMenu(task: task) }
            }
            PlanAddRow(title: "Add a task", indent: 1) {
                app.openPlanItem = .newTask(TaskPreset(goalID: milestone.goalID, milestoneID: milestone.id))
            }
        }
    }

    private func toggle(_ milestoneID: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if openMilestones.contains(milestoneID) { openMilestones.remove(milestoneID) } else { openMilestones.insert(milestoneID) }
        }
    }
}

// MARK: Tasks

struct PlanningTasksTab: View {
    enum Grouping: String, CaseIterable, Hashable { case goal, milestone, none
        var title: String { switch self { case .goal: "Goal"; case .milestone: "Milestone"; case .none: "None" } }
    }
    enum Showing: String, CaseIterable, Hashable { case open, late, done, all
        var title: String { switch self { case .open: "Open tasks"; case .late: "Late"; case .done: "Done"; case .all: "All tasks" } }
    }

    @Environment(AppModel.self) private var app
    let board: PlanningBoard
    let isWide: Bool
    @State private var grouping = Grouping.goal
    @State private var showing = Showing.open
    @State private var folded = FoldedGroups()

    private static let columns = [PlanColumn(label: "Task", width: nil), PlanColumn(label: "Priority", width: 80), PlanColumn(label: "Planned", width: 120),
                                  PlanColumn(label: "Deadline", width: 190), PlanColumn(label: "Estimate", width: 80, alignsEnd: true)]

    var body: some View {
        let tasks = board.tasks.filter(keeps)
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            PlanControls(note: note) {
                PlanMenuPill(label: "Show", choices: Showing.allCases, selection: $showing) { $0.title }
                PlanMenuPill(label: "Group", choices: Grouping.allCases, selection: $grouping) { $0.title }
                PlanNewPill(title: "New task") { app.openPlanItem = .newTask(TaskPreset()) }
            }
            if tasks.isEmpty {
                PlanEmpty(text: board.tasks.isEmpty ? "No tasks yet. Press New task to add one." : "No tasks to show.")
            } else {
                VStack(spacing: 0) {
                    if isWide { PlanColumnHeadings(columns: Self.columns) }
                    if grouping == .none {
                        ForEach(tasks) { row($0) }
                    } else {
                        groups(tasks)
                    }
                }
            }
        }
    }

    private func keeps(_ task: PlanTask) -> Bool {
        let isDone = board.isDone(task)
        switch showing {
        case .open: return !isDone
        case .done: return isDone
        case .all: return true
        case .late: return !isDone && (task.deadline.map { $0 < board.today } ?? false)
        }
    }

    /// "60 open · 7 late".
    private var note: String {
        let open = board.tasks.filter { !board.isDone($0) }
        let late = open.filter { $0.deadline.map { $0 < board.today } ?? false }.count
        return late > 0 ? "\(open.count) open · \(late) late" : "\(open.count) open"
    }

    /// Under each goal (or milestone) in their order, those in none last.
    @ViewBuilder private func groups(_ tasks: [PlanTask]) -> some View {
        let keyOf: (PlanTask) -> String = { task in
            let ownerID = grouping == .goal ? Planning.goalID(of: task, milestones: board.milestones) : task.milestoneID
            guard let ownerID else { return "" }
            return (grouping == .goal ? board.goalByID[ownerID] != nil : board.milestoneByID[ownerID] != nil) ? ownerID : ""
        }
        let byOwner = Dictionary(grouping: tasks, by: keyOf)
        let ownerOrder = grouping == .goal ? board.goals.map(\.id) : board.milestones.map(\.id)
        let order = ownerOrder.filter { byOwner[$0] != nil } + (byOwner[""] == nil ? [] : [""])
        ForEach(order, id: \.self) { ownerID in
            let items = byOwner[ownerID] ?? []
            let all = board.tasks.filter { keyOf($0) == ownerID && Planning.counts($0) }
            let key = "\(grouping.rawValue):\(ownerID)"
            let title: String = ownerID.isEmpty ? (grouping == .goal ? "No goal" : "No milestone")
                : (grouping == .goal ? board.goalByID[ownerID]?.title : board.milestoneByID[ownerID]?.title) ?? "Untitled"
            let aside: String? = ownerID.isEmpty ? "\(items.count) \(items.count == 1 ? "task" : "tasks")"
                : grouping == .goal ? board.goalByID[ownerID]?.category
                : board.milestoneByID[ownerID]?.goalID.flatMap { board.goalByID[$0]?.title }
            PlanGroupHeading(title: title, aside: aside, trailing: ownerID.isEmpty || all.isEmpty ? nil : "\(all.filter(board.isDone).count) of \(all.count)",
                             isOpen: folded.isOpen(key)) { withAnimation(.easeInOut(duration: 0.2)) { folded.toggle(key) } }
            if folded.isOpen(key) {
                ForEach(items) { row($0) }
                if !ownerID.isEmpty {
                    PlanAddRow(title: "Add a task") {
                        app.openPlanItem = .newTask(grouping == .goal ? TaskPreset(goalID: ownerID)
                                                    : TaskPreset(goalID: board.milestoneByID[ownerID]?.goalID, milestoneID: ownerID))
                    }
                }
            }
        }
    }

    private func row(_ task: PlanTask) -> some View {
        let isDone = board.isDone(task)
        // What it's part of, unless the group already says so; else its type
        let note = (grouping != .milestone ? task.milestoneID.flatMap { board.milestoneByID[$0]?.title } : nil)
            ?? (grouping == .none ? board.goal(of: task)?.title : nil)
            ?? task.taskType
        return PlanRow(title: task.title, note: note, isDone: isDone, isWide: isWide, columns: Self.columns,
                       cells: [AnyView(PlanPriorityText(priority: task.priority)),
                               AnyView(PlanPlannedText(day: task.scheduledDate, today: board.today, isDone: isDone)),
                               AnyView(PlanDueText(deadline: task.deadline, today: board.today, isDone: isDone)),
                               AnyView(Text(verbatim: task.estimatedMinutes.map(Planning.estimateLabel) ?? "None").font(Theme.openSans(13))
                                .foregroundStyle(task.estimatedMinutes == nil ? Theme.planSecondary : Theme.planText))],
                       narrowDetail: AnyView(PlanTaskFacts(task: task, today: board.today, isDone: isDone)),
                       onOpen: { app.openTask = OpenedTask(id: task.id) }) {
            PlanTaskTick(task: task)
        } narrowTrailing: { EmptyView() }
        .contextMenu { PlanTaskMenu(task: task) }
    }
}

/// A task's menu: open it, plan it for today or tomorrow (or take it off the calendar), its priority.
struct PlanTaskMenu: View {
    @Environment(AppModel.self) private var app
    let task: PlanTask

    var body: some View {
        let today = Day.key()
        Button("Open", systemImage: "pencil") { app.openTask = OpenedTask(id: task.id) }
        Button("Plan for today", systemImage: "sun.max") { PlanQuickEdit.planTask(task, on: today, app: app) }
        Button("Plan for tomorrow", systemImage: "sunrise") { PlanQuickEdit.planTask(task, on: Day.addDays(today, 1), app: app) }
        if task.scheduledDate != nil {
            Button("Take off the calendar", systemImage: "calendar.badge.minus") { PlanQuickEdit.planTask(task, on: nil, app: app) }
        }
        Menu("Priority") {
            ForEach(["urgent", "high", "medium", "low", "none"], id: \.self) { priority in
                Button { PlanQuickEdit.setPriority(task, priority, app: app) } label: {
                    if task.priority == priority { Label(priority.capitalized, systemImage: "checkmark") } else { Text(priority.capitalized) }
                }
            }
        }
    }
}

/// A task's priority in its column: "High", or "None" in grey.
struct PlanPriorityText: View {
    let priority: String
    var body: some View {
        let hasOne = priority != "none" && !priority.isEmpty
        Text(verbatim: hasOne ? priority.capitalized : "None").font(Theme.openSans(13))
            .foregroundStyle(priority == "urgent" ? PlanColors.late : hasOne ? Theme.planText : Theme.planSecondary)
    }
}

/// The day a task is planned for in its column: "Today" in the accent, "Wed, Dec 16", or "Unplanned".
struct PlanPlannedText: View {
    let day: String?
    let today: String
    let isDone: Bool
    var body: some View {
        if let day {
            let text = Planning.plannedText(day, today: today, isDone: isDone)
            Text(verbatim: text).font(Theme.openSans(13)).foregroundStyle(text == "Today" ? Theme.planAccent : Theme.planText).lineLimit(1)
        } else {
            Text(verbatim: "Unplanned").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
        }
    }
}

/// Under a task's title on a phone: "Planned Dec 13 · No deadline", and how late it is in red.
struct PlanTaskFacts: View {
    let task: PlanTask
    let today: String
    let isDone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(verbatim: task.scheduledDate.map { "Planned \(Planning.shortDay($0, today: today))" } ?? "Unplanned")
                Text(verbatim: "·")
                Text(verbatim: task.deadline.map { "Due \(Planning.shortDay($0, today: today))" } ?? "No deadline")
                    .foregroundStyle(task.deadline.map { Planning.dueNote($0, today: today, isDone: isDone).tone == .late } ?? false ? PlanColors.late : Theme.planSecondary)
            }
            .foregroundStyle(Theme.planSecondary)
            if let deadline = task.deadline {
                let note = Planning.dueNote(deadline, today: today, isDone: isDone)
                if note.tone == .late { Text(verbatim: note.text).foregroundStyle(PlanColors.late) }
            }
        }
        .font(Theme.openSans(12))
        .lineLimit(1)
    }
}
