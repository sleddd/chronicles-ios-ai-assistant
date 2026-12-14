import SwiftUI
import SmithCore

/// One thing on a day in the planner: a calendar event or a task, at its time or any time that day.
private struct PlannerItem: Identifiable {
    let id: String
    let title: String
    /// Minutes from midnight; nil for any time that day.
    let start: Int?
    let end: Int?
    let task: PlanTask?

    var isTimed: Bool { start != nil }
}

/// The planner: a day's hours, a week, or a month, with calendar events and the tasks planned (or
/// due) on each day, and the tasks with no day to the side (beneath on a phone). A task ticks here
/// and opens to change; it drags to another day or hour, or back to Unscheduled; an empty hour
/// tapped adds a task there.
struct PlanningPlannerTab: View {
    enum Mode: String, CaseIterable, Hashable { case day, week, month
        var title: String { rawValue.capitalized }
    }

    @Environment(AppModel.self) private var app
    let board: PlanningBoard
    let isWide: Bool
    @State private var mode = Mode.day
    @State private var focusDay: String?
    @State private var showsIdeas = false
    /// Tasks dropped somewhere and still saving: the day and time they were put on.
    @State private var moved: [String: (day: String?, time: String?)] = [:]

    /// What a dragged task carries: its id, marked as Smith's so other text isn't taken for one.
    static let dragPrefix = "smith-plan-task:"

    /// What a drop does to the task's time.
    private enum TimeChange { case keep, clear, set(String) }

    /// The tasks as they show: those dropped somewhere already there.
    private var tasks: [PlanTask] {
        guard !moved.isEmpty else { return board.tasks }
        return board.tasks.map { task in
            guard let place = moved[task.id] else { return task }
            var shown = task
            shown.scheduledDate = place.day
            shown.scheduledTime = place.time
            return shown
        }
    }

    private var day: String { focusDay ?? board.today }
    private static let hourHeight: CGFloat = 52
    private static let gutter: CGFloat = 50
    private static let sideWidth: CGFloat = 250

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            PlanControls {
                PlanSegmented(choices: Mode.allCases, selection: $mode) { $0.title }
                PlanStepper(label: periodLabel, onBack: { step(-1) }, onForward: { step(1) })
                PlanPill(title: "Today") { focusDay = nil }
                PlanNewPill(title: "New task") { app.openPlanItem = .newTask(TaskPreset(day: day)) }
            }
            if isWide && mode != .month {
                HStack(alignment: .top, spacing: Theme.Space.extraLarge) {
                    calendar.frame(maxWidth: .infinity, alignment: .topLeading)
                    unscheduledList.frame(width: Self.sideWidth)
                }
            } else {
                calendar
                if mode != .month { unscheduledList.padding(.top, Theme.Space.medium) }
            }
        }
    }

    @ViewBuilder private var calendar: some View {
        switch mode {
        case .day:
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                weekStrip
                hourGrid(days: [day])
            }
        case .week:
            if isWide { hourGrid(days: Planning.week(of: day)) } else { weekList }
        case .month: monthGrid
        }
    }

    // MARK: the period

    private var periodLabel: String {
        switch mode {
        case .day: "\(Planning.weekdayName(day)), \(Planning.shortDay(day, today: board.today))"
        case .week: Planning.weekLabel(Planning.week(of: day))
        case .month: Planning.monthLabel(day)
        }
    }

    private func step(_ direction: Int) {
        switch mode {
        case .day: focusDay = Day.addDays(day, direction)
        case .week: focusDay = Day.addDays(day, 7 * direction)
        case .month: focusDay = Day.addMonthsClamped(day, direction)
        }
    }

    // MARK: what's on a day

    private func items(on day: String) -> [PlannerItem] {
        let events = SmithCore.events(on: day, in: board.snapshot).map { event in
            let start = event.allDay ? nil : Self.minutes(event.startTime)
            return PlannerItem(id: "event-\(event.id)-\(day)", title: event.title, start: start,
                               end: start.map { start in Self.minutes(event.endTime).flatMap { $0 > start ? $0 : nil } ?? start + 60 }, task: nil)
        }
        let tasks = tasks.filter { Planning.plannedDay($0) == day }.map { task in
            // Timed only on the day it's planned for (a deadline alone places it, untimed, on that day)
            let start = task.scheduledDate == day ? Self.minutes(task.scheduledTime) : nil
            return PlannerItem(id: "task-\(task.id)", title: task.title, start: start,
                               end: start.map { $0 + min(240, max(15, task.estimatedMinutes ?? 60)) }, task: task)
        }
        return (events + tasks).sorted { ($0.start ?? -1, $0.title) < ($1.start ?? -1, $1.title) }
    }

    /// "13:05" as minutes from midnight.
    private static func minutes(_ clockTime: String?) -> Int? {
        guard let parts = clockTime?.split(separator: ":").compactMap({ Int($0) }), parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }

    /// "8 AM", as the device writes an hour.
    private static func hourLabel(_ hour: Int) -> String {
        guard let date = Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: Date()) else { return "\(hour)" }
        return date.formatted(.dateTime.hour())
    }

    // MARK: day and week

    /// The week's days in a row to pick from, the chosen one lit.
    private var weekStrip: some View {
        HStack(spacing: 4) {
            ForEach(Planning.week(of: day), id: \.self) { stripDay in
                let isChosen = stripDay == day
                Button { focusDay = stripDay } label: {
                    VStack(spacing: 4) {
                        Text(verbatim: Planning.weekdayName(stripDay)).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                        Text(verbatim: String(Int(stripDay.suffix(2)) ?? 0)).font(Theme.openSans(15, .medium))
                            .foregroundStyle(stripDay == board.today ? Theme.planAccent : Theme.planText)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(isChosen ? Theme.planAccent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(isChosen ? Theme.planAccent.opacity(0.6) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .dropDestination(for: String.self) { payloads, _ in drop(payloads, on: stripDay, time: .keep) }
                .accessibilityLabel(Day.long(stripDay))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    /// The hours of one day or more side by side: the untimed things over them, then each timed
    /// one at its time, as tall as it lasts. A line in the accent marks the time now.
    private func hourGrid(days: [String]) -> some View {
        let itemsByDay = Dictionary(uniqueKeysWithValues: days.map { ($0, items(on: $0)) })
        let timed = itemsByDay.values.flatMap { $0 }.filter(\.isTimed)
        let firstHour = min(8, (timed.compactMap(\.start).min() ?? 8 * 60) / 60)
        let lastHour = min(24, max(18, ((timed.compactMap(\.end).max() ?? 18 * 60) + 59) / 60))
        let hours = Array(firstHour..<lastHour)
        let showsHeadings = days.count > 1
        return VStack(alignment: .leading, spacing: Theme.Space.small) {
            if showsHeadings {
                HStack(spacing: 0) {
                    Color.clear.frame(width: Self.gutter, height: 1)
                    ForEach(days, id: \.self) { columnDay in
                        Text(verbatim: "\(Planning.weekdayName(columnDay)) \(Int(columnDay.suffix(2)) ?? 0)")
                            .font(Theme.openSans(12, .medium)).foregroundStyle(columnDay == board.today ? Theme.planAccent : Theme.planSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            // Any time that day
            let untimedByDay = itemsByDay.mapValues { $0.filter { !$0.isTimed } }
            if untimedByDay.values.contains(where: { !$0.isEmpty }) {
                HStack(alignment: .top, spacing: 0) {
                    Text(verbatim: "Any time").font(Theme.openSans(10)).foregroundStyle(Theme.planSecondary)
                        .frame(width: Self.gutter, alignment: .leading).padding(.top, 8)
                    ForEach(days, id: \.self) { columnDay in
                        VStack(spacing: 4) { ForEach(untimedByDay[columnDay] ?? []) { block($0, isCompact: showsHeadings) } }
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .top).padding(.horizontal, 2)
                            .contentShape(Rectangle())
                            .dropDestination(for: String.self) { payloads, _ in drop(payloads, on: columnDay, time: .clear) }
                    }
                }
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(hours, id: \.self) { hour in
                        Text(verbatim: Self.hourLabel(hour)).font(Theme.openSans(10)).foregroundStyle(Theme.planSecondary)
                            .frame(width: Self.gutter, height: Self.hourHeight, alignment: .topLeading).offset(y: -6)
                    }
                }
                ForEach(days, id: \.self) { columnDay in
                    dayColumn(itemsByDay[columnDay]?.filter(\.isTimed) ?? [], day: columnDay, firstHour: firstHour, hourCount: hours.count,
                              isToday: columnDay == board.today, isCompact: showsHeadings)
                }
            }
        }
    }

    private func dayColumn(_ items: [PlannerItem], day columnDay: String, firstHour: Int, hourCount: Int, isToday: Bool, isCompact: Bool) -> some View {
        let lanes = Self.lanes(items)
        let laneCount = max(1, (lanes.values.max() ?? 0) + 1)
        return GeometryReader { proxy in
            let laneWidth = proxy.size.width / CGFloat(laneCount)
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<hourCount, id: \.self) { _ in
                        Rectangle().fill(Theme.planDivider.opacity(0.5)).frame(height: 0.5).frame(height: Self.hourHeight, alignment: .top)
                    }
                }
                // An empty stretch of the day, tapped: a new task at that time
                .frame(maxWidth: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    app.openPlanItem = .newTask(TaskPreset(day: columnDay, time: Self.time(at: location.y, firstHour: firstHour)))
                }
                ForEach(items) { item in
                    let top = CGFloat((item.start ?? 0) - firstHour * 60) / 60 * Self.hourHeight
                    let height = max(26, CGFloat((item.end ?? 0) - (item.start ?? 0)) / 60 * Self.hourHeight - 2)
                    block(item, isCompact: isCompact)
                        .frame(width: laneWidth - 4, height: height, alignment: .topLeading)
                        .offset(x: CGFloat(lanes[item.id] ?? 0) * laneWidth + 2, y: top + 1)
                }
                if isToday {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: context.date)
                        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0) - firstHour * 60
                        if minute >= 0 && minute <= hourCount * 60 {
                            Rectangle().fill(Theme.planAccent).frame(height: 1.5).offset(y: CGFloat(minute) / 60 * Self.hourHeight)
                        }
                    }
                }
            }
        }
        .frame(height: CGFloat(hourCount) * Self.hourHeight)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { payloads, location in
            drop(payloads, on: columnDay, time: .set(Self.time(at: location.y, firstHour: firstHour)))
        }
        .overlay(alignment: .leading) { Rectangle().fill(Theme.planDivider.opacity(0.5)).frame(width: 0.5) }
        .frame(maxWidth: .infinity)
    }

    /// The time at a point down the hours, to the quarter hour: "09:15".
    private static func time(at offset: CGFloat, firstHour: Int) -> String {
        let minutes = firstHour * 60 + Int((max(0, offset) / hourHeight * 60 / 15).rounded(.down)) * 15
        let clamped = min(minutes, 23 * 60 + 45)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    /// Tasks dropped on a day (nil: back to Unscheduled): shown there at once, saved in Chronicles after.
    private func drop(_ payloads: [String], on newDay: String?, time change: TimeChange) -> Bool {
        let taskIDs = payloads.compactMap { $0.hasPrefix(Self.dragPrefix) ? String($0.dropFirst(Self.dragPrefix.count)) : nil }
        let dropped = taskIDs.compactMap { taskID in tasks.first { $0.id == taskID } }
        guard !dropped.isEmpty else { return false }
        for task in dropped {
            let newTime: String? = switch change {
            case .keep: newDay == nil ? nil : task.scheduledTime
            case .clear: nil
            case .set(let time): time
            }
            guard newDay != task.scheduledDate || newTime != task.scheduledTime else { continue }
            moved[task.id] = (newDay, newTime)
            var fields: [String: JSONValue] = ["scheduledDate": .string(newDay ?? "")]
            if newTime != task.scheduledTime { fields["scheduledTime"] = .string(newTime ?? "") }
            Task {
                _ = await app.chronicles.editPlanEntry(task.id, kind: .task, fields: fields)
                moved[task.id] = nil
            }
        }
        return true
    }

    /// Side by side where they overlap: each timed item's lane, the first that is free when it starts.
    private static func lanes(_ items: [PlannerItem]) -> [String: Int] {
        var laneEnds: [Int] = []
        var laneByItem: [String: Int] = [:]
        for item in items.sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) }) {
            let start = item.start ?? 0, end = item.end ?? start + 60
            if let freeLane = laneEnds.firstIndex(where: { $0 <= start }) {
                laneEnds[freeLane] = end; laneByItem[item.id] = freeLane
            } else {
                laneEnds.append(end); laneByItem[item.id] = laneEnds.count - 1
            }
        }
        return laneByItem
    }

    /// One thing in the grid: a task with its tick (it opens when tapped), or an event with the accent at its edge.
    @ViewBuilder private func block(_ item: PlannerItem, isCompact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if let task = item.task {
            let isDone = board.isDone(task)
            HStack(alignment: .top, spacing: 2) {
                if !isCompact { PlanTaskTick(task: task, size: 16).padding(.top, -6).padding(.leading, -4) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: item.title).font(Theme.openSans(isCompact ? 11 : 13)).foregroundStyle(isDone ? Theme.planSecondary : Theme.planText)
                        .strikethrough(isDone, color: Theme.planSecondary).lineLimit(isCompact ? 3 : 2)
                    if !isCompact, let minutes = task.estimatedMinutes {
                        Text(verbatim: Planning.estimateLabel(minutes)).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.planCard, in: shape)
            .overlay(shape.stroke(moved[task.id] == nil ? Theme.planDivider : Theme.planAccent))
            .clipShape(shape)
            .modifier(OpensTask(taskID: task.id))
            .draggable(Self.dragPrefix + task.id) {
                Text(verbatim: task.title).font(Theme.openSans(13)).foregroundStyle(Theme.planText)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Theme.planCard, in: shape)
            }
            .contextMenu { PlanTaskMenu(task: task) }
        } else {
            HStack(spacing: 6) {
                Capsule().fill(Theme.planAccent).frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: item.title).font(Theme.openSans(isCompact ? 11 : 13)).foregroundStyle(Theme.planText).lineLimit(isCompact ? 3 : 2)
                    if !isCompact, let start = item.start {
                        Text(verbatim: DayPlan.clock(String(format: "%02d:%02d", start / 60, start % 60))).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 5).padding(.trailing, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.planAccent.opacity(0.12), in: shape)
            .clipShape(shape)
            .accessibilityElement(children: .combine)
        }
    }

    /// A phone's week: each day with what's on it, one under the other.
    private var weekList: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            ForEach(Planning.week(of: day), id: \.self) { listDay in
                let dayItems = items(on: listDay)
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Text(verbatim: "\(Planning.weekdayName(listDay)) \(Int(listDay.suffix(2)) ?? 0)")
                        .font(Theme.workSans(16, listDay == board.today ? .medium : .regular))
                        .foregroundStyle(listDay == board.today ? Theme.planAccent : Theme.planText)
                    if dayItems.isEmpty {
                        Text(verbatim: "Nothing planned.").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
                    }
                    ForEach(dayItems) { item in
                        HStack(alignment: .top, spacing: Theme.Space.small) {
                            Text(verbatim: item.start.map { DayPlan.clock(String(format: "%02d:%02d", $0 / 60, $0 % 60)) } ?? "Any time")
                                .font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary).frame(width: 64, alignment: .leading).padding(.top, 2)
                            block(item, isCompact: false)
                        }
                    }
                    PlanAddRow(title: "Add a task") { app.openPlanItem = .newTask(TaskPreset(day: listDay)) }
                }
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { payloads, _ in drop(payloads, on: listDay, time: .keep) }
            }
        }
    }

    // MARK: month

    private var monthGrid: some View {
        let days = Planning.monthGrid(of: day)
        let month = day.prefix(7)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        return VStack(spacing: 6) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Planning.week(of: days[0]), id: \.self) { weekday in
                    Text(verbatim: Planning.weekdayName(weekday)).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                }
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(days, id: \.self) { gridDay in
                    monthCell(gridDay, isInMonth: gridDay.prefix(7) == month)
                }
            }
        }
    }

    private func monthCell(_ gridDay: String, isInMonth: Bool) -> some View {
        let dayItems = items(on: gridDay)
        let isToday = gridDay == board.today
        return Button { focusDay = gridDay; mode = .day } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: String(Int(gridDay.suffix(2)) ?? 0)).font(Theme.openSans(12, .medium))
                    .foregroundStyle(isToday ? Theme.planButtonText : isInMonth ? Theme.planText : Theme.planSecondary.opacity(0.6))
                    .frame(width: 22, height: 22)
                    .background(isToday ? Theme.planAccent : .clear, in: Circle())
                if isWide {
                    ForEach(dayItems.prefix(3)) { item in
                        Text(verbatim: item.title).font(Theme.openSans(10)).foregroundStyle(item.task == nil ? Theme.planAccent : Theme.planText).lineLimit(1)
                    }
                    if dayItems.count > 3 { Text(verbatim: "+\(dayItems.count - 3) more").font(Theme.openSans(10)).foregroundStyle(Theme.planSecondary) }
                } else if !dayItems.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(dayItems.prefix(4)) { item in Circle().fill(item.task == nil ? Theme.planAccent : Theme.planText.opacity(0.7)).frame(width: 4, height: 4) }
                    }
                    .padding(.leading, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(maxWidth: .infinity, minHeight: isWide ? 92 : 54, alignment: .topLeading)
            .background(Color.white.opacity(isInMonth ? 0.04 : 0.015), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { payloads, _ in drop(payloads, on: gridDay, time: .keep) }
        .accessibilityLabel("\(Day.long(gridDay)), \(dayItems.count) planned")
        .accessibilityHint("Opens the day")
    }

    // MARK: no day yet

    /// The tasks with no place on the calendar: overdue, open with no day, and the ideas (folded).
    private var unscheduledList: some View {
        let lists = Planning.unscheduled(tasks, today: board.today, isDone: board.isDone)
        return VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack {
                Text(verbatim: "Unscheduled").font(Theme.workSans(17)).foregroundStyle(Theme.planText)
                Spacer()
                Button { app.openPlanItem = .newTask(TaskPreset()) } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.planAccent)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.tap)
                .accessibilityLabel("Add a task with no day")
            }
            if lists.overdue.isEmpty && lists.open.isEmpty && lists.ideas.isEmpty {
                Text(verbatim: "Every task has a day.").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
            }
            if !lists.overdue.isEmpty {
                unscheduledGroup("Overdue", tint: PlanColors.late) {
                    ForEach(lists.overdue) { task in unscheduledRow(task, detail: Planning.plannedDay(task).map { "Was \(Planning.shortDay($0, today: board.today))" }) }
                }
            }
            if !lists.open.isEmpty {
                unscheduledGroup("No day yet") { ForEach(lists.open) { unscheduledRow($0, detail: nil) } }
            }
            if !lists.ideas.isEmpty {
                Button { withAnimation(.easeInOut(duration: 0.2)) { showsIdeas.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: "IDEAS · \(lists.ideas.count)").font(Theme.openSans(11, .semibold)).tracking(0.6)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(showsIdeas ? 0 : -90))
                    }
                    .foregroundStyle(Theme.planSecondary)
                }
                .buttonStyle(.plain)
                if showsIdeas { ForEach(lists.ideas) { unscheduledRow($0, detail: nil) } }
            }
            Text(verbatim: "Drag a task here to take it off the calendar.").font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
        }
        .padding(Theme.Space.medium)
        .background(Color.white.opacity(0.02), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { payloads, _ in drop(payloads, on: nil, time: .clear) }
    }

    private func unscheduledGroup<Rows: View>(_ title: String, tint: Color = Theme.planSecondary, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title.uppercased()).font(Theme.openSans(11, .semibold)).tracking(0.6).foregroundStyle(tint).padding(.bottom, 4)
            rows()
        }
    }

    private func unscheduledRow(_ task: PlanTask, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 4) {
            PlanTaskTick(task: task, size: 18).padding(.top, -6)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: task.title).font(Theme.openSans(13)).foregroundStyle(Theme.planText).fixedSize(horizontal: false, vertical: true)
                let facts = [board.goal(of: task)?.title, detail, task.estimatedMinutes.map(Planning.estimateLabel)].compactMap { $0 }
                if !facts.isEmpty { Text(verbatim: facts.joined(separator: " · ")).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .modifier(OpensTask(taskID: task.id))
        .draggable(Self.dragPrefix + task.id) {
            Text(verbatim: task.title).font(Theme.openSans(13)).foregroundStyle(Theme.planText)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.planCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .contextMenu { PlanTaskMenu(task: task) }
    }
}

/// Choices side by side in one pill, the chosen one filled: Day | Week | Month.
struct PlanSegmented<Choice: Hashable>: View {
    let choices: [Choice]
    @Binding var selection: Choice
    let title: (Choice) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.self) { choice in
                let isChosen = selection == choice
                Button { withAnimation(.easeInOut(duration: 0.2)) { selection = choice } } label: {
                    Text(verbatim: title(choice)).font(Theme.openSans(13, .medium))
                        .foregroundStyle(isChosen ? Theme.planText : Theme.planSecondary)
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(isChosen ? Theme.planAccent.opacity(0.22) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.05), in: Capsule())
        .overlay(Capsule().stroke(Theme.hairline))
        .fixedSize()
    }
}
