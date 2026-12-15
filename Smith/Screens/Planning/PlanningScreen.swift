import SwiftUI
import SmithCore

/// Planning, as in Chronicles: the vision and its areas, the goals, the milestones, the roadmap,
/// the tasks and the planner, under one title on their wallpaper. Read from Chronicles; a task
/// ticks from here and opens to change, as on Home.
struct PlanningScreen: View {
    enum Tab: String, CaseIterable, Hashable {
        case vision, goals, milestones, roadmap, tasks, planner
        var title: String { rawValue.capitalized }
    }

    @Environment(AppModel.self) private var app
    @State private var tab: Tab
    /// How wide the page's content is: a table's columns, and the planner's week, from `wideFrom` on.
    @State private var contentWidth: CGFloat = 0
    static let wideFrom: CGFloat = 700

    init(initialTab: Tab = .vision) { _tab = State(initialValue: initialTab) }

    var body: some View {
        ScreenTemplate(title: "Planning", showsBack: true, showsWallpaper: true) {
            UnderlineTabBar(tabs: Tab.allCases, selection: $tab) { $0.title }.padding(.top, Theme.Space.small)
        } content: {
            Group {
                if let snapshot = app.store.snapshot {
                    let board = PlanningBoard(snapshot: snapshot, ticker: app.ticker, today: Day.key())
                    let isWide = contentWidth >= Self.wideFrom
                    switch tab {
                    case .vision: PlanningVisionTab(board: board, width: contentWidth) { tab = .goals }
                    case .goals: PlanningGoalsTab(board: board, isWide: isWide)
                    case .milestones: PlanningMilestonesTab(board: board, isWide: isWide)
                    case .roadmap: PlanningRoadmapTab(board: board, isWide: isWide)
                    case .tasks: PlanningTasksTab(board: board, isWide: isWide)
                    case .planner: PlanningPlannerTab(board: board, isWide: isWide)
                    }
                } else {
                    SmithText("Connect to Chronicles, or import an export, to see your plans here.", .detail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
                if abs(newWidth - contentWidth) >= 1 { contentWidth = newWidth }
            }
        }
    }
}

/// A screen's views as words in a row (Planning's six, Finance's five), the chosen one underlined
/// in the accent, a line under them all. Scrolls sideways when they don't fit.
struct UnderlineTabBar<Tab: Hashable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    @Namespace private var mark

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 22) {
                    ForEach(tabs, id: \.self) { tab in
                        let isChosen = selection == tab
                        Button { withAnimation(.easeInOut(duration: 0.2)) { selection = tab } } label: {
                            VStack(spacing: 8) {
                                Text(verbatim: title(tab)).font(Theme.openSans(14, weightValue: isChosen ? 600 : 500))
                                    .foregroundStyle(isChosen ? Theme.planText : Theme.planSecondary)
                                ZStack {
                                    Capsule().fill(.clear).frame(height: 2)
                                    if isChosen { Capsule().fill(Theme.planAccent).frame(height: 2).matchedGeometryEffect(id: "mark", in: mark) }
                                }
                            }
                            .padding(.top, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            Hairline()
        }
    }
}

/// Everything the Planning views read, looked up once per redraw: the goals, milestones and tasks,
/// which belongs to which, their progress, and whether a task is done (a tick made here shows at once).
@MainActor
struct PlanningBoard {
    let snapshot: ChroniclesSnapshot
    let ticker: DayTicker
    let today: String
    let milestonesByGoal: [String: [Milestone]]
    let tasksByGoal: [String: [PlanTask]]
    let tasksByMilestone: [String: [PlanTask]]
    let goalByID: [String: Goal]
    let milestoneByID: [String: Milestone]

    init(snapshot: ChroniclesSnapshot, ticker: DayTicker, today: String) {
        self.snapshot = snapshot; self.ticker = ticker; self.today = today
        milestonesByGoal = Dictionary(grouping: snapshot.milestones.filter { $0.goalID != nil }) { $0.goalID ?? "" }
        let milestones = snapshot.milestones
        tasksByGoal = Dictionary(grouping: snapshot.tasks.compactMap { task in Planning.goalID(of: task, milestones: milestones).map { ($0, task) } }) { $0.0 }
            .mapValues { pairs in pairs.map(\.1) }
        tasksByMilestone = Dictionary(grouping: snapshot.tasks.filter { $0.milestoneID != nil }) { $0.milestoneID ?? "" }
        goalByID = Dictionary(snapshot.goals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        milestoneByID = Dictionary(snapshot.milestones.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var goals: [Goal] { snapshot.goals }
    var milestones: [Milestone] { snapshot.milestones }
    var tasks: [PlanTask] { snapshot.tasks }

    func isDone(_ task: PlanTask) -> Bool { ticker.isDone(task) }
    func isDone(_ goal: Goal) -> Bool { goal.status == "completed" }
    func isDone(_ milestone: Milestone) -> Bool { milestone.status == "completed" }

    func milestones(of goal: Goal) -> [Milestone] { milestonesByGoal[goal.id] ?? [] }
    func tasks(of goal: Goal) -> [PlanTask] { tasksByGoal[goal.id] ?? [] }
    func tasks(of milestone: Milestone) -> [PlanTask] { tasksByMilestone[milestone.id] ?? [] }

    func progress(_ goal: Goal) -> Planning.GoalProgress {
        Planning.goalProgress(goal, milestones: milestones(of: goal), tasks: tasks(of: goal), isDone: isDone)
    }

    /// A milestone's percentage and its tasks done of total ("2 / 3"; "0" with none that count).
    func figures(_ milestone: Milestone) -> (percent: Int, count: String) {
        let progress = Planning.milestoneProgress(milestone, tasks: tasks(of: milestone), isDone: isDone)
        let anyCount = tasks(of: milestone).contains(where: Planning.counts)
        return (progress?.percent ?? 0, progress.map { anyCount ? "\($0.done) / \($0.total)" : "0" } ?? "0")
    }

    /// The area a goal is in, "" for none.
    func area(of goal: Goal?) -> String { goal?.category ?? "" }
    /// The goal a task counts toward.
    func goal(of task: PlanTask) -> Goal? { Planning.goalID(of: task, milestones: milestones).flatMap { goalByID[$0] } }

    /// The areas in their order (Chronicles' list, then any a goal names that isn't on it).
    var areaNames: [String] {
        var names = snapshot.vision.areas.map(\.name)
        for goal in goals { if let category = goal.category, !names.contains(where: { $0.caseInsensitiveCompare(category) == .orderedSame }) { names.append(category) } }
        return names
    }

    /// `items` under each area in the areas' order, those in none last; empty areas left out.
    func byArea<Item>(_ items: [Item], area: (Item) -> String) -> [(area: String, items: [Item])] {
        let names = areaNames
        let rank = { (name: String) in name.isEmpty ? Int.max : names.firstIndex { $0.caseInsensitiveCompare(name) == .orderedSame } ?? names.count }
        let grouped = Dictionary(grouping: items) { item in
            let name = area(item)
            return names.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
        }
        return grouped.keys.sorted { (rank($0), $0) < (rank($1), $1) }.map { ($0, grouped[$0] ?? []) }
    }
}
