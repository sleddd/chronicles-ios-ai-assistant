import SwiftUI
import Charts
import SmithCore

/// The Health tab, as Chronicles' Health pages look: Meals (a day's totals, its macro split and
/// what was logged, and the days before), Exercise (today's schedule, your schedule, and history),
/// Symptoms, Med list, Med history, Allergies, and Reports. Read from the entries Smith holds;
/// each entry opens in the quick entry's form to edit.
struct HealthScreen: View {
    enum Tab: String, CaseIterable {
        case meals, exercise, symptoms, medList, medHistory, allergies, reports
        var title: String {
            switch self {
            case .meals: "Meals"; case .exercise: "Exercise"; case .symptoms: "Symptoms"; case .medList: "Med list"
            case .medHistory: "Med history"; case .allergies: "Allergies"; case .reports: "Reports"
            }
        }
    }
    enum ExerciseView: String, CaseIterable { case schedule, history
        var title: String { rawValue.capitalized }
    }
    enum ReportWindow: Int, CaseIterable { case week = 7, month = 30, year = 365
        var title: String { switch self { case .week: "Week"; case .month: "30 days"; case .year: "Year" } }
    }

    @Environment(AppModel.self) private var app
    @State private var tab = Tab.meals
    @State private var entries: [LiveEntry] = []
    @State private var topicNames: [Int: String] = [:]
    /// What the entries say, read once each time they are loaded rather than on every redraw
    /// (each letter typed in a search would read them all again).
    @State private var records = HealthRecords()
    @State private var editing: JournalScreen.EditedEntry?
    @State private var mealDay = Day.key()
    @State private var mealWindow = 30
    @State private var exerciseView = ExerciseView.schedule
    @State private var period = HealthLibrary.Period.thisMonth
    @State private var reportWindow = ReportWindow.month
    @State private var search = ""
    @State private var openedRow: String?
    @State private var contentWidth: CGFloat = 0
    private var isWide: Bool { contentWidth >= 860 }
    /// The room between a tab's parts, and around the cards side by side.
    static let partSpacing: CGFloat = 28

    var body: some View {
        ScreenTemplate(title: "Health", showsWallpaper: true) {
            UnderlineTabs(tabs: Tab.allCases, selection: $tab, title: { $0.title })
                .padding(.top, 10).padding(.bottom, 8)
        } content: {
            // More room between the parts (headings, controls, cards) than a plain page has
            VStack(alignment: .leading, spacing: Self.partSpacing) {
                if !app.chronicles.isUnlocked {
                    SmithText("Unlock Smith to see your health.", .detail)
                } else {
                    switch tab {
                    case .meals: meals
                    case .exercise: exercise
                    case .symptoms: symptoms
                    case .medList: listed(records.medications, kind: .medication, adds: "New medication", empty: "No medications yet.")
                    case .medHistory: medHistory
                    case .allergies: listed(records.allergies, kind: .allergy, adds: "New allergy", empty: "No allergies yet.")
                    case .reports: reports
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
                if abs(newWidth - contentWidth) >= 1 { contentWidth = newWidth }
            }
        }
        .task(id: app.chronicles.lastSync) {
            let journal = await app.chronicles.journal()
            entries = journal.entries; topicNames = journal.topics
            records = HealthRecords(entries: journal.entries, topics: journal.topics)
        }
        .onChange(of: tab) { search = ""; openedRow = nil }
        .sheet(item: $editing) { edited in EntryEditorView(editing: edited.entry).smithSheet().environment(app) }
    }

    private var today: String { Day.key() }
    private func open(_ entryID: Int) { if let entry = entries.first(where: { $0.id == entryID }) { editing = .init(entry: entry) } }
    private func hasTopic(_ kind: EntryKind) -> Bool { topicNames.values.contains { EntryKind.of(topicName: $0) == kind } }

    /// Opens the quick entry on a topic.
    private func add(_ kind: EntryKind) {
        if let topicID = topicNames.first(where: { EntryKind.of(topicName: $0.value) == kind })?.key { app.entryDraft = EntryDraft(topicID: topicID) }
        app.showEntryEditor = true
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(verbatim: title).font(Theme.workSans(30, .light)).foregroundStyle(Theme.planText)
    }

    /// A section's title, with Print and a button at the right.
    private func sectionHeader(_ title: String, button: String? = nil, action: @escaping () -> Void = {}, print: (() -> Void)? = nil) -> some View {
        HStack(spacing: 12) {
            sectionTitle(title)
            Spacer()
            if let print { printButton(print) }
            if let button { OutlinePillButton(title: button, action: action) }
        }
        .padding(.top, 14)
    }

    /// Print, as Chronicles' Health pages have it.
    private func printButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Print", systemImage: "printer").font(Theme.openSans(15, weightValue: 500)).foregroundStyle(Theme.planText)
                .padding(.horizontal, 16).frame(height: 40)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 1)).contentShape(Capsule())
        }
        .buttonStyle(.tap)
        .accessibilityLabel("Print")
    }

    /// When a topic isn't there to read, why: kept from AI in Chronicles, or never made.
    private func missingTopic(_ name: String) -> some View {
        Text(verbatim: "Smith can't see a \(name) topic. If you have one in Chronicles, it may be on the “Don't share with AI” list (Chronicles: Settings → In-App AI); while it is, its entries aren't shared with Smith.")
            .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            .chroniclesCard()
    }

    // MARK: meals

    @ViewBuilder private var meals: some View {
        let rows = records.foodRows
        let dayRows = rows.filter { $0.day == mealDay }
        let totals = HealthLibrary.totals(dayRows)
        let navigator = DayNavigator(label: mealDay == today ? "Today" : Self.monthDay(mealDay), canGoForward: mealDay < today,
                                     onBack: { mealDay = Day.addDays(mealDay, -1) }, onForward: { if mealDay < today { mealDay = Day.addDays(mealDay, 1) } })
        // Daily totals where the day was, the day picker beside it
        HStack(alignment: .center) {
            sectionTitle("Daily totals")
            Spacer(minLength: 12)
            navigator
        }
        .padding(.top, 6)
        if !hasTopic(.food) { missingTopic("Meals") }
        let totalsCard = VStack(spacing: 0) {
            ForEach(Array(HealthLibrary.nutrients.filter { !["protein", "carbs", "fat"].contains($0.key) }.enumerated()), id: \.element.key) { index, nutrient in
                if index > 0 { Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1) }
                let total = totals[nutrient.key]
                NutrientTotalRow(label: nutrient.label, value: total.map { HealthLibrary.format($0, key: nutrient.key) } ?? "0",
                                 goal: nutrient.goal.map { "/ \(HealthLibrary.format($0, key: nutrient.key)) \(nutrient.unit)" } ?? nutrient.unit,
                                 fill: nutrient.goal.map { (total ?? 0) / $0 } ?? 0, met: HealthLibrary.goalMet(nutrient, total: total))
            }
        }
        .chroniclesCard(padding: 22)
        let macros = Group {
            if let shares = HealthLibrary.macroShares(totals) { MacroDonut(shares: shares) }
            else {
                VStack(alignment: .leading, spacing: 14) {
                    EntryLabel("Macro distribution")
                    Text(verbatim: "Log meals with protein, carbs and fat to see the day's split.").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                }
            }
        }
        .chroniclesCard(padding: 28)
        if isWide {
            HStack(alignment: .top, spacing: Self.partSpacing) { totalsCard.frame(maxWidth: .infinity); macros.frame(maxWidth: .infinity) }
        } else {
            totalsCard
            macros
        }
        sectionHeader(mealDay == today ? "Logged today" : "Logged \(Self.shortDay(mealDay))", button: "Log a meal") { add(.food) }
        if dayRows.isEmpty {
            Text(verbatim: mealDay == today ? "Nothing logged yet today." : "Nothing logged this day.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            let nutrientColumns = HealthLibrary.nutrients
            let tableRows: [[HealthTable.TableCell]] = dayRows.map { row in
                [HealthTable.TableCell(text: row.item, detail: ([row.meal] + (row.notes.isEmpty ? [] : [row.notes])).joined(separator: " · "))]
                    + nutrientColumns.map { nutrient in
                        HealthTable.TableCell(text: row.values[nutrient.key].map { HealthLibrary.format($0, key: nutrient.key) } ?? "—",
                                              italic: row.estimated.contains(nutrient.key))
                    }
            } + [[HealthTable.TableCell(text: "Day total", bold: true)] + nutrientColumns.map { nutrient in
                HealthTable.TableCell(text: totals[nutrient.key].map { HealthLibrary.format($0, key: nutrient.key) } ?? "—",
                                      accent: HealthLibrary.goalMet(nutrient, total: totals[nutrient.key]), bold: true)
            }]
            HealthTable(columns: ["Item"] + nutrientColumns.map(Self.columnName), rows: tableRows,
                        onRow: { index in if index < dayRows.count { open(dayRows[index].id) } })
                .chroniclesCard(padding: 20)
            Text(verbatim: "Select an item to edit it. Grey italic numbers are AI estimates.").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
        }
        HStack {
            sectionTitle("History")
            Spacer()
            JoinedSegments(choices: [7, 30, 90, 365], selection: $mealWindow) { [7: "7 days", 30: "30 days", 90: "90 days", 365: "Year"][$0] ?? "" }
        }
        .padding(.top, 14)
        let days = HealthLibrary.dailyTotals(rows, days: mealWindow, today: today)
        if days.isEmpty {
            Text(verbatim: "No days logged in this range yet.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            HealthTable(columns: ["Day"] + HealthLibrary.nutrients.map(Self.columnName) + ["Took"],
                        rows: days.map { day in
                            [HealthTable.TableCell(text: Self.shortDay(day.day))]
                                + HealthLibrary.nutrients.map { nutrient in
                                    HealthTable.TableCell(text: day.totals[nutrient.key].map { HealthLibrary.format($0, key: nutrient.key) } ?? "—",
                                                          accent: HealthLibrary.goalMet(nutrient, total: day.totals[nutrient.key]))
                                }
                                + [HealthTable.TableCell(text: day.took.isEmpty ? "—" : day.took, faded: true)]
                        },
                        firstWidth: 140, onRow: { index in mealDay = days[index].day })
                .chroniclesCard(padding: 20)
        }
    }

    static func columnName(_ nutrient: HealthLibrary.Nutrient) -> String {
        let short = ["vitaminD": "Vit D", "vitaminB12": "B12", "vitaminC": "Vit C"][nutrient.key] ?? nutrient.label
        return nutrient.key == "calories" ? short : "\(short) \(nutrient.unit)"
    }

    // MARK: exercise

    @ViewBuilder private var exercise: some View {
        HStack {
            JoinedSegments(choices: ExerciseView.allCases, selection: $exerciseView) { $0.title }
            Spacer()
            OutlinePillButton(title: "Add exercise") { add(.exercise) }
        }
        if !hasTopic(.exercise) { missingTopic("Exercise") }
        switch exerciseView {
        case .schedule: exerciseSchedule
        case .history: exerciseHistory
        }
    }

    @ViewBuilder private var exerciseSchedule: some View {
        let todays = app.brain.overviewForDisplay()?.exercise ?? []
        let scheduleCard = VStack(alignment: .leading, spacing: 0) {
            EntryLabel("Exercise schedule").padding(.bottom, 18)
            Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
            if todays.isEmpty {
                Text(verbatim: "Nothing scheduled today.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).padding(.top, 18)
            }
            ForEach(Array(todays.enumerated()), id: \.element.key) { index, slot in
                if index > 0 { Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1) }
                HStack(spacing: 16) {
                    Button { app.ticker.setExercise(slot, done: !app.ticker.isDone(slot)) } label: {
                        TickCircle(isDone: app.ticker.isDone(slot), size: 22).frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.tap).disabled(!app.ticker.canTick)
                    .accessibilityLabel(app.ticker.isDone(slot) ? "\(slot.routine.name), done" : "\(slot.routine.name), not done")
                    HStack(spacing: 6) {
                        Text(verbatim: slot.routine.name).font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                        if slot.routine.minutes > 0 { Text(verbatim: "· \(slot.routine.minutes) min").font(Theme.openSans(17)).foregroundStyle(Theme.planSecondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: DayPlan.clock(slot.time)).font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary)
                    Button { app.focus.start(for: slot.routine.name, minutes: max(1, slot.routine.minutes)) } label: {
                        Image(systemName: "play").font(.system(size: 13)).foregroundStyle(Theme.planText)
                            .frame(width: 40, height: 40).overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
                    }
                    .buttonStyle(.tap).accessibilityLabel("Start a timer for \(slot.routine.name)")
                }
                .padding(.vertical, 14)
            }
        }
        .chroniclesCard(padding: 28)
        let routines = (app.store.snapshot?.routines ?? []).sorted { ($0.times.first ?? "99", $0.name) < ($1.times.first ?? "99", $1.name) }
        let yourSchedule = VStack(alignment: .leading, spacing: 0) {
            HStack {
                EntryLabel("Your schedule")
                Spacer()
                Text(verbatim: "\(routines.count) active").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
            }
            .padding(.bottom, 18)
            Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
            if routines.isEmpty {
                Text(verbatim: "Nothing scheduled yet. Add exercise to build your schedule.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).padding(.top, 18)
            }
            ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                if index > 0 { Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: routine.name).font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                    Text(verbatim: [routine.itemIDs.isEmpty ? nil : "\(routine.itemIDs.count) exercises", routine.minutes > 0 ? "\(routine.minutes) min" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                    Text(verbatim: ([HealthLibrary.describeDays(routine.days)] + routine.times.map(DayPlan.clock)).joined(separator: " · "))
                        .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                    if !routine.trainingCategory.isEmpty {
                        Text(verbatim: "Counts toward \(routine.trainingCategory)").font(Theme.openSans(14)).foregroundStyle(Theme.planAccent)
                    }
                }
                .padding(.vertical, 14)
            }
        }
        .chroniclesCard(padding: 28)
        if isWide {
            HStack(alignment: .top, spacing: Self.partSpacing) { scheduleCard.frame(maxWidth: .infinity); yourSchedule.frame(maxWidth: .infinity) }
        } else {
            scheduleCard
            yourSchedule
        }
    }

    @ViewBuilder private var exerciseHistory: some View {
        periodControls("Search exercise")
        let range = period.range(today: today)
        let rows = HealthLibrary.exerciseHistory(records.exerciseSessions, from: range.start, to: range.end, search: search)
        summary([("\(rows.map(\.sessions).reduce(0, +))", "sessions"), ("\(rows.count)", "exercises"), (HealthLibrary.duration(rows.map(\.minutes).reduce(0, +)), "")], range: range)
        if rows.isEmpty {
            Text(verbatim: search.isEmpty ? "No exercise logged in this period." : "No exercise matches that search.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            HealthTable(columns: ["Exercise", "Sessions", "Days", "Time", "Distance", "Last done"],
                        rows: rows.map { row in
                            [HealthTable.TableCell(text: row.name, detail: row.detail), .init(text: "\(row.sessions)"), .init(text: "\(row.days)"),
                             .init(text: HealthLibrary.duration(row.minutes)),
                             .init(text: row.miles > 0 ? (row.miles >= 10 ? "\(Int(row.miles.rounded())) mi" : String(format: "%.1f mi", row.miles)) : "—"),
                             .init(text: Self.monthDay(row.last), faded: true)]
                        },
                        firstWidth: 240, columnWidth: 104, onRow: { index in openedRow = openedRow == rows[index].id ? nil : rows[index].id })
                .chroniclesCard(padding: 20)
            if let opened = rows.first(where: { $0.id == openedRow }) {
                occurrences(opened.name, opened.list.map { session in
                    (session.entryID, session.day, [session.time.isEmpty ? nil : DayPlan.clock(session.time), session.minutes > 0 ? "\(Int(session.minutes)) min" : nil,
                                                     session.miles > 0 ? String(format: "%.1f mi", session.miles) : nil].compactMap { $0 }.joined(separator: " · "))
                })
            }
        }
    }

    // MARK: symptoms

    @ViewBuilder private var symptoms: some View {
        let range = period.range(today: today)
        let rows = HealthLibrary.symptomHistory(records.symptomEvents, from: range.start, to: range.end, search: search)
        sectionHeader("Symptoms", button: "Log symptom", action: { add(.symptom) },
                      print: { Printer.print(html: HealthPrint.symptoms(rows, rangeLabel: Self.rangeLabel(range)), title: "Symptoms") })
        if !hasTopic(.symptom) { missingTopic("Symptom") }
        periodControls("Search symptoms")
        summary([("\(rows.map(\.times).reduce(0, +))", "times"), ("\(rows.count)", "symptoms"), ("\(Set(rows.flatMap { $0.events.map(\.day) }).count)", "days")], range: range)
        if rows.isEmpty {
            Text(verbatim: search.isEmpty ? "No symptoms logged in this period." : "No symptoms match that search.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            HealthTable(columns: ["Symptom", "Times", "Days", "Average", "Worst", "Last"],
                        rows: rows.map { row in
                            [HealthTable.TableCell(text: row.name, detail: row.detail), .init(text: "\(row.times)"), .init(text: "\(row.days)"),
                             .init(text: row.average.map { String(format: "%.1f", $0) } ?? "—"),
                             .init(text: row.worst.map { "\($0) · \(KindForms.severityWord($0))" } ?? "—"), .init(text: Self.monthDay(row.last), faded: true)]
                        },
                        firstWidth: 260, columnWidth: 110, onRow: { index in openedRow = openedRow == rows[index].id ? nil : rows[index].id })
                .chroniclesCard(padding: 20)
            if let opened = rows.first(where: { $0.id == openedRow }) {
                occurrences(opened.name, opened.events.map { event in
                    (event.entryID, event.day, [event.time.isEmpty ? nil : DayPlan.clock(event.time), event.severity.map { "\($0) \(KindForms.severityWord($0))" },
                                                 event.minutes.map { "\($0) min" }].compactMap { $0 }.joined(separator: " · "))
                })
            }
        }
    }

    // MARK: med list and allergies

    @ViewBuilder private func listed(_ items: [HealthLibrary.Listed], kind: EntryKind, adds: String, empty: String) -> some View {
        sectionHeader(kind == .medication ? "Medications" : "Allergies", button: adds, action: { add(kind) }, print: {
            let page = kind == .medication ? HealthPrint.medications(entries, topics: topicNames) : HealthPrint.allergies(entries, topics: topicNames)
            Printer.print(html: page, title: kind == .medication ? "Medications" : "Allergies")
        })
        if !hasTopic(kind) { missingTopic(kind == .medication ? "Medication" : "Allergy") }
        if items.isEmpty {
            Text(verbatim: empty).font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            let months = Dictionary(grouping: items, by: { $0.created.formatted(.dateTime.month(.wide).year()) })
            ForEach(months.keys.sorted { (months[$0]?.first?.created ?? .distantPast) > (months[$1]?.first?.created ?? .distantPast) }, id: \.self) { month in
                VStack(alignment: .leading, spacing: 0) {
                    EntryLabel(month).padding(.bottom, 12)
                    ForEach(Array((months[month] ?? []).enumerated()), id: \.element.id) { index, item in
                        Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                        Button { open(item.id) } label: {
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: item.title).font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                                    if !item.details.isEmpty { Text(verbatim: item.details.joined(separator: " · ")).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Text(verbatim: item.created.formatted(.dateTime.month(.abbreviated).day(.twoDigits))).font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                            }
                            .padding(.vertical, 14).contentShape(Rectangle())
                        }
                        .buttonStyle(.tap)
                    }
                }
                .chroniclesCard(padding: 24)
            }
        }
    }

    // MARK: med history

    @ViewBuilder private var medHistory: some View {
        sectionTitle("Med history").padding(.top, 14)
        periodControls("Search medications")
        let range = period.range(today: today)
        let all = HealthLibrary.medicationHistory(app.store.snapshot?.doseLogs ?? [], medications: records.medications,
                                                  all: entries, from: range.start, to: range.end)
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let rows = all.filter { row in words.allSatisfy("\(row.name) \(row.dosage)".lowercased().contains) }
        let skipped = rows.map(\.skipped).reduce(0, +)
        summary([("\(rows.map(\.taken).reduce(0, +))", "doses taken across"), ("\(rows.filter { $0.taken > 0 }.count)", "medications")]
                + (skipped > 0 ? [("\(skipped)", "skipped")] : []), range: range)
        if rows.isEmpty {
            Text(verbatim: search.isEmpty ? "Nothing taken in this period." : "No medications match that search.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            HealthTable(columns: ["Medication", "Taken", "Days", "Skipped", "Last taken"],
                        rows: rows.map { row in
                            [HealthTable.TableCell(text: row.name, detail: row.dosage), .init(text: "\(row.taken)×"), .init(text: "\(row.days)"),
                             .init(text: row.skipped == 0 ? "—" : "\(row.skipped)"), .init(text: row.lastTaken.map(Self.monthDay) ?? "—", faded: true)]
                        },
                        firstWidth: 260, columnWidth: 110, onRow: { index in openedRow = openedRow == rows[index].id ? nil : rows[index].id })
                .chroniclesCard(padding: 20)
            Text(verbatim: "Smith keeps the last 60 days of doses.").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
            if let opened = rows.first(where: { $0.id == openedRow }) {
                VStack(alignment: .leading, spacing: 0) {
                    EntryLabel(opened.name).padding(.bottom, 10)
                    ForEach(Array(opened.doses.enumerated()), id: \.offset) { _, dose in
                        Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                        HStack {
                            Text(verbatim: Self.shortDay(dose.day)).font(Theme.openSans(15)).foregroundStyle(Theme.planText).frame(width: 120, alignment: .leading)
                            Text(verbatim: dose.taken ? (dose.time.isEmpty ? "Taken" : DayPlan.clock(dose.time)) : "Skipped")
                                .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).strikethrough(!dose.taken)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                    }
                }
                .chroniclesCard()
            }
        }
    }

    // MARK: reports

    @ViewBuilder private var reports: some View {
        let start = Day.addDays(today, -(reportWindow.rawValue - 1))
        let checkIns = records.checkIns
        let events = records.symptomEvents
        let sessions = records.exerciseSessions
        let report = HealthLibrary.report(checkIns: checkIns, symptoms: events, sessions: sessions, from: start, to: today, today: today)
        HStack(spacing: 12) {
            sectionTitle("Reports")
            Spacer()
            if report.loggedDays > 0 {
                printButton {
                    Printer.print(html: HealthPrint.report(report, exercise: HealthLibrary.exerciseFigures(sessions, from: start, to: today, today: today),
                                                           rangeLabel: Self.rangeLabel((start, today))), title: "Health report")
                }
            }
            JoinedSegments(choices: ReportWindow.allCases, selection: $reportWindow) { $0.title }
        }
        .padding(.top, 14)
        if report.loggedDays == 0 {
            Text(verbatim: "Nothing logged in this period yet. Wellness check-ins, symptoms, meals and exercise show up here as you log them.")
                .font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true).chroniclesCard()
        } else {
            Text("Logged \(Text(verbatim: "\(report.loggedDays) of \(report.periodDays)").bold()) days. Days with nothing logged aren't counted as symptom-free.")
                .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
            let lines = HealthLibrary.tileLines(checkIns: checkIns, sessions: sessions, today: today)
            let windowCheckIns = checkIns.filter { $0.day >= start && $0.day <= today }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14, alignment: .top)], spacing: 14) {
                tile("Mood", caption: "usual mood", value: report.moodWord ?? "—", key: "mood", lines: lines, checkIns: windowCheckIns, report: report)
                tile("Sleep", caption: "avg per night", value: report.sleepAverage.map { HealthLibrary.format($0, key: "sleep") } ?? "—", unit: "h", key: "sleep", lines: lines, checkIns: windowCheckIns, report: report)
                tile("Social time", caption: "usual", value: report.socialWord ?? "—", key: "social", lines: lines, checkIns: windowCheckIns, report: report)
                tile("Exercise", caption: "avg a day", value: report.exerciseMinutesPerDay.map { "\(Int($0))" } ?? "—", unit: "min", key: "exercise", lines: lines, checkIns: windowCheckIns, report: report)
                tile("Stress", caption: "usual", value: report.stressWord ?? "—", key: "stress", lines: lines, checkIns: windowCheckIns, report: report)
            }
            moodChart(HealthLibrary.moodSeries(checkIns, from: start, to: today))
            let figures = HealthLibrary.exerciseFigures(sessions, from: start, to: today, today: today)
            sectionTitle("Exercise").padding(.top, 14)
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                figure("\(figures.sessions)", "sessions"); figure("\(figures.minutes)", "minutes"); figure(HealthLibrary.format(figures.perWeek, key: "x"), "times a week")
            }
            symptomGlance(HealthLibrary.glance(events, today: today))
            Text(verbatim: "This report isn't medical advice, and it can get things wrong. These are averages over the days you logged, not causes. Talk to a doctor or other health professional about any health concerns.")
                .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    private func tile(_ title: String, caption: String, value: String, unit: String = "", key: String,
                      lines: [String: HealthLibrary.TileLines], checkIns: [HealthLibrary.CheckIn], report: HealthLibrary.Report) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: title).font(Theme.openSans(14)).foregroundStyle(Theme.planText)
                Spacer()
                Text(verbatim: caption).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: value).font(Theme.workSans(30, .light)).foregroundStyle(Theme.planText).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(verbatim: unit).font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary) }
            }
            GeometryReader { geometry in
                Capsule().fill(Theme.planAccent).frame(width: max(6, geometry.size.width * 0.5 * HealthLibrary.tileFill(key, checkIns: checkIns, report: report)), height: 3)
            }
            .frame(height: 3)
            VStack(spacing: 4) {
                HStack { Text("Today"); Spacer(); Text(verbatim: lines[key]?.today ?? "—") }
                HStack { Text("7 days"); Spacer(); Text(verbatim: lines[key]?.week ?? "—") }
            }
            .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
        }
        .chroniclesCard(padding: 16)
    }

    @ViewBuilder private func moodChart(_ series: [(day: String, mood: Int)]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: "Mood over time").font(Theme.openSans(16)).foregroundStyle(Theme.planText)
            if series.count < 2 {
                Text(verbatim: "Mood shows here once you've answered it on two days or more.").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
            } else {
                Chart(series, id: \.day) { point in
                    LineMark(x: .value("Day", Self.date(point.day)), y: .value("Mood", point.mood))
                        .foregroundStyle(Color(red: 0.85, green: 0.69, blue: 0.43))
                        .interpolationMethod(.linear)
                }
                .chartYScale(domain: 1...5)
                .chartYAxis {
                    AxisMarks(values: [1, 3, 5]) { value in
                        AxisValueLabel { Text(verbatim: ["", "Very low", "", "Okay", "", "Great"][value.as(Int.self) ?? 0]).font(Theme.openSans(12)) }
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                .frame(height: 200)
            }
        }
        .chroniclesCard()
    }

    private func figure(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: value).font(Theme.workSans(30, .light)).foregroundStyle(Theme.planText)
            Text(verbatim: label).font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
        }
    }

    /// Each symptom across the last 30 days, a square a day in its band's colour.
    @ViewBuilder private func symptomGlance(_ rows: [HealthLibrary.GlanceRow]) -> some View {
        sectionTitle("Symptoms at a glance").padding(.top, 14)
        if rows.isEmpty {
            Text(verbatim: "No symptoms in the last 30 days.").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).chroniclesCard()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Text(verbatim: "\(rows.count) symptoms logged. Each square is a day.").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                    Spacer()
                    ForEach(1...3, id: \.self) { band in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(Self.bandColor(band)).frame(width: 10, height: 10)
                            Text(verbatim: ["", "Mild", "Moderate", "Severe"][band]).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
                        }
                    }
                }
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(rows.prefix(12)) { row in
                            HStack(spacing: 12) {
                                Text(verbatim: row.name).font(Theme.openSans(14)).foregroundStyle(Theme.planText).lineLimit(1).frame(width: 130, alignment: .leading)
                                HStack(spacing: 3) {
                                    ForEach(Array(row.marks.enumerated()), id: \.offset) { _, mark in
                                        RoundedRectangle(cornerRadius: 2).fill(mark == 0 ? Color.white.opacity(0.06) : Self.bandColor(mark)).frame(width: 12, height: 12)
                                    }
                                }
                                Text(verbatim: "\(row.days)").font(Theme.openSans(14)).foregroundStyle(Theme.planText).frame(width: 30, alignment: .trailing)
                                Text(verbatim: row.usual).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).frame(width: 80, alignment: .leading)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .chroniclesCard()
        }
    }

    static func bandColor(_ band: Int) -> Color {
        switch band {
        case 1: Color(red: 0.49, green: 0.75, blue: 0.56)
        case 2: Color(red: 0.85, green: 0.69, blue: 0.43)
        default: Color(red: 0.87, green: 0.52, blue: 0.48)
        }
    }

    // MARK: shared

    /// The period choice and the search box (Exercise history, Symptoms, Med history).
    private func periodControls(_ prompt: String) -> some View {
        Group {
            if isWide {
                HStack(spacing: 16) {
                    JoinedSegments(choices: HealthLibrary.Period.allCases, selection: $period) { $0.title }
                    JournalSearchField(text: $search, prompt: prompt).frame(maxWidth: 360)
                    Spacer(minLength: 0)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ScrollView(.horizontal) { JoinedSegments(choices: HealthLibrary.Period.allCases, selection: $period) { $0.title } }.scrollIndicators(.hidden)
                    JournalSearchField(text: $search, prompt: prompt)
                }
            }
        }
    }

    /// "12 sessions 4 exercises 18 h 30" and the range ("Dec 1 – Dec 31, 2026").
    private func summary(_ figures: [(String, String)], range: (start: String, end: String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ForEach(Array(figures.enumerated()), id: \.offset) { _, figure in
                Text(verbatim: figure.0).font(Theme.openSans(17, weightValue: 700)).foregroundStyle(Theme.planText)
                if !figure.1.isEmpty { Text(verbatim: figure.1).font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary).padding(.trailing, 8) }
            }
            Spacer(minLength: 8)
            Text(verbatim: Self.rangeLabel(range)).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
        }
    }

    /// The times something happened, each opening its entry.
    private func occurrences(_ title: String, _ items: [(entryID: Int, day: String, detail: String)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            EntryLabel(title).padding(.bottom, 10)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                Button { open(item.entryID) } label: {
                    HStack {
                        Text(verbatim: Self.shortDay(item.day)).font(Theme.openSans(15)).foregroundStyle(Theme.planText).frame(width: 120, alignment: .leading)
                        Text(verbatim: item.detail.isEmpty ? "Logged" : item.detail).font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.planSecondary)
                    }
                    .padding(.vertical, 12).contentShape(Rectangle())
                }
                .buttonStyle(.tap)
            }
        }
        .chroniclesCard()
    }

    static func date(_ day: String) -> Date { EntryDateTimeField.dayFormat.date(from: day) ?? Date() }
    /// "Tue, Dec 9"
    static func shortDay(_ day: String) -> String { date(day).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    /// "Dec 9"
    static func monthDay(_ day: String) -> String { day.isEmpty ? "—" : date(day).formatted(.dateTime.month(.abbreviated).day()) }
    /// "Wednesday, December 10"
    static func longDay(_ day: String) -> String { date(day).formatted(.dateTime.weekday(.wide).month(.wide).day()) }
    /// "Dec 1 – Dec 31, 2026"
    static func rangeLabel(_ range: (start: String, end: String)) -> String {
        "\(date(range.start).formatted(.dateTime.month(.abbreviated).day())) – \(date(range.end).formatted(.dateTime.month(.abbreviated).day().year()))"
    }
}

/// What the Health tab shows, read from the entries once each time they are loaded.
private struct HealthRecords {
    var foodRows: [HealthLibrary.FoodRow] = []
    var medications: [HealthLibrary.Listed] = []
    var allergies: [HealthLibrary.Listed] = []
    var exerciseSessions: [HealthLibrary.ExerciseSession] = []
    var symptomEvents: [HealthLibrary.SymptomEvent] = []
    var checkIns: [HealthLibrary.CheckIn] = []

    init() {}

    init(entries: [LiveEntry], topics: [Int: String]) {
        foodRows = HealthLibrary.foodRows(entries, topics: topics)
        medications = HealthLibrary.medications(entries, topics: topics)
        allergies = HealthLibrary.allergies(entries, topics: topics)
        exerciseSessions = HealthLibrary.exerciseSessions(entries, topics: topics)
        symptomEvents = HealthLibrary.symptomEvents(entries, topics: topics)
        checkIns = HealthLibrary.checkIns(entries)
    }
}
