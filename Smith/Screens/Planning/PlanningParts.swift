import SwiftUI
import SmithCore

// The pieces Planning's lists share: the ring and its percentage, the milestone's diamond, a
// task's tick, the pill menus over a list, a group's heading, and a row that lays its facts out
// in columns on a wide screen and under its title on a phone.

/// A thin ring filled round as far as something has got.
struct PlanProgressRing: View {
    let percent: Int
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            Circle().stroke(Theme.planDivider, lineWidth: 2)
            Circle().trim(from: 0, to: CGFloat(min(100, max(0, percent))) / 100)
                .stroke(Theme.planAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The ring with its percentage after it: "◔ 38%".
struct PlanProgressLabel: View {
    let percent: Int

    var body: some View {
        HStack(spacing: 8) {
            PlanProgressRing(percent: percent)
            Text(verbatim: "\(percent)%").font(Theme.openSans(13)).foregroundStyle(Theme.planText).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(percent) percent")
    }
}

/// A milestone's mark: an outlined diamond, filled in the accent once it's reached.
struct MilestoneMark: View {
    let isDone: Bool
    var size: CGFloat = 11

    var body: some View {
        Rectangle()
            .fill(isDone ? Theme.planAccent : .clear)
            .overlay(Rectangle().stroke(isDone ? Theme.planAccent : Theme.planRing, lineWidth: 1.2))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(45))
            .frame(width: size * 1.5, height: size * 1.5)
            .accessibilityHidden(true)
    }
}

/// A task's round tick: ticks it done (or not) at once, saved in Chronicles after.
struct PlanTaskTick: View {
    @Environment(AppModel.self) private var app
    let task: PlanTask
    var size: CGFloat = 20

    var body: some View {
        let isDone = app.ticker.isDone(task)
        Button { app.ticker.setTask(task, done: !isDone) } label: {
            TickCircle(isDone: isDone, size: size).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .disabled(!app.ticker.canTick)
        .accessibilityLabel(isDone ? "Mark “\(task.title)” not done" : "Mark “\(task.title)” done")
    }
}

/// A pill over a list that opens a menu of choices: "Group  Category ⌄".
struct PlanMenuPill<Choice: Hashable>: View {
    var label: String? = nil
    let choices: [Choice]
    @Binding var selection: Choice
    let title: (Choice) -> String

    var body: some View {
        Menu {
            Picker(label ?? "", selection: $selection) {
                ForEach(choices, id: \.self) { choice in Text(verbatim: title(choice)).tag(choice) }
            }
        } label: {
            HStack(spacing: 6) {
                if let label { Text(verbatim: label).foregroundStyle(Theme.planSecondary) }
                Text(verbatim: title(selection)).foregroundStyle(Theme.planText)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.planSecondary)
            }
            .font(Theme.openSans(13, .medium))
            .padding(.horizontal, 14).frame(height: 34)
            .background(Color.white.opacity(0.05), in: Capsule())
            .overlay(Capsule().stroke(Theme.hairline))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(label ?? "Show"): \(title(selection))")
    }
}

/// A plain pill button beside the menus ("Today").
struct PlanPill: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(Theme.openSans(13, .medium)).foregroundStyle(Theme.planText)
                .padding(.horizontal, 14).frame(height: 34)
                .background(Color.white.opacity(0.05), in: Capsule())
                .overlay(Capsule().stroke(Theme.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.tap)
    }
}

/// ‹ "Nov 2026 – Oct 2027" ›: moves a period back or on.
struct PlanStepper: View {
    let label: String
    let onBack: () -> Void
    let onForward: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onBack) { Image(systemName: "chevron.left").frame(width: 30, height: 34).contentShape(Rectangle()) }
                .buttonStyle(.tap).accessibilityLabel("Earlier")
            Text(verbatim: label).font(Theme.openSans(13, .medium)).foregroundStyle(Theme.planText).lineLimit(1).monospacedDigit()
            Button(action: onForward) { Image(systemName: "chevron.right").frame(width: 30, height: 34).contentShape(Rectangle()) }
                .buttonStyle(.tap).accessibilityLabel("Later")
        }
        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.planSecondary)
        .background(Color.white.opacity(0.05), in: Capsule())
        .overlay(Capsule().stroke(Theme.hairline))
        .fixedSize()
    }
}

/// The controls over a list, in a row that scrolls sideways on a narrow screen, with a count at the end.
struct PlanControls<Controls: View>: View {
    var note: String? = nil
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: Theme.Space.small) {
            ScrollView(.horizontal) { HStack(spacing: Theme.Space.small) { controls } }.scrollIndicators(.hidden)
            if let note { Text(verbatim: note).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary).lineLimit(1).fixedSize() }
        }
    }
}

/// A group's heading in a list: its name, a note beside it ("4 goals", "Career"), how much of it is
/// done, and a chevron that folds it.
struct PlanGroupHeading: View {
    let title: String
    var aside: String? = nil
    var trailing: String? = nil
    let isOpen: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: title).font(Theme.workSans(17)).foregroundStyle(Theme.planText).lineLimit(2).multilineTextAlignment(.leading)
                if let aside { Text(verbatim: aside).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary).lineLimit(1) }
                Spacer(minLength: 8)
                if let trailing { Text(verbatim: trailing).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary).monospacedDigit() }
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                    .rotationEffect(.degrees(isOpen ? 0 : -90))
            }
            .padding(.horizontal, 14).padding(.vertical, 14)
            .background(Color.white.opacity(0.04))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(isOpen ? "Folds this group" : "Opens this group")
    }
}

/// A column in a wide table: its heading and width (nil: the title's column, taking the rest).
struct PlanColumn: Hashable {
    let label: String
    let width: CGFloat?
    var alignsEnd = false
}

/// The headings over a wide table's columns.
struct PlanColumnHeadings: View {
    let columns: [PlanColumn]

    var body: some View {
        HStack(spacing: Theme.Space.medium) {
            ForEach(columns, id: \.self) { column in
                Text(verbatim: column.label.uppercased()).font(Theme.openSans(11, .semibold)).tracking(0.6).foregroundStyle(Theme.planSecondary)
                    .frame(maxWidth: column.width ?? .infinity, alignment: column.alignsEnd ? .trailing : .leading)
                    .frame(width: column.width)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// One row of a Planning list. Wide: its lead (a chevron, a tick or a diamond), title and the
/// facts in their columns. Narrow: the facts under the title and only the `narrowTrailing` beside it.
struct PlanRow<Lead: View, NarrowTrailing: View>: View {
    let title: String
    var note: String? = nil
    var isDone = false
    var indent = 0
    let isWide: Bool
    let columns: [PlanColumn]
    /// The cells after the title's, in the columns' order (wide).
    var cells: [AnyView] = []
    /// What shows under the title on a phone.
    var narrowDetail: AnyView? = nil
    var onOpen: (() -> Void)? = nil
    @ViewBuilder let lead: Lead
    @ViewBuilder let narrowTrailing: NarrowTrailing

    var body: some View {
        HStack(alignment: isWide ? .center : .top, spacing: Theme.Space.medium) {
            HStack(alignment: isWide ? .center : .top, spacing: 6) {
                lead
                titleBlock
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isWide {
                // The first column is the title's; each cell goes in the column after it
                ForEach(Array(columns.indices.dropFirst()), id: \.self) { columnIndex in
                    let column = columns[columnIndex]
                    let cellIndex = columnIndex - 1
                    Group { if cells.indices.contains(cellIndex) { cells[cellIndex] } else { EmptyView() } }
                        .frame(maxWidth: column.width ?? .infinity, alignment: column.alignsEnd ? .trailing : .leading)
                        .frame(width: column.width)
                }
            } else {
                narrowTrailing.padding(.top, 6)
            }
        }
        .padding(.leading, 14 + CGFloat(indent) * 26).padding(.trailing, 14).padding(.vertical, isWide ? 10 : 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: title).font(Theme.openSans(isWide ? 14 : 15)).foregroundStyle(isDone ? Theme.planSecondary : Theme.planText)
                    .strikethrough(isDone, color: Theme.planSecondary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if isWide, let note { Text(verbatim: note).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary).lineLimit(1) }
            }
            if !isWide, let note { Text(verbatim: note).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary).lineLimit(1) }
            if !isWide, let narrowDetail { narrowDetail }
        }
        .padding(.top, isWide ? 0 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { onOpen?() }
        .accessibilityAddTraits(onOpen == nil ? [] : .isButton)
    }
}

/// The chevron before a goal or milestone that opens what's under it (a blank space when there's nothing).
struct PlanDisclosure: View {
    let isOpen: Bool
    var isHidden = false
    let title: String
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: 24, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isHidden ? 0 : 1)
        .disabled(isHidden)
        .accessibilityLabel(isOpen ? "Close \(title)" : "Open \(title)")
    }
}

/// A day in a column: "Jan 5, 2027", or the words for none ("Not set") in grey.
struct PlanDayText: View {
    let day: String?
    let today: String
    var none = "Not set"

    var body: some View {
        if let day {
            Text(verbatim: Planning.shortDay(day, today: today)).font(Theme.openSans(13)).foregroundStyle(Theme.planText).lineLimit(1)
        } else {
            Text(verbatim: none).font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary).lineLimit(1)
        }
    }
}

/// A deadline in a column: its day, and beside it how it stands ("8 days late" in red).
struct PlanDueText: View {
    let deadline: String?
    let today: String
    let isDone: Bool

    var body: some View {
        if let deadline {
            let note = Planning.dueNote(deadline, today: today, isDone: isDone)
            HStack(spacing: 6) {
                Text(verbatim: Planning.shortDay(deadline, today: today)).foregroundStyle(Theme.planText)
                if note.tone == .late { Text(verbatim: note.text).foregroundStyle(PlanColors.late) }
            }
            .font(Theme.openSans(13)).lineLimit(1)
        } else {
            Text(verbatim: "No deadline").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
        }
    }
}

enum PlanColors {
    /// Late: a soft red that reads on the dark page.
    static let late = Color(red: 0.96, green: 0.45, blue: 0.45)
}

/// The groups folded in a list, kept while the screen shows.
struct FoldedGroups {
    private var folded: Set<String> = []
    func isOpen(_ key: String) -> Bool { !folded.contains(key) }
    mutating func toggle(_ key: String) { if folded.contains(key) { folded.remove(key) } else { folded.insert(key) } }
}

/// Nothing to show in a list.
struct PlanEmpty: View {
    let text: String
    var body: some View { SmithText(text, .detail).padding(.vertical, Theme.Space.large) }
}

/// The page's New button: filled in the accent, as Chronicles' are ("New goal").
struct PlanNewPill: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                Text(verbatim: title).font(Theme.openSans(13, .semibold))
            }
            .foregroundStyle(Theme.planButtonText)
            .padding(.horizontal, 14).frame(height: 34)
            .background(Theme.planAccent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.tap)
    }
}

/// A milestone's diamond as a tick: reached, or not yet. Shows the change at once, saved after.
struct MilestoneTick: View {
    @Environment(AppModel.self) private var app
    let milestone: Milestone
    var size: CGFloat = 11
    @State private var pendingDone: Bool?

    var body: some View {
        let stored = milestone.status == "completed"
        let isDone = pendingDone ?? stored
        Button {
            let wanted = !isDone
            pendingDone = wanted
            Task {
                _ = await app.chronicles.editPlanEntry(milestone.id, kind: .milestone,
                                                       fields: PlanningEdits.milestoneStatusFields(wanted ? "completed" : "not_started"))
                pendingDone = nil
            }
        } label: {
            MilestoneMark(isDone: isDone, size: size).frame(width: 28, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .disabled(!app.chronicles.isUnlocked || pendingDone != nil)
        .accessibilityLabel(isDone ? "Mark “\(milestone.title)” not reached" : "Mark “\(milestone.title)” reached")
    }
}

/// "+ Add a milestone" at the foot of what's under a goal (or a milestone, or a day).
struct PlanAddRow: View {
    let title: String
    var indent = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                Text(verbatim: title).font(Theme.openSans(13, .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.planAccent)
            .padding(.leading, 14 + CGFloat(indent) * 26 + 6).padding(.trailing, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
    }
}

/// Quick changes from a row's menu, saved straight to Chronicles.
@MainActor
enum PlanQuickEdit {
    static func setGoalStatus(_ goal: Goal, _ status: String, app: AppModel) {
        Task { _ = await app.chronicles.editPlanEntry(goal.id, kind: .goal, fields: ["goalStatus": .string(status)]) }
    }

    /// A task planned for a day (nil: off the calendar), its time kept only when it stays on that day.
    static func planTask(_ task: PlanTask, on day: String?, app: AppModel) {
        var fields: [String: JSONValue] = ["scheduledDate": .string(day ?? "")]
        if day == nil { fields["scheduledTime"] = "" }
        Task { _ = await app.chronicles.editPlanEntry(task.id, kind: .task, fields: fields) }
    }

    static func setPriority(_ task: PlanTask, _ priority: String, app: AppModel) {
        Task { _ = await app.chronicles.editPlanEntry(task.id, kind: .task, fields: ["priority": .string(priority)]) }
    }
}
