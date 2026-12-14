import SwiftUI
import SmithCore

/// Planning's first view: their vision, then a tile for each area of life with the photo chosen for
/// it in Chronicles. An area opens to its own vision, its goals with how far each has got, and its
/// tasks this week (beneath the tile on a phone, beneath the row of tiles on a wide screen).
struct PlanningVisionTab: View {
    @Environment(AppModel.self) private var app
    let board: PlanningBoard
    let width: CGFloat
    /// Opens the Goals view.
    let onShowGoals: () -> Void
    @State private var openArea: String?

    private var columnCount: Int { width >= PlanningScreen.wideFrom ? 3 : 1 }

    /// The areas: those with a goal, or made on Planning's Vision page, in their order.
    private var areas: [VisionArea] {
        let listed = board.snapshot.vision.areas
        let named = board.areaNames.map { name in listed.first { $0.name == name } ?? VisionArea(name: name, vision: nil) }
        return named.filter { area in
            area.shown == true || board.goals.contains { $0.category?.caseInsensitiveCompare(area.name) == .orderedSame }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            PlanControls {
                PlanPill(title: "New area") { app.openPlanItem = .newArea }
                PlanNewPill(title: "New goal") { app.openPlanItem = .goal(id: nil, area: openArea) }
            }
            visionCard
            if areas.isEmpty {
                PlanEmpty(text: "No areas yet. Give a goal an area, or press New area.")
            } else if columnCount == 1 {
                VStack(spacing: Theme.Space.medium) {
                    ForEach(areas, id: \.name) { area in
                        tile(area, height: 96)
                        if openArea == area.name { AreaDetail(board: board, area: area, onShowGoals: onShowGoals) }
                    }
                }
            } else {
                let rows = stride(from: 0, to: areas.count, by: columnCount).map { Array(areas[$0..<min($0 + columnCount, areas.count)]) }
                VStack(alignment: .leading, spacing: Theme.Space.large) {
                    ForEach(rows, id: \.first?.name) { row in
                        HStack(spacing: Theme.Space.large) {
                            ForEach(row, id: \.name) { tile($0, height: 124) }
                            ForEach(0..<(columnCount - row.count), id: \.self) { _ in Color.clear.frame(height: 1) }
                        }
                        if let area = row.first(where: { $0.name == openArea }) {
                            AreaDetail(board: board, area: area, onShowGoals: onShowGoals)
                        }
                    }
                }
            }
        }
    }

    /// "YOUR VISION", then their words in thin italic. Opens to write or change it.
    private var visionCard: some View {
        Button { app.openPlanItem = .vision } label: {
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                HStack {
                    Text(verbatim: "YOUR VISION").font(Theme.openSans(11, .semibold)).tracking(0.8).foregroundStyle(Theme.planSecondary)
                    Spacer()
                    Image(systemName: "pencil").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.planSecondary)
                }
                if let vision = board.snapshot.vision.overall {
                    Text(verbatim: vision).font(Theme.workSans(17, .light).italic()).foregroundStyle(Theme.planText)
                        .lineSpacing(7).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                } else {
                    SmithText("Where do you want your life to go? Tap to write your vision.", .detail)
                }
            }
            .padding(Theme.Space.extraLarge)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.tap)
        .accessibilityHint("Opens your vision to change")
    }

    /// An area's menu: its photo and vision, its place among the others, and taking it off the page.
    @ViewBuilder private func areaMenu(_ area: VisionArea) -> some View {
        let names = areas.map(\.name)
        let place = names.firstIndex(of: area.name) ?? 0
        Button("Change photo", systemImage: "photo") { app.openPlanItem = .areaPhoto(area.name) }
        Button("Write its vision", systemImage: "pencil") { app.openPlanItem = .areaVision(area.name) }
        Button("Add a goal", systemImage: "flag") { app.openPlanItem = .goal(id: nil, area: area.name) }
        if place > 0 { Button("Move earlier", systemImage: "arrow.up") { move(names, from: place, to: place - 1) } }
        if place < names.count - 1 { Button("Move later", systemImage: "arrow.down") { move(names, from: place, to: place + 1) } }
        // Only one with no goals: one that has goals shows because of them
        if !board.goals.contains(where: { $0.category?.caseInsensitiveCompare(area.name) == .orderedSame }) {
            Button("Take off the Vision page", systemImage: "eye.slash", role: .destructive) {
                let name = area.name
                Task { _ = await app.chronicles.changeVision { PlanningEdits.withArea($0, name, shown: false) } }
            }
        }
    }

    private func move(_ names: [String], from: Int, to: Int) {
        var reordered = names
        reordered.swapAt(from, to)
        let order = reordered
        Task { _ = await app.chronicles.changeVision { PlanningEdits.withAreaOrder($0, order) } }
    }

    private func tile(_ area: VisionArea, height: CGFloat) -> some View {
        let isOpen = openArea == area.name
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) { openArea = isOpen ? nil : area.name }
        } label: {
            AreaPhoto(photoID: area.photo, server: app.store.settings.chroniclesServer ?? ChroniclesConnection.defaultServer)
                .frame(height: height).frame(maxWidth: .infinity)
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom))
                .overlay(alignment: .bottomLeading) {
                    Text(verbatim: area.name).font(Theme.workSans(26, .light)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isOpen ? Theme.planAccent : .clear, lineWidth: 1.5))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.tap)
        .contextMenu { areaMenu(area) }
        .accessibilityLabel(area.name)
        .accessibilityHint(isOpen ? "Closes this area" : "Opens this area’s vision, goals and week")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// An area's photo: the Chronicles wallpaper chosen for it, or the drawn sunrise while it loads,
/// if it can't, or with none chosen.
struct AreaPhoto: View {
    let photoID: String?
    let server: String

    private var address: URL? {
        guard let photoID, let base = URL(string: server), base.scheme == "https" || base.host == "localhost" else { return nil }
        return base.appendingPathComponent("wallpapers").appendingPathComponent("\(photoID).jpg")
    }

    var body: some View {
        ZStack {
            SunriseHero()
            if let address {
                AsyncImage(url: address) { phase in
                    if let photo = phase.image {
                        Color.clear.overlay { photo.resizable().scaledToFill() }.clipped().transition(.opacity)
                    }
                }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// An opened area: its vision, its goals with how far each has got, and its tasks planned or due this week.
private struct AreaDetail: View {
    @Environment(AppModel.self) private var app
    let board: PlanningBoard
    let area: VisionArea
    let onShowGoals: () -> Void

    var body: some View {
        let goals = board.goals.filter { $0.category?.caseInsensitiveCompare(area.name) == .orderedSame && !board.isDone($0) }
        let week = Planning.week(of: board.today)
        let weekTasks = board.tasks.filter { task in
            guard board.goal(of: task)?.category?.caseInsensitiveCompare(area.name) == .orderedSame else { return false }
            let inWeek = { (day: String?) in day.map { $0 >= week[0] && $0 <= week[6] } ?? false }
            return inWeek(task.scheduledDate) || inWeek(task.deadline)
        }
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            HStack(spacing: Theme.Space.small) {
                PlanPill(title: "Change photo") { app.openPlanItem = .areaPhoto(area.name) }
                PlanPill(title: "Add a goal") { app.openPlanItem = .goal(id: nil, area: area.name) }
            }
            section("Vision", action: { app.openPlanItem = .areaVision(area.name) }) {
                Button { app.openPlanItem = .areaVision(area.name) } label: {
                    if let vision = area.vision {
                        Text(verbatim: vision).font(Theme.workSans(16, .light).italic()).foregroundStyle(Theme.planText)
                            .lineSpacing(6).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        SmithText("Add a vision for \(area.name).", .detail).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
            }
            section("Goals", action: onShowGoals) {
                if goals.isEmpty { SmithText("No goals in \(area.name) yet.", .detail) }
                ForEach(goals) { goal in
                    let progress = board.progress(goal)
                    let tasks = progress.tasksTotal
                    let meta = [Planning.weeksLeft(goal.targetDate, today: board.today), tasks > 0 ? "\(tasks) \(tasks == 1 ? "task" : "tasks")" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: goal.title).font(Theme.openSans(15)).foregroundStyle(Theme.planText)
                            Spacer(minLength: 8)
                            Text(verbatim: "\(progress.percent)%").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary).monospacedDigit()
                        }
                        ProgressRule(fraction: Double(progress.percent) / 100, tint: Theme.planAccent)
                        if !meta.isEmpty { Text(verbatim: meta).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary) }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture { app.openPlanItem = .goal(id: goal.id, area: nil) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                }
            }
            section("This week", aside: weekTasks.isEmpty ? nil : "\(weekTasks.filter(board.isDone).count) of \(weekTasks.count) done") {
                if weekTasks.isEmpty { SmithText("Nothing planned this week.", .detail) }
                ForEach(weekTasks) { task in
                    let due = task.deadline.flatMap { $0 >= week[0] && $0 <= week[6] ? $0 : nil }
                    HStack(alignment: .top, spacing: 6) {
                        PlanTaskTick(task: task, size: 20).padding(.top, -6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: task.title).font(Theme.openSans(15))
                                .foregroundStyle(board.isDone(task) ? Theme.planSecondary : Theme.planText)
                                .strikethrough(board.isDone(task), color: Theme.planSecondary)
                            Text(verbatim: board.goal(of: task)?.title ?? due.map { "Due \(Planning.shortDay($0, today: board.today))" } ?? "Task")
                                .font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .modifier(OpensTask(taskID: task.id))
                }
            }
        }
        .padding(Theme.Space.extraLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .transition(.opacity)
    }

    /// A section's label over a line (with a › when it opens elsewhere), and its rows.
    private func section<Rows: View>(_ title: String, aside: String? = nil, action: (() -> Void)? = nil, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(alignment: .firstTextBaseline) {
                Button { action?() } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: title.uppercased()).font(Theme.openSans(11, .semibold)).tracking(0.8)
                        if action != nil { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }
                    }
                    .foregroundStyle(Theme.planSecondary)
                }
                .buttonStyle(.plain)
                .disabled(action == nil)
                Spacer()
                if let aside { Text(verbatim: aside).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary) }
            }
            .padding(.bottom, 4)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider).frame(height: 0.5).offset(y: 4) }
            rows()
        }
    }
}

/// Tapping it opens the task to view and change.
struct OpensTask: ViewModifier {
    @Environment(AppModel.self) private var app
    let taskID: String

    func body(content: Content) -> some View {
        content.contentShape(Rectangle()).onTapGesture { app.openTask = OpenedTask(id: taskID) }
            .accessibilityAddTraits(.isButton).accessibilityHint("Opens the task")
    }
}
