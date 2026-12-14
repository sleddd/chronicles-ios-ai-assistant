import SwiftUI
import SmithCore

/// The roadmap: goals as bars on a timeline, by area, each opening to its milestones' bars. A bar
/// runs from its start (else the day it was made) to its target date; with no target date it is
/// short and dashed. A line marks today. The names stay put; on a phone the timeline scrolls sideways.
/// A bar drags to move it, its ends to stretch it, and opens when tapped, as does a name.
struct PlanningRoadmapTab: View {
    @Environment(AppModel.self) private var app
    let board: PlanningBoard
    let isWide: Bool
    @State private var scale = Planning.TimelineScale.year
    @State private var windowStart: String?
    @State private var openGoals: Set<String> = []
    @State private var availableWidth: CGFloat = 0
    /// The bar being dragged: which, by what, and how far so far.
    @State private var dragging: (barID: String, part: PlanningEdits.BarDrag, distance: CGFloat)?
    /// Bars dropped and still saving: where they were put.
    @State private var placed: [String: (startOn: String?, targetDate: String?)] = [:]

    /// What a bar stands for: a goal or a milestone, and its dates as Chronicles has them.
    private struct BarItem {
        let id: String
        let kind: PlanEntryKind
        let title: String
        let startOn: String?
        let targetDate: String?
        let createdDay: String?
    }

    private enum Line: Identifiable {
        case area(String)
        case goal(Goal)
        case milestone(Milestone)
        var id: String {
            switch self { case .area(let name): "area:\(name)"; case .goal(let goal): "goal:\(goal.id)"; case .milestone(let milestone): "milestone:\(milestone.id)" }
        }
        var height: CGFloat {
            switch self { case .area: 36; case .goal: 46; case .milestone: 38 }
        }
    }

    private var window: Planning.TimelineWindow {
        Planning.timelineWindow(scale, start: windowStart ?? Planning.defaultStart(scale, today: board.today))
    }
    private var labelWidth: CGFloat { isWide ? 220 : 124 }
    private static let headerHeight: CGFloat = 30

    var body: some View {
        let window = window
        let ticks = Planning.timelineTicks(scale, window: window)
        // Wide: the timeline fills the room; a phone gives each column room to read and scrolls
        let trackWidth = max(availableWidth - labelWidth, isWide ? 0 : CGFloat(ticks.count) * 48)
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            PlanControls {
                PlanNewPill(title: "New goal") { app.openPlanItem = .goal(id: nil, area: nil) }
                PlanMenuPill(choices: Planning.TimelineScale.allCases, selection: $scale) { $0.title }
                PlanStepper(label: Planning.windowLabel(window),
                            onBack: { windowStart = Planning.addMonths(window.from, -scale.step) },
                            onForward: { windowStart = Planning.addMonths(window.from, scale.step) })
                PlanPill(title: "Today") { windowStart = nil }
            }
            .onChange(of: scale) { windowStart = nil }
            let lines = lines
            if lines.isEmpty {
                PlanEmpty(text: "No goals yet. Press New goal to set your first.")
            } else {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: Self.headerHeight)
                        ForEach(lines) { line in label(line).frame(height: line.height) }
                    }
                    .frame(width: labelWidth)
                    let timeline = VStack(alignment: .leading, spacing: 0) {
                        tickLabels(ticks, width: trackWidth).frame(height: Self.headerHeight)
                        ForEach(lines) { line in track(line, window: window, width: trackWidth).frame(height: line.height) }
                    }
                    .frame(width: trackWidth, alignment: .leading)
                    .background(alignment: .topLeading) { columnLines(ticks, window: window, width: trackWidth) }
                    // Wide, it fits as it is; a phone scrolls it sideways under the names
                    if isWide {
                        timeline
                    } else {
                        ScrollView(.horizontal) { timeline }.scrollIndicators(.hidden)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
            if abs(newWidth - availableWidth) >= 1 { availableWidth = newWidth }
        }
    }

    /// The rows top to bottom: each area's name, its goals, and the milestones of those opened.
    private var lines: [Line] {
        board.byArea(board.goals) { board.area(of: $0) }.flatMap { group -> [Line] in
            [.area(group.area.isEmpty ? "No area" : group.area)] + group.items.flatMap { goal -> [Line] in
                [.goal(goal)] + (openGoals.contains(goal.id) ? board.milestones(of: goal).map(Line.milestone) : [])
            }
        }
    }

    @ViewBuilder private func label(_ line: Line) -> some View {
        switch line {
        case .area(let name):
            Text(verbatim: name).font(Theme.workSans(15)).foregroundStyle(Theme.planText).lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.bottom, 6)
        case .goal(let goal):
            let hasMilestones = !board.milestones(of: goal).isEmpty
            HStack(spacing: 0) {
                PlanDisclosure(isOpen: openGoals.contains(goal.id), isHidden: !hasMilestones, title: goal.title) { toggle(goal.id) }
                    .frame(width: 20)
                Text(verbatim: goal.title).font(Theme.openSans(isWide ? 13 : 12)).foregroundStyle(board.isDone(goal) ? Theme.planSecondary : Theme.planText)
                    .lineLimit(2).padding(.trailing, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { app.openPlanItem = .goal(id: goal.id, area: nil) }
                    .accessibilityAddTraits(.isButton)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        case .milestone(let milestone):
            HStack(spacing: 4) {
                MilestoneMark(isDone: board.isDone(milestone), size: 8)
                Text(verbatim: milestone.title).font(Theme.openSans(isWide ? 12 : 11)).foregroundStyle(Theme.planSecondary).lineLimit(2)
            }
            .padding(.leading, 20).padding(.trailing, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { app.openPlanItem = .milestone(id: milestone.id, goalID: nil) }
            .accessibilityAddTraits(.isButton)
        }
    }

    @ViewBuilder private func track(_ line: Line, window: Planning.TimelineWindow, width: CGFloat) -> some View {
        switch line {
        case .area: Rectangle().fill(Theme.planDivider.opacity(0.5)).frame(height: 0.5).frame(maxHeight: .infinity, alignment: .bottom)
        case .goal(let goal):
            bar(BarItem(id: goal.id, kind: .goal, title: goal.title, startOn: goal.startOn, targetDate: goal.targetDate, createdDay: goal.createdDay),
                window: window, width: width, height: 10, opacity: board.isDone(goal) ? 0.35 : 0.9, showsDate: true)
        case .milestone(let milestone):
            bar(BarItem(id: milestone.id, kind: .milestone, title: milestone.title, startOn: milestone.startOn, targetDate: milestone.targetDate,
                        createdDay: milestone.createdDay),
                window: window, width: width, height: 6, opacity: board.isDone(milestone) ? 0.3 : 0.55, showsDate: false)
        }
    }

    /// A bar's dates as they show: where it was dropped while that saves, and where it's being dragged.
    private func shownDates(_ item: BarItem, dayWidth: CGFloat) -> (start: String, end: String?) {
        var (startOn, targetDate) = placed[item.id] ?? (item.startOn, item.targetDate)
        if let dragging, dragging.barID == item.id,
           let moved = PlanningEdits.dragged(startOn: startOn, targetDate: targetDate, createdDay: item.createdDay, today: board.today,
                                             by: Int((dragging.distance / dayWidth).rounded()), dragging.part) {
            (startOn, targetDate) = (moved.startOn, moved.targetDate)
        }
        return Planning.barDates(startOn: startOn, targetDate: targetDate, createdDay: item.createdDay, today: board.today)
    }

    /// A bar where it falls in the window (cut at its edges), its target date after it on a wide screen.
    /// Its middle drags it along, its ends stretch it, a tap opens it.
    @ViewBuilder private func bar(_ item: BarItem, window: Planning.TimelineWindow, width: CGFloat,
                                  height: CGFloat, opacity: Double, showsDate: Bool) -> some View {
        let dayWidth = width / CGFloat(max(1, window.days))
        let dates = shownDates(item, dayWidth: dayWidth)
        if let span = Planning.barSpan(start: dates.start, end: dates.end, window: window) {
            let left = span.left * width
            let length = max(height, span.width * width)
            let shape = RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            let isDragged = dragging?.barID == item.id || placed[item.id] != nil
            ZStack(alignment: .leading) {
                Group {
                    if span.isOpen {
                        shape.stroke(Theme.planAccent.opacity(opacity), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    } else {
                        shape.fill(Theme.planAccent.opacity(isDragged ? 1 : opacity))
                    }
                }
                .frame(width: length, height: height)
                .frame(width: length, height: 26)
                .contentShape(Rectangle())
                .onTapGesture { open(item) }
                .gesture(barDrag(item, .move, dayWidth: dayWidth))
                .offset(x: left)
                if !span.cutAtStart { handle(item, .start, dayWidth: dayWidth).offset(x: left - 7) }
                if !span.cutAtEnd { handle(item, .end, dayWidth: dayWidth).offset(x: left + length - 7) }
                if isWide && showsDate || isDragged, let end = dates.end, !span.cutAtEnd, left + length + 90 < width {
                    Text(verbatim: Planning.shortDay(end, today: board.today)).font(Theme.openSans(11))
                        .foregroundStyle(isDragged ? Theme.planText : Theme.planSecondary)
                        .fixedSize().offset(x: left + length + 10).allowsHitTesting(false)
                }
            }
            .frame(width: width, height: 40, alignment: .leading)
            .frame(maxHeight: .infinity)
            .accessibilityElement()
            .accessibilityLabel(item.title)
            .accessibilityValue(dates.end.map { "From \(Planning.shortDay(dates.start, today: board.today)) to \(Planning.shortDay($0, today: board.today))" }
                                ?? "From \(Planning.shortDay(dates.start, today: board.today)), no target date")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(item) }
            .accessibilityAction(named: "A week later") { save(item, part: .move, days: 7) }
            .accessibilityAction(named: "A week earlier") { save(item, part: .move, days: -7) }
        } else {
            Color.clear
        }
    }

    /// The grip at one end of a bar: drags that end.
    private func handle(_ item: BarItem, _ part: PlanningEdits.BarDrag, dayWidth: CGFloat) -> some View {
        Color.clear.frame(width: 14, height: 26)
            .contentShape(Rectangle())
            .gesture(barDrag(item, part, dayWidth: dayWidth))
            #if os(macOS)
            .pointerStyle(.columnResize)
            #endif
            .accessibilityHidden(true)
    }

    private func barDrag(_ item: BarItem, _ part: PlanningEdits.BarDrag, dayWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in dragging = (item.id, part, value.translation.width) }
            .onEnded { value in
                dragging = nil
                save(item, part: part, days: Int((value.translation.width / dayWidth).rounded()))
            }
    }

    /// A bar dropped: shown where it was put at once, saved in Chronicles after.
    private func save(_ item: BarItem, part: PlanningEdits.BarDrag, days: Int) {
        let (startOn, targetDate) = placed[item.id] ?? (item.startOn, item.targetDate)
        guard let moved = PlanningEdits.dragged(startOn: startOn, targetDate: targetDate, createdDay: item.createdDay, today: board.today,
                                                by: days, part) else { return }
        placed[item.id] = (moved.startOn, moved.targetDate)
        Task {
            _ = await app.chronicles.editPlanEntry(item.id, kind: item.kind,
                                                   fields: ["startOn": .string(moved.startOn), "targetDate": .string(moved.targetDate ?? "")])
            placed[item.id] = nil
        }
    }

    private func open(_ item: BarItem) {
        app.openPlanItem = item.kind == .goal ? .goal(id: item.id, area: nil) : .milestone(id: item.id, goalID: nil)
    }

    /// The months (or weeks) across the top. On a phone's long year, every other name, so they fit.
    private func tickLabels(_ ticks: [Planning.TimelineTick], width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(ticks.enumerated()), id: \.offset) { index, tick in
                if tick.width * width >= 34 || index % 2 == 0 || tick.startsYear {
                    Text(verbatim: tick.label).font(Theme.openSans(11)).foregroundStyle(tick.startsYear ? Theme.planText : Theme.planSecondary)
                        .fixedSize().offset(x: tick.left * width + 4, y: 6)
                }
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    /// A faint line where each column starts (stronger where a year does), and today's line in the accent.
    private func columnLines(_ ticks: [Planning.TimelineTick], window: Planning.TimelineWindow, width: CGFloat) -> some View {
        let todayFraction = Planning.fraction(board.today, in: window)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(ticks.enumerated()), id: \.offset) { _, tick in
                Rectangle().fill(tick.startsYear ? Theme.planDivider : Theme.planDivider.opacity(0.45)).frame(width: 0.5)
                    .offset(x: tick.left * width)
            }
            if todayFraction >= 0 && todayFraction <= 1 {
                Rectangle().fill(Theme.planAccent).frame(width: 1.5).offset(x: todayFraction * width)
                Circle().fill(Theme.planAccent).frame(width: 7, height: 7).offset(x: todayFraction * width - 2.75, y: Self.headerHeight - 4)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func toggle(_ goalID: String) {
        withAnimation(.easeInOut(duration: 0.2)) { if openGoals.contains(goalID) { openGoals.remove(goalID) } else { openGoals.insert(goalID) } }
    }
}
