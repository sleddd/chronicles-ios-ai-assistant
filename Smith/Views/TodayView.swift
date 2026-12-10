import SwiftUI
import SmithCore

/// Today: the schedule, the tasks to do, and the priorities. Checkboxes only
/// while Smith is connected to Chronicles, where ticking one saves it there.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    /// Ticked here and not yet back from Chronicles: shown at once, put back if the save fails.
    @State private var taskTicks = PendingTicks<Bool>()
    @State private var priorityTicks = PendingTicks<Bool>()
    @State private var shoppingTicks = PendingTicks<Bool>()
    @State private var doseTicks = PendingTicks<Bool>()
    @State private var habitCounts = PendingTicks<Int>()
    @State private var exerciseTicks = PendingTicks<Bool>()
    /// The shopping list picked here (its entry id); remembered on this device only.
    @AppStorage("todayShoppingList") private var chosenList = ""

    var body: some View {
        // What's being typed is kept with the app, so it is still here after a look at another page
        @Bindable var drafts = app
        GlassSheet(title: "") {
            if let overview = app.brain.overviewForDisplay() {
                let canTick = app.chronicles.isUnlocked
                // The first heading sits at the top (no title row above it)
                Caption("Schedule", size: 11).padding(.bottom, 4)
                GlassCard {
                    if overview.events.isEmpty { Text("Nothing on the calendar.").foregroundStyle(Theme.dim) }
                    ForEach(Array(overview.events.enumerated()), id: \.offset) { _, event in
                        HStack(alignment: .firstTextBaseline) {
                            Text(event.allDay ? "All day" : [event.time, event.endTime].compactMap { $0 }.joined(separator: "–"))
                                .font(Theme.rounded(13, .regular)).foregroundStyle(Theme.dim).frame(width: 96, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title).font(Theme.rounded(15, .regular))
                                if let location = event.location { Text(location).font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
                            }
                        }
                    }
                }
                SectionLabel("Tasks")
                GlassCard {
                    let tasks = Self.listedOnce(overview.tasksToday + overview.overdue)
                    if tasks.isEmpty { Text("No tasks for today.").foregroundStyle(Theme.dim) }
                    ForEach(tasks) { task in taskRow(task, overview, canTick: canTick) }
                }
                if !overview.doses.isEmpty {
                    SectionLabel("Medications")
                    GlassCard {
                        ForEach(Array(overview.doses.enumerated()), id: \.offset) { _, dose in
                            let key = "\(dose.medicationID)|\(dose.time)"
                            let taken = doseTicks[key] ?? (dose.status == "taken")
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                if canTick { checkbox(taken) { tickDose(dose, key: key, !taken) } } else { Text("·").foregroundStyle(Theme.dim) }
                                Text(dose.time).font(Theme.rounded(13, .regular)).foregroundStyle(Theme.dim).frame(width: 46, alignment: .leading)
                                Text([dose.medication, dose.dosage].filter { !$0.isEmpty }.joined(separator: " "))
                                    .font(Theme.rounded(15, .regular)).strikethrough(taken, color: Theme.dim)
                                    .foregroundStyle(taken ? Theme.dim : Theme.text)
                                Spacer()
                                if dose.status == "skipped" && doseTicks[key] == nil { Caption("skipped", size: 8.5) }
                            }
                        }
                    }
                }
                if !overview.habits.isEmpty {
                    SectionLabel("Habits")
                    GlassCard {
                        ForEach(overview.habits, id: \.id) { habit in
                            let count = habitCounts[habit.id] ?? habit.count
                            let done = count >= habit.target
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                if canTick { checkbox(done) { tickHabit(habit, count: count) } } else { Text("·").foregroundStyle(Theme.dim) }
                                Text(habit.name).font(Theme.rounded(15, .regular)).strikethrough(done, color: Theme.dim)
                                    .foregroundStyle(done ? Theme.dim : Theme.text)
                                Spacer()
                                if habit.target > 1 { Text("\(min(count, habit.target)) of \(habit.target)").font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
                            }
                        }
                    }
                }
                if !overview.exercise.isEmpty {
                    SectionLabel("Exercise")
                    GlassCard {
                        ForEach(overview.exercise, id: \.key) { slot in
                            let done = exerciseTicks[slot.key] ?? slot.done
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                if canTick { checkbox(done) { tickExercise(slot, !done) } } else { Text("·").foregroundStyle(Theme.dim) }
                                Text(slot.time).font(Theme.rounded(13, .regular)).foregroundStyle(Theme.dim).frame(width: 46, alignment: .leading)
                                Text(slot.routine.name).font(Theme.rounded(15, .regular)).strikethrough(done, color: Theme.dim)
                                    .foregroundStyle(done ? Theme.dim : Theme.text)
                                Spacer()
                                if slot.routine.minutes > 0 { Text("\(slot.routine.minutes) min").font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
                            }
                        }
                    }
                }
                if !overview.priorityItems.isEmpty || canTick {
                    SectionLabel("Priorities")
                    GlassCard {
                        ForEach(overview.priorityItems, id: \.key) { priority in
                            let done = priorityTicks[priority.key] ?? priority.done
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                if canTick {
                                    checkbox(done) { tickPriority(priority, !done) }
                                } else {
                                    Text("·").foregroundStyle(Theme.dim)
                                }
                                Text(priority.text).font(Theme.rounded(15, .regular)).strikethrough(done, color: Theme.dim)
                                    .foregroundStyle(done ? Theme.dim : Theme.text)
                            }
                        }
                        if canTick {
                            HStack(spacing: 10) {
                                Image(systemName: "plus").foregroundStyle(Theme.dim).frame(width: 20)
                                TextField("", text: $drafts.pageDrafts.priority, prompt: Text("Add a priority").foregroundStyle(Theme.faint))
                                    .textFieldStyle(.plain).font(Theme.rounded(15, .regular))
                                    .onSubmit(addPriority)
                                    .accessibilityLabel("Add a priority")
                            }
                        }
                    }
                }
                if !overview.wins.isEmpty || canTick {
                    SectionLabel("Wins")
                    GlassCard {
                        if overview.wins.isEmpty { Text("No wins yet.").foregroundStyle(Theme.dim) }
                        ForEach(overview.wins, id: \.id) { win in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Theme.amber).frame(width: 20)
                                    .accessibilityHidden(true)
                                Text(win.text).font(Theme.rounded(15, .regular))
                            }
                        }
                        if canTick { addBox("Add a win", text: $drafts.pageDrafts.win, onSubmit: addWin) }
                    }
                }
                if let list = overview.shoppingLists.first(where: { $0.entryID == chosenList }) ?? overview.shoppingLists.first {
                    shoppingHeader(overview.shoppingLists, showing: list)
                    GlassCard {
                        if list.items.isEmpty { Text("Nothing on the list.").foregroundStyle(Theme.dim) }
                        ForEach(list.items, id: \.id) { item in
                            let got = shoppingTicks[item.id] ?? item.checked
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                if canTick {
                                    checkbox(got) { tickShopping(item.id, on: list.entryID, !got) }
                                } else {
                                    Text("·").foregroundStyle(Theme.dim)
                                }
                                Text(item.name).font(Theme.rounded(15, .regular)).strikethrough(got, color: Theme.dim)
                                    .foregroundStyle(got ? Theme.dim : Theme.text)
                            }
                        }
                        if canTick { addBox("Add an item", text: $drafts.pageDrafts.shoppingItem) { addItem(to: list.entryID) } }
                    }
                }
            } else {
                Text("Connect to Chronicles, or import an export, to see your day here.").foregroundStyle(Theme.dim).padding(.top, 20)
            }
        }
        // Fresh from Chronicles: what it says now wins over what was ticked here
        .onChange(of: app.store.snapshot?.exportedAt) {
            taskTicks.clear(); priorityTicks.clear(); shoppingTicks.clear(); doseTicks.clear(); habitCounts.clear(); exerciseTicks.clear()
        }
    }

    /// A task that is both due today and overdue appears in both lists: shown once here.
    private static func listedOnce(_ tasks: [PlanTask]) -> [PlanTask] {
        var seen = Set<String>()
        return tasks.filter { seen.insert($0.id).inserted }
    }

    /// Shows the tick at once and saves it; a save that fails takes back only its own tick.
    private func tick<Value: Equatable>(_ ticks: Binding<PendingTicks<Value>>, _ key: String, to value: Value,
                                        save: @escaping @MainActor () async -> Bool) {
        let attempt = ticks.wrappedValue.set(key, to: value)
        Task { if !(await save()) { ticks.wrappedValue.failed(key, attempt: attempt) } }
    }

    private func checkbox(_ isDone: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 17)).foregroundStyle(isDone ? Theme.teal : Theme.dim).frame(width: 20)
        }
        .buttonStyle(.tap)
        .accessibilityLabel(isDone ? "Done" : "Not done")
    }

    private func taskRow(_ task: PlanTask, _ overview: DayOverview, canTick: Bool) -> some View {
        let done = taskTicks[task.id] ?? (task.status == .done)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if canTick {
                    checkbox(done) { tickTask(task.id, !done) }
                } else {
                    Text("·").foregroundStyle(Theme.dim)
                }
                Text(task.title).font(Theme.rounded(15, .regular)).strikethrough(done, color: Theme.dim)
                    .foregroundStyle(done ? Theme.dim : Theme.text)
                Spacer()
                if let time = task.scheduledTime { Text(time).font(Theme.rounded(12)).foregroundStyle(Theme.dim) }
            }
            if !done, let blockers = overview.blockedBy[task.id], !blockers.isEmpty {
                Text("Blocked by " + blockers.joined(separator: " · ")).font(Theme.rounded(12)).foregroundStyle(Theme.amber)
                    .padding(.leading, 30)
            }
        }
    }

    private func tickTask(_ taskID: String, _ done: Bool) {
        tick($taskTicks, taskID, to: done) { await app.chronicles.setTask(taskID, done: done) }
    }

    private func addBox(_ prompt: String, text: Binding<String>, onSubmit: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").foregroundStyle(Theme.dim).frame(width: 20)
            TextField("", text: text, prompt: Text(prompt).foregroundStyle(Theme.faint))
                .textFieldStyle(.plain).font(Theme.rounded(15, .regular))
                .onSubmit(onSubmit)
                .accessibilityLabel(prompt)
        }
    }

    /// Sends what was typed in one of the "add" boxes. The box empties at once; if the save
    /// fails the words come back, unless something new has been typed there meanwhile.
    private func add(_ draft: WritableKeyPath<PageDrafts, String>, save: @escaping @MainActor (String) async -> Bool) {
        let text = app.pageDrafts[keyPath: draft]
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        app.pageDrafts[keyPath: draft] = ""
        Task {
            if !(await save(text)), app.pageDrafts[keyPath: draft].isEmpty { app.pageDrafts[keyPath: draft] = text }
        }
    }

    private func addWin() { add(\.win) { await app.chronicles.addWin($0) } }

    private func addItem(to listID: String) { add(\.shoppingItem) { await app.chronicles.addShoppingItem($0, toList: listID) } }

    /// The list's name; with more than one active list, a menu of them all to switch between.
    @ViewBuilder private func shoppingHeader(_ lists: [ShoppingList], showing list: ShoppingList) -> some View {
        if lists.count > 1 {
            Menu {
                ForEach(lists, id: \.entryID) { shoppingList in
                    Button {
                        chosenList = shoppingList.entryID
                    } label: {
                        if shoppingList.entryID == list.entryID { Label(shoppingList.title, systemImage: "checkmark") } else { Text(shoppingList.title) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Caption(list.title, size: 11)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.dim)
                    Text("\(lists.count) lists").font(Theme.rounded(11)).foregroundStyle(Theme.faint)
                }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .padding(.top, 34).padding(.bottom, 4)
            .help("Switch shopping lists")
        } else {
            SectionLabel(list.title)
        }
    }

    private func tickDose(_ dose: DayOverview.Dose, key: String, _ taken: Bool) {
        tick($doseTicks, key, to: taken) { await app.chronicles.setDose(medicationID: dose.medicationID, time: dose.time, taken: taken) }
    }

    /// Not done yet: one more check-in. Done: one fewer (so a tick can be taken back).
    private func tickHabit(_ habit: DayOverview.HabitToday, count: Int) {
        let addsCheckIn = count < habit.target
        tick($habitCounts, habit.id, to: max(0, count + (addsCheckIn ? 1 : -1))) { await app.chronicles.setHabit(habit.id, add: addsCheckIn) }
    }

    private func tickExercise(_ slot: DayOverview.ExerciseSlot, _ done: Bool) {
        tick($exerciseTicks, slot.key, to: done) { await app.chronicles.setExercise(slot, done: done) }
    }

    private func tickShopping(_ itemID: String, on listID: String, _ got: Bool) {
        tick($shoppingTicks, itemID, to: got) { await app.chronicles.setShoppingItem(itemID, onList: listID, got: got) }
    }

    private func tickPriority(_ item: PriorityList.Item, _ done: Bool) {
        tick($priorityTicks, item.key, to: done) { await app.chronicles.setPriority(item, done: done) }
    }

    private func addPriority() { add(\.priority) { await app.chronicles.addPriority($0) } }
}
