import SwiftUI
import Charts
import SmithCore

/// Health → Reports, as Chronicles' report has it: how much was logged, what to compare with (mood
/// or a symptom), the Daily Questions (with steps from Apple Health), the habits comparison,
/// symptoms at a glance, and AI insights that weigh their conditions, allergies and medications.
struct HealthReportsView: View {
    enum Window: Int, CaseIterable {
        case week = 7, month = 30, year = 365
        var title: String { switch self { case .week: "Week"; case .month: "30 days"; case .year: "Year" } }
        var label: String { switch self { case .week: "This week"; case .month: "Last 30 days"; case .year: "Last 12 months" } }
    }

    @Environment(AppModel.self) private var app
    let entries: [LiveEntry]
    let topics: [Int: String]
    @State private var window = Window.month
    @State private var target: HealthCompare.Target? = .mood
    @State private var questionsOpen = true
    @State private var openedFinding: String?
    @State private var scope: HealthCompare.Scope?
    /// The last 30 days, whatever the period (Symptoms at a glance always shows a month, as Chronicles' does).
    @State private var monthScope: HealthCompare.Scope?
    @State private var checkIns: [HealthLibrary.CheckIn] = []
    @State private var sessions: [HealthLibrary.ExerciseSession] = []
    @State private var events: [HealthLibrary.SymptomEvent] = []

    private var today: String { Day.key() }
    private var from: String { Day.addDays(today, -(window.rawValue - 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: HealthScreen.partSpacing) {
            HStack(spacing: 12) {
                Text(verbatim: "Reports").font(Theme.workSans(30, .light)).foregroundStyle(Theme.planText)
                Spacer()
                JoinedSegments(choices: Window.allCases, selection: $window) { $0.title }
            }
            .padding(.top, 14)
            if let scope {
                content(scope)
            }
        }
        .task(id: "\(window.rawValue)|\(entries.count)|\(app.chronicles.lastSync?.timeIntervalSince1970 ?? 0)") {
            scope = HealthCompare.scope(entries, topics: topics, from: from, to: today, today: today)
            monthScope = HealthCompare.scope(entries, topics: topics, from: Day.addDays(today, -29), to: today, today: today)
            checkIns = HealthLibrary.checkIns(entries)
            sessions = HealthLibrary.exerciseSessions(entries, topics: topics)
            events = HealthLibrary.symptomEvents(entries, topics: topics)
        }
    }

    @ViewBuilder private func content(_ scope: HealthCompare.Scope) -> some View {
        let coverage = HealthCompare.coverage(scope)
        Text("Logged \(Text(verbatim: "\(coverage.logged) of \(coverage.days)").bold()) days. Days with nothing logged aren't counted as symptom-free.")
            .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true)
        compareWith(scope)
        overview
        questions(scope)
        habits(scope)
        glance(monthScope ?? scope)
        HealthInsightsCard(entries: entries, topics: topics, habits: app.store.snapshot?.habits ?? [], from: from, to: today, periodLabel: window.label)
        Text(verbatim: "This report isn't medical advice, and it can get things wrong. These are links, not causes. Talk to a doctor or other health professional about any health concerns.")
            .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
    }

    // MARK: compare with

    private func compareWith(_ scope: HealthCompare.Scope) -> some View {
        let ranked = HealthCompare.rankedSymptoms(scope)
        return HStack(spacing: 8) {
            Text(verbatim: "Compare with").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Mood", chosen: target == .mood) { target = .mood }
                    ForEach(ranked.prefix(3)) { symptom in
                        let symptomTarget = HealthCompare.Target.symptom(key: symptom.key, name: symptom.name)
                        chip(symptom.name, chosen: target == symptomTarget) { target = symptomTarget }
                    }
                    if ranked.count > 3 {
                        Menu {
                            ForEach(ranked.dropFirst(3)) { symptom in
                                Button(symptom.name) { target = .symptom(key: symptom.key, name: symptom.name) }
                            }
                        } label: {
                            Label("More symptoms", systemImage: "chevron.down").labelStyle(.titleAndIcon)
                                .font(Theme.openSans(14, weightValue: 500)).foregroundStyle(Theme.planText)
                                .padding(.horizontal, 14).frame(height: 34)
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.2)))
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    }
                    if target != nil { chip("Clear", systemImage: "xmark", chosen: false) { target = nil } }
                }
            }
        }
    }

    private func chip(_ title: String, systemImage: String? = nil, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 11, weight: .bold)) }
                Text(verbatim: title)
            }
            .font(Theme.openSans(14, weightValue: chosen ? 600 : 500)).foregroundStyle(Theme.planText)
            .padding(.horizontal, 14).frame(height: 34)
            .background(chosen ? Color.white.opacity(0.14) : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(chosen ? 0.35 : 0.2)))
            .contentShape(Capsule())
        }
        .buttonStyle(.tap)
    }

    private var compareTitle: String {
        switch target {
        case .mood: "Your mood"
        case .symptom(_, let name): "Days with \(HealthCompare.lowercasedName(name))"
        case nil: ""
        }
    }

    // MARK: the tiles, mood over time and exercise

    @ViewBuilder private var overview: some View {
        let report = HealthLibrary.report(checkIns: checkIns, symptoms: events, sessions: sessions, from: from, to: today, today: today)
        let lines = HealthLibrary.tileLines(checkIns: checkIns, sessions: sessions, today: today)
        let windowCheckIns = checkIns.filter { $0.day >= from && $0.day <= today }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14, alignment: .top)], spacing: 14) {
            tile("Mood", caption: "usual mood", value: report.moodWord ?? "—", key: "mood", lines: lines, checkIns: windowCheckIns, report: report)
            tile("Sleep", caption: "avg per night", value: report.sleepAverage.map { HealthLibrary.format($0, key: "sleep") } ?? "—", unit: "h", key: "sleep", lines: lines, checkIns: windowCheckIns, report: report)
            tile("Social time", caption: "usual", value: report.socialWord ?? "—", key: "social", lines: lines, checkIns: windowCheckIns, report: report)
            tile("Exercise", caption: "avg a day", value: report.exerciseMinutesPerDay.map { "\(Int($0))" } ?? "—", unit: "min", key: "exercise", lines: lines, checkIns: windowCheckIns, report: report)
            tile("Stress", caption: "usual", value: report.stressWord ?? "—", key: "stress", lines: lines, checkIns: windowCheckIns, report: report)
        }
        moodChart(HealthLibrary.moodSeries(checkIns, from: from, to: today))
        let figures = HealthLibrary.exerciseFigures(sessions, from: from, to: today, today: today)
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(verbatim: "Exercise").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
            figure("\(figures.sessions)", "sessions"); figure("\(figures.minutes)", "minutes"); figure(HealthLibrary.format(figures.perWeek, key: "x"), "times a week")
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
                    LineMark(x: .value("Day", HealthScreen.date(point.day)), y: .value("Mood", point.mood))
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

    // MARK: Daily Questions

    @ViewBuilder private func questions(_ scope: HealthCompare.Scope) -> some View {
        let rows = HealthCompare.questionRows(scope, target: target)
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { questionsOpen.toggle() } } label: {
                HStack {
                    Text(verbatim: "Daily Questions").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                    Spacer()
                    Image(systemName: questionsOpen ? "chevron.up" : "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.tap)
            if questionsOpen {
                if rows.isEmpty {
                    Text(verbatim: "Nothing answered yet. Wellness check-ins, meals, exercise and Apple Health show up here as they're logged.")
                        .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).padding(.top, 14)
                } else {
                    tableHeader(["Question", "Today", "Last 7 days", window.label])
                    ForEach(rows) { row in
                        findingRow(id: "q-\(row.question.rawValue)", title: row.label, values: [row.today, row.week, row.period], compare: row.compare)
                    }
                    Text(verbatim: "Each question splits your logged days at your own average. These are links, not causes.")
                        .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary).padding(.top, 12)
                }
            }
        }
        .chroniclesCard(padding: 24)
    }

    // MARK: habits

    @ViewBuilder private func habits(_ scope: HealthCompare.Scope) -> some View {
        let rows = HealthCompare.habitRows(scope, habits: app.store.snapshot?.habits ?? [], target: target)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Habits").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                tableHeader(["Habit", "Days done", "Times"])
                ForEach(rows) { row in
                    findingRow(id: "h-\(row.id)", title: row.name, values: ["\(row.days)", "\(row.times)"], compare: row.compare)
                }
            }
            .chroniclesCard(padding: 24)
        }
    }

    private static let valueWidth: CGFloat = 118

    private func tableHeader(_ titles: [String]) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: titles[0]).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(titles.dropFirst(), id: \.self) { title in Text(verbatim: title).frame(width: Self.valueWidth, alignment: .leading) }
        }
        .font(Theme.openSans(13, weightValue: 600)).foregroundStyle(Theme.planSecondary)
        .padding(.top, 16).padding(.bottom, 10)
    }

    /// A row's values, and under them what the compared outcome does (tap it for the days behind it).
    private func findingRow(id: String, title: String, values: [String], compare: HealthCompare.Comparison?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1).padding(.bottom, 8)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: title).font(Theme.openSans(16, weightValue: 500)).foregroundStyle(Theme.planText).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    Text(verbatim: value).font(Theme.openSans(15)).foregroundStyle(Theme.planText).frame(width: Self.valueWidth, alignment: .leading)
                }
            }
            switch compare {
            case .ready(let sentence, let evidence)?:
                Button { openedFinding = openedFinding == id ? nil : id } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: "\(compareTitle): \(sentence)").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: openedFinding == id ? "Hide days" : "Show days").font(Theme.openSans(13, weightValue: 600)).foregroundStyle(Theme.planAccent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.tap)
                if openedFinding == id { evidenceView(evidence) }
            case .needs(let need)?:
                Text(verbatim: need).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary.opacity(0.8)).italic()
            case nil:
                EmptyView()
            }
        }
        .padding(.bottom, 10)
    }

    private func evidenceView(_ evidence: HealthCompare.Evidence) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach([evidence.first, evidence.second], id: \.label) { side in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "\(side.label): \(side.summary)").font(Theme.openSans(13, weightValue: 600)).foregroundStyle(Theme.planText)
                    Text(verbatim: side.days.map { day in HealthScreen.monthDay(day) + (side.hits.contains(day) ? " •" : "") }.joined(separator: ", "))
                        .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: symptoms at a glance

    @ViewBuilder private func glance(_ scope: HealthCompare.Scope) -> some View {
        let glance = HealthCompare.symptomGlance(scope)
        if glance.rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: "Symptoms at a glance").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                Text(verbatim: "No symptoms in the last 30 days.").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .chroniclesCard(padding: 24)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: "Symptoms at a glance").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                Text(verbatim: "\(HealthScreen.monthDay(glance.first)) – \(HealthScreen.monthDay(glance.last)), a square for each \(glance.byWeek ? "week" : "day")")
                    .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(glance.rows) { row in
                            Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                            HStack(spacing: 14) {
                                Text(verbatim: row.name).font(Theme.openSans(15, weightValue: 500)).foregroundStyle(Theme.planText).frame(width: 150, alignment: .leading).lineLimit(1)
                                HStack(spacing: 2) {
                                    ForEach(Array(row.cells.enumerated()), id: \.offset) { _, cell in
                                        RoundedRectangle(cornerRadius: 2).fill(Self.color(cell))
                                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(cell == .unlogged ? Color.white.opacity(0.12) : .clear))
                                            .frame(width: 9, height: 14)
                                    }
                                }
                                Text(verbatim: "\(row.days) \(row.days == 1 ? "day" : "days")").frame(width: 64, alignment: .leading)
                                Text(verbatim: row.usual).frame(width: 80, alignment: .leading)
                                Text(verbatim: row.often.map { "Often with \(HealthCompare.lowercasedName($0))" } ?? "").frame(minWidth: 160, alignment: .leading)
                            }
                            .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                            .padding(.vertical, 10)
                        }
                    }
                }
                HStack(spacing: 14) {
                    ForEach([HealthCompare.Cell.mild, .moderate, .severe, .none, .unlogged], id: \.self) { cell in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(Self.color(cell))
                                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(cell == .unlogged ? Color.white.opacity(0.12) : .clear))
                                .frame(width: 9, height: 12)
                            Text(verbatim: cell == .unlogged ? "Not logged" : cell == .none ? "None" : cell.rawValue.capitalized)
                        }
                    }
                }
                .font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
                if !glance.clusters.isEmpty {
                    Text(verbatim: "Tend to happen together").font(Theme.openSans(15, weightValue: 600)).foregroundStyle(Theme.planText).padding(.top, 6)
                    ForEach(glance.clusters, id: \.names) { cluster in
                        Text(verbatim: "\(cluster.names) · \(cluster.days)").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                    }
                }
            }
            .chroniclesCard(padding: 24)
        }
    }

    static func color(_ cell: HealthCompare.Cell) -> Color {
        switch cell {
        case .mild: Color(red: 0.98, green: 0.80, blue: 0.40)
        case .moderate: Color(red: 0.98, green: 0.58, blue: 0.24)
        case .severe: Color(red: 0.93, green: 0.30, blue: 0.30)
        case .none: Color.white.opacity(0.14)
        case .unlogged: Color.clear
        }
    }
}

/// AI insights from their health log: asked for with a button, never on its own (it sends what
/// Smith can see of their health to the AI they chose).
struct HealthInsightsCard: View {
    @Environment(AppModel.self) private var app
    let entries: [LiveEntry]
    let topics: [Int: String]
    let habits: [Habit]
    let from: String
    let to: String
    let periodLabel: String

    var body: some View {
        let insights = app.healthInsights
        let saved = app.store.healthInsights
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Label("AI insights", systemImage: "sparkles").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                Spacer()
                if app.healthInsights.isWorking {
                    ProgressView().controlSize(.small)
                } else if app.hasAI {
                    OutlinePillButton(title: saved == nil ? "Get insights" : "Refresh") { make() }
                }
            }
            if !app.hasAI {
                Text(verbatim: "Insights need an AI. Choose one in Settings, AI services.").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
            } else if let problem = insights.problem {
                Text(verbatim: problem).font(Theme.openSans(15)).foregroundStyle(Theme.amber).fixedSize(horizontal: false, vertical: true)
            }
            if app.hasAI, let saved {
                let result = saved.result
                Text(verbatim: "\(saved.periodLabel), made \(saved.madeAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
                insightHeading("Plain-language summary")
                Text(verbatim: result.summary).font(Theme.openSans(16)).foregroundStyle(Theme.planText).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                bullets(result.keyFindings)
                if !result.trends.isEmpty {
                    insightHeading("Trends & connections")
                    ForEach(result.trends) { trend in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: trend.title).font(Theme.openSans(16, weightValue: 600)).foregroundStyle(Theme.planText)
                            Text(verbatim: trend.body).font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                if !result.uncertainties.isEmpty {
                    insightHeading("Uncertainties & limits")
                    bullets(result.uncertainties)
                }
                if !result.questions.isEmpty || !result.bring.isEmpty {
                    insightHeading("Doctor visit prep")
                    if !result.questions.isEmpty {
                        Text(verbatim: "Questions to ask").font(Theme.openSans(15, weightValue: 600)).foregroundStyle(Theme.planText)
                        ForEach(Array(result.questions.enumerated()), id: \.offset) { index, question in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(verbatim: "\(index + 1).").frame(width: 22, alignment: .trailing)
                                Text(verbatim: question).fixedSize(horizontal: false, vertical: true)
                            }
                            .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                        }
                    }
                    if !result.bring.isEmpty {
                        Text(verbatim: "Bring to your appointment").font(Theme.openSans(15, weightValue: 600)).foregroundStyle(Theme.planText).padding(.top, 4)
                        ForEach(result.bring, id: \.self) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "square").font(.system(size: 12))
                                Text(verbatim: item).fixedSize(horizontal: false, vertical: true)
                            }
                            .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                        }
                    }
                }
            } else if app.hasAI && insights.problem == nil {
                Text(verbatim: "Insights read this period's log alongside your conditions, allergies and medications: a plain-language summary, trends and connections, uncertainties and limits, and questions and records for your next doctor visit. Add conditions under Conditions so they're taken into account. Your name, birth date (only the year is kept), addresses, record and insurance numbers and providers' names are taken out before anything is sent, and what Chronicles keeps from AI is never sent.")
                    .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .chroniclesCard(padding: 24)
    }

    private func insightHeading(_ title: String) -> some View {
        Text(verbatim: title).font(Theme.openSans(17, weightValue: 600)).foregroundStyle(Theme.planText).padding(.top, 8)
    }

    @ViewBuilder private func bullets(_ items: [String]) -> some View {
        ForEach(items, id: \.self) { item in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "•"); Text(verbatim: item).fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
        }
    }

    private func make() {
        let profile = HealthInsights.profile(entries, topics: topics, habits: habits, from: from, to: to, today: Day.key(), periodLabel: periodLabel,
                                             medications: app.store.snapshot?.medications ?? [], doseLogs: app.store.snapshot?.doseLogs ?? [])
        Task { await app.makeHealthInsights(profile) }
    }
}
