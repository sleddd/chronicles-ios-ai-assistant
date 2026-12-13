import SwiftUI
import SmithCore

/// Home: the date, a greeting (with the orb when there is an AI to talk to), a message bar,
/// quick actions, the day's figures, and short versions of the Today tabs. With no AI it is
/// the greeting and the day only: no orb, no introduction, no message bar.
struct DashboardScreen: View {
    @Environment(AppModel.self) private var app
    /// The shopping list chosen in its widget (nil: the newest).
    @State private var shoppingListID: String?
    /// How wide the page is, for one column (a phone) or two (an iPad, a wide window).
    @State private var pageWidth: CGFloat = 0
    /// How far ‹ › has stepped from today's quote.
    @State private var quoteOffset = 0

    var body: some View {
        let overview = app.brain.overviewForDisplay()
        ZStack {
            ScreenBackground()
            ScrollView {
              VStack(spacing: 0) {
                // The greeting sits at the top of their background picture, which fades into the black below
                ZStack(alignment: .top) {
                    WallpaperHero(wallpaperID: app.store.settings.chroniclesWallpaper, server: app.store.settings.chroniclesServer ?? ChroniclesConnection.defaultServer, ownPhoto: app.chronicles.wallpaperPhoto).frame(height: Self.heroHeight)
                    header(overview)
                        .padding(.horizontal, headerMargin).padding(.top, Self.headerTop)
                        .frame(maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: Theme.Space.large) {
                    if let overview {
                        widgets(overview).padding(.top, Theme.Space.large)
                    } else {
                        WidgetPanel { SmithText("Connect to Chronicles to see your day here.", .detail) }
                    }
                    if shows(.quote) {
                        WidgetPanel { QuoteWidget(quote: DailyThought.quote(offset: quoteOffset)) { step in quoteOffset += step } }
                    }
                }
                // The whole width of the screen: on a phone one column, on an iPad or a wide window two
                .padding(.horizontal, pageMargin).padding(.top, Theme.Space.small).padding(.bottom, Theme.Space.huge)
                .frame(maxWidth: .infinity)
                // The whole width of the page, margins included (so the margins can't change which layout it is)
                // Whole points only, so a fraction of a point (a scroll bar coming and going) can't loop the layout
                .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
                    if abs(newWidth - pageWidth) >= 1 { pageWidth = newWidth }
                }
              }
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #else
        .toolbar(.hidden)
        #endif
        .foregroundStyle(Theme.text)
    }

    // MARK: the top

    private func header(_ overview: DayOverview?) -> some View {
        let report = app.weather.report
        return HomeHeader(greeting: Self.greeting(name: app.store.snapshot?.displayName),
                          date: Date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                          weatherIcon: report.map { Self.weatherIcon($0.description) },
                          weather: report.map { "\(Int($0.temperature.rounded()))°" },
                          city: app.weather.placeName) {
            if app.hasAI { TalkOrb(size: HomeHeaderMetrics.orbSize) }
        } besideOrb: {
            if app.hasAI { MuteButton().padding(.leading, MuteButton.gapFromOrb) }
        }
    }

    /// The picture behind the greeting, and how far down the greeting starts (clear of the status bar).
    static let heroHeight: CGFloat = 150
    /// Home's columns by the page's width, the same on the Mac and the iPad: one column below
    /// 1100 points (a window narrower than that, every iPad held upright, which is at most 1032
    /// wide), two from 1100 (an 11-inch iPad on its side, 1180), three from 1300 (a 13-inch iPad
    /// on its side, 1376, or a wide window).
    static let twoColumnWidth: CGFloat = 1100
    static let threeColumnWidth: CGFloat = 1300
    /// From this width on, the header sits in from the edge as the panels do.
    static let wideMarginWidth: CGFloat = 700

    private var columnCount: Int {
        pageWidth >= Self.threeColumnWidth ? 3 : pageWidth >= Self.twoColumnWidth ? 2 : 1
    }

    /// An iPad or a wide window: wider margins.
    private var isWide: Bool { pageWidth >= Self.wideMarginWidth }
    /// Room at the sides of the page: wider on an iPad.
    private var pageMargin: CGFloat { Theme.pageMargin(forWidth: pageWidth) }
    /// The greeting and orb sit further in than the cards: in line with what's inside them on an
    /// iPad, a little in on a phone.
    private var headerMargin: CGFloat { pageMargin + (isWide ? WidgetPanelMetrics.sideInset + 16 : 20) }
    static let headerTop: CGFloat = 56

    /// "Good afternoon, Atlas." by the hour, with their name when Chronicles has one.
    static func greeting(name: String?, at date: Date = Date()) -> String {
        let part: String
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: part = "Morning"
        case 12..<17: part = "Afternoon"
        case 17..<22: part = "Evening"
        default: part = "Night"
        }
        let first = name?.split(separator: " ").first.map(String.init)
        return first.map { "\(part), \($0)." } ?? "Good \(part.lowercased())."
    }

    // MARK: panels

    private func planPanel(_ overview: DayOverview) -> some View {
        let items = DayPlan.items(overview)
        let current = DayPlan.current(in: items)
        let later = items.filter { $0 != current && ($0.start ?? "") > DayPlan.nowText() }
        // The first item is always the highlighted card: what is under way, else what comes next
        let lead = current ?? later.first ?? items.first { $0.start == nil }
        let leadLabel = current != nil ? "Now • \(DayPlan.clock(DayPlan.nowText()))" : "Next • \(lead?.timeText ?? "")"
        // Under it, up to four more: what comes later today first, then what has no time, then
        // what was earlier (so the highlighted item is never shown alone when there is more)
        let untimed = items.filter { $0.start == nil }
        let earlier = items.filter { !later.contains($0) && !untimed.contains($0) }
        let upcoming = (later + untimed + earlier).filter { $0 != lead }.prefix(4)
        var markDone: (() -> Void)?
        if let task = lead?.task, app.ticker.canTick, !app.ticker.isDone(task) { markDone = { app.ticker.setTask(task, done: true) } }
        return TodaysPlanWidget(leadTitle: lead?.title, leadLabel: leadLabel, leadTaskID: lead?.task?.id,
                                focusEndsAt: app.focus.isRunning ? app.focus.endsAt : nil,
                                upcoming: upcoming.map { PlanStop(id: $0.id, time: $0.timeText, title: $0.title, taskID: $0.task?.id) },
                                everyOtherItem: items.filter { $0 != lead }.map { PlanStop(id: $0.id, time: $0.timeText, title: $0.title, taskID: $0.task?.id) },
                                totalCount: items.count,
                                onStartFocus: { if let lead { app.focus.start(for: lead.title) } },
                                onStopFocus: { app.focus.stop() },
                                onMarkDone: markDone,
                                onOpenTask: { app.openTask = OpenedTask(id: $0) },
                                onAddTask: { app.showAddTask = true })
    }

    private func focusPanel(_ overview: DayOverview) -> some View {
        TodaysFocusWidget(priorities: overview.priorityItems, isDone: { app.ticker.isDone($0) }, canTick: app.ticker.canTick,
                          onToggle: { priority in app.ticker.setPriority(priority, done: !app.ticker.isDone(priority)) },
                          onAdd: { text in await app.chronicles.addPriority(text) },
                          onRemove: { priority in Task { await app.chronicles.removePriority(priority) } },
                          onNewList: { await app.chronicles.newPrioritiesList() })
    }

    /// Home's widgets. Today's Plan with Priorities at the top, then Wellness with Meds (each pair two
    /// thirds and one third); then Wins, Habits and Exercise in one column on a phone, and in even
    /// rows of two on an iPad held upright (or a window that wide) or three on an iPad on its side,
    /// each row's widgets the same height; then Menu with the Shopping List (two thirds and one third); then
    /// Recent Entries across the whole width. Each can be switched off in Settings → Home widgets.
    @ViewBuilder private func widgets(_ overview: DayOverview) -> some View {
        let middle: [HomeWidget] = [.wins, .habits, .exercise].filter(shows)
        let columns = columnCount
        VStack(spacing: Theme.Space.large) {
            twoThirdsRow(columns: columns, wide: shows(.plan) ? AnyView(planPanel(overview)) : nil,
                         narrow: shows(.priorities) ? AnyView(focusPanel(overview)) : nil)
            twoThirdsRow(columns: columns, wide: shows(.wellness) ? AnyView(WellnessPanel(wellness: overview.wellness)) : nil,
                         narrow: shows(.meds) ? AnyView(medsCard(overview)) : nil)
            if columns == 1 {
                VStack(spacing: Theme.Space.large) {
                    ForEach(middle) { widget in WidgetPanel { widgetView(widget, overview) } }
                }
            } else {
                // Even rows, in order: the widgets in a row share its height, and a last row that isn't
                // full keeps the same column widths
                let rows = stride(from: 0, to: middle.count, by: columns).map { Array(middle[$0..<min($0 + columns, middle.count)]) }
                ForEach(rows, id: \.self) { row in
                    EqualHeightRow(shares: Array(repeating: 1, count: columns), spacing: Theme.Space.large) {
                        ForEach(row) { widget in WidgetPanel { widgetView(widget, overview) } }
                    }
                }
            }
            twoThirdsRow(columns: columns, wide: shows(.menu) ? AnyView(menuWidget) : nil,
                         narrow: shows(.shopping) ? AnyView(shoppingWidget(overview)) : nil)
            if shows(.recent), app.hasAI, !app.store.aboutYou.facts.isEmpty { WidgetPanel { recentEntriesWidget } }
        }
    }

    /// Two widgets sharing a row: side by side where there's room (the first two thirds of the
    /// width, the second one third, the same height), one under the other on a phone, and either
    /// alone across the whole width. Today's Plan with Priorities, Wellness with Meds, and Menu with
    /// the Shopping List just above Recent Entries.
    @ViewBuilder private func twoThirdsRow(columns: Int, wide: AnyView?, narrow: AnyView?) -> some View {
        if let wide, let narrow, columns > 1 {
            EqualHeightRow(shares: [2, 1], spacing: Theme.Space.large) {
                WidgetPanel { wide }
                WidgetPanel { narrow }
            }
        } else {
            if let wide { WidgetPanel { wide } }
            if let narrow { WidgetPanel { narrow } }
        }
    }

    @ViewBuilder private func widgetView(_ widget: HomeWidget, _ overview: DayOverview) -> some View {
        switch widget {
        case .wins: winsWidget(overview)
        case .habits: habitsWidget(overview)
        case .exercise: exerciseWidget(overview)
        case .plan, .priorities, .wellness, .meds, .menu, .shopping, .recent, .quote: EmptyView()
        }
    }

    private func shows(_ widget: HomeWidget) -> Bool { !app.store.settings.hiddenHomeWidgets.contains(widget.rawValue) }

    private func exerciseWidget(_ overview: DayOverview) -> some View {
        let sessions = overview.exercise.map { slot in
            let minutes = slot.routine.minutes > 0 ? " · \(slot.routine.minutes) min" : ""
            return ExerciseRowModel(id: slot.key, name: slot.routine.name, detail: DayPlan.clock(slot.time) + minutes, isDone: app.ticker.isDone(slot))
        }
        return ExerciseWidget(sessions: sessions, canTick: app.ticker.canTick,
                              onToggle: { key in if let slot = overview.exercise.first(where: { $0.key == key }) { app.ticker.setExercise(slot, done: !app.ticker.isDone(slot)) } },
                              onOpen: { app.go(to: .health) })
    }

    /// Today's planned meals, else the next day in the coming two weeks that has any.
    private var menuWidget: some View {
        let days = app.store.snapshot?.menuDays ?? [:]
        let today = Day.key()
        let next = (0...14).lazy.map { Day.addDays(today, $0) }.first { !(days[$0] ?? []).isEmpty }
        let title: String? = next.map { day in
            if day == today { return "Today" }
            if day == Day.addDays(today, 1) { return "Tomorrow" }
            return Self.dayFormatter.date(from: day).map { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } ?? day
        }
        return MenuWidget(dayTitle: title, meals: next.flatMap { days[$0] } ?? [])
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"; formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private func winsWidget(_ overview: DayOverview) -> some View {
        WinsWidget(wins: overview.wins.map { (id: $0.id, text: $0.text) },
                   onAdd: { text in await app.chronicles.addWin(text) ? nil : (app.chronicles.lastError ?? "That didn’t save.") },
                   onRemove: { winID in Task { await app.chronicles.removeWin(winID) } },
                   onNewList: { await app.chronicles.newWinsList() })
    }

    private func habitsWidget(_ overview: DayOverview) -> some View {
        let today = Day.key()
        let rows = overview.habits.map { habit -> HabitRowModel in
            let isDoneToday = app.ticker.count(habit) >= habit.target
            // The three days before today from the habit's log, then today as it stands here
            let record = app.store.snapshot?.habits.first { $0.id == habit.id }
            let dailyTarget = record.map { $0.targetPeriod == "day" ? max(1, $0.targetCount) : 1 } ?? 1
            let earlier = (1...3).reversed().map { daysBack in (record?.count(on: Day.addDays(today, -daysBack)) ?? 0) >= dailyTarget }
            return HabitRowModel(id: habit.id, name: habit.name, isDoneToday: isDoneToday, recentDays: earlier + [isDoneToday])
        }
        return HabitsWidget(habits: rows, canTick: app.ticker.canTick,
                            onToggle: { habitID in if let habit = overview.habits.first(where: { $0.id == habitID }) { app.ticker.toggleHabit(habit) } })
    }

    /// The doses still to come (with any already ticked at the first of those times, so a tick can be
    /// taken back), and every dose today for when the list is opened.
    private func medsCard(_ overview: DayOverview) -> some View {
        let doses = overview.doses.sorted { $0.time < $1.time }
        let firstTime = doses.first { !app.ticker.isTaken($0) }?.time
        let upcoming = firstTime.map { first in doses.filter { dose in dose.time == first || (dose.time > first && !app.ticker.isTaken(dose)) } } ?? []
        return MedsWidget(upcoming: upcoming.map { DoseRowModel.of($0, app: app) }, allToday: doses.map { DoseRowModel.of($0, app: app) },
                          canTick: app.ticker.canTick,
                          onToggle: { key in
                              if let dose = doses.first(where: { DayTicker.doseKey($0) == key }) { app.ticker.setTaken(dose, taken: !app.ticker.isTaken(dose)) }
                          })
    }

    private func shoppingWidget(_ overview: DayOverview) -> some View {
        let lists = overview.shoppingLists
        let list = lists.first { $0.entryID == shoppingListID } ?? lists.first
        let items = (list?.items ?? []).map { (id: $0.id, name: $0.name, isGot: app.ticker.isGot($0)) }
        return ShoppingWidget(title: "Lists", items: items, canTick: app.ticker.canTick,
                              lists: lists.map { (id: $0.entryID, title: $0.title) }, chosenListID: list?.entryID,
                              onChooseList: { shoppingListID = $0 },
                              onToggle: { itemID in
                                  if let list, let item = list.items.first(where: { $0.id == itemID }) {
                                      app.ticker.setGot(item, onList: list.entryID, got: !app.ticker.isGot(item))
                                  }
                              },
                              onAdd: list.map { list in
                                  { name in await app.chronicles.addShoppingItem(name, toList: list.entryID) ? nil : (app.chronicles.lastError ?? "That didn’t save.") }
                              },
                              onRemove: { itemID in if let list { Task { await app.chronicles.removeShoppingItem(itemID, fromList: list.entryID) } } })
    }

    // MARK: recent memories

    private var recentEntriesWidget: some View {
        let facts = app.store.aboutYou.facts.sorted { $0.updatedAt > $1.updatedAt }.prefix(3)
        // The AI Memory topic's own icon in Chronicles (they live there), a brain when it has none
        let snapshot = app.store.snapshot
        let memoryTopicID = snapshot?.topics.first { SmithTopics.which($0.value) == SmithTopics.aiMemory }?.key
        let topicSymbol = TopicIcons.symbol(for: memoryTopicID.flatMap { snapshot?.topicIcons?[$0] } ?? SmithTopics.icon(for: SmithTopics.aiMemory))
        let entries = facts.map { fact in
            RecentEntryModel(id: fact.id.uuidString, label: "AI MEMORY  •  " + fact.updatedAt.formatted(date: .omitted, time: .shortened), text: fact.text,
                             topicIcon: topicSymbol)
        }
        return RecentEntriesWidget(entries: entries, onOpen: { app.go(to: .journal) }, onOpenEntry: { app.go(to: .more, route: .context) })
    }

    /// A symbol for a weather description in words.
    static func weatherIcon(_ description: String) -> String {
        let words = description.lowercased()
        if words.contains("thunder") { return "cloud.bolt" }
        if words.contains("snow") { return "cloud.snow" }
        if words.contains("rain") || words.contains("drizzle") || words.contains("shower") { return "cloud.rain" }
        if words.contains("fog") { return "cloud.fog" }
        if words.contains("partly") || words.contains("mainly clear") { return "cloud.sun" }
        if words.contains("cloud") || words.contains("overcast") { return "cloud" }
        return "sun.max"
    }
}
