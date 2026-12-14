import Foundation

/// Planning's rules, as Chronicles has them (client/src/utils/planTable, planTimeline and planner):
/// how far a goal or a milestone has got, how a deadline reads, the roadmap's timeline, and the
/// planner's weeks and months. Days are "YYYY-MM-DD". Pure.
public enum Planning {

    // MARK: progress

    /// Done of total, and the percentage that goes with it.
    public struct Progress: Equatable, Sendable {
        public var done: Int
        public var total: Int
        public var percent: Int
    }

    /// A goal's progress, 0–100, and its tasks done of total (the "8 / 13" beside it).
    public struct GoalProgress: Equatable, Sendable {
        public var percent: Int
        public var tasksDone: Int
        public var tasksTotal: Int
    }

    static func percent(_ done: Int, of total: Int) -> Int { total > 0 ? Int((Double(done) / Double(total) * 100).rounded()) : 0 }

    /// Whether a task counts toward its milestone's and goal's progress. An idea kept for later
    /// (Backlog) isn't work the goal is waiting on, so it neither adds to the total nor holds the
    /// percentage down (once done, it has left the backlog).
    public static func counts(_ task: PlanTask) -> Bool { task.status != .backlog }

    /// The goal a task counts toward: its own, else its milestone's.
    public static func goalID(of task: PlanTask, milestones: [Milestone]) -> String? {
        task.goalID ?? task.milestoneID.flatMap { milestoneID in milestones.first { $0.id == milestoneID }?.goalID }
    }

    /// A milestone's progress: the tasks under it that count, done of total. A closed milestone
    /// is done in full, whatever its tasks say. Nil when no task under it counts.
    public static func milestoneProgress(_ milestone: Milestone, tasks: [PlanTask], isDone: (PlanTask) -> Bool) -> Progress? {
        let milestoneDone = milestone.status == "completed"
        let counted = tasks.filter { $0.milestoneID == milestone.id && counts($0) }
        if counted.isEmpty { return milestoneDone ? Progress(done: 1, total: 1, percent: 100) : nil }
        let finished = milestoneDone ? counted.count : counted.filter(isDone).count
        return Progress(done: finished, total: counted.count, percent: percent(finished, of: counted.count))
    }

    /// How far a goal has got. The work is its tasks that count, directly under it and under its
    /// milestones, with every task under a closed milestone counted done, and a milestone with no
    /// counting tasks one piece of work of its own (done once closed). Paused milestones are left
    /// out; 100 once the goal is achieved. `milestones` are the goal's; `tasks` any that count toward it.
    public static func goalProgress(_ goal: Goal, milestones: [Milestone], tasks: [PlanTask], isDone: (PlanTask) -> Bool) -> GoalProgress {
        let ownMilestoneIDs = Set(milestones.map(\.id))
        let direct = tasks.filter { counts($0) && ($0.milestoneID.map { !ownMilestoneIDs.contains($0) } ?? true) }
        var done = direct.filter(isDone).count
        var total = direct.count
        var tasksDone = done
        var tasksTotal = total
        for milestone in milestones {
            if milestone.status == "paused" { continue }
            guard let progress = milestoneProgress(milestone, tasks: tasks, isDone: isDone) else { total += 1; continue }
            done += progress.done
            total += progress.total
            if tasks.contains(where: { $0.milestoneID == milestone.id && counts($0) }) {
                tasksDone += progress.done
                tasksTotal += progress.total
            }
        }
        return GoalProgress(percent: goal.status == "completed" ? 100 : percent(done, of: total), tasksDone: tasksDone, tasksTotal: tasksTotal)
    }

    // MARK: how days read

    private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let fullMonthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let weekdayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// "Nov 9", with the year only when it isn't today's ("Jan 15, 2028").
    public static func shortDay(_ day: String, today: String) -> String {
        guard let (year, month, dayOfMonth) = Day.parse(day) else { return day }
        let label = "\(monthNames[month - 1]) \(dayOfMonth)"
        return day.prefix(4) == today.prefix(4) ? label : "\(label), \(year)"
    }

    /// "Mon", for a day.
    public static func weekdayName(_ day: String) -> String { weekdayNames[Day.weekday(day) - 1] }

    /// "Jan" … "Dec", for a month 1–12.
    public static func monthName(_ month: Int) -> String { monthNames[(month - 1 + 12) % 12] }

    /// How a deadline stands: late, soon (within a week), later, or met.
    public enum DueTone: Sendable { case late, soon, later, done }

    /// A deadline's note beside its date: "12 days late", "today", "in 6 days", "in 3 wk",
    /// "in 2 mo", or "done" once the thing is finished.
    public static func dueNote(_ deadline: String, today: String, isDone: Bool) -> (text: String, tone: DueTone) {
        if isDone { return ("done", .done) }
        let days = Day.daysBetween(today, deadline)
        if days < 0 { return ("\(-days) \(days == -1 ? "day" : "days") late", .late) }
        if days == 0 { return ("today", .soon) }
        if days == 1 { return ("tomorrow", .soon) }
        let tone: DueTone = days <= 7 ? .soon : .later
        if days < 14 { return ("in \(days) days", tone) }
        if days < 56 { return ("in \(Int((Double(days) / 7).rounded())) wk", tone) }
        return ("in \(Int((Double(days) / 30).rounded())) mo", tone)
    }

    /// The day a task is planned for, as its column reads it: "Today", "Mon, Nov 23", or "Nov 19" once done or past.
    public static func plannedText(_ day: String, today: String, isDone: Bool) -> String {
        if day == today && !isDone { return "Today" }
        return isDone || day < today ? shortDay(day, today: today) : "\(weekdayName(day)), \(shortDay(day, today: today))"
    }

    /// An estimate as words: "15 min", "1 h 30 min", "16 h"; days only from five whole working
    /// days up ("5 days", a day being 8 working hours).
    public static func estimateLabel(_ minutes: Int) -> String {
        let workDay = 8 * 60
        if minutes >= 5 * workDay && minutes % workDay == 0 { return "\(minutes / workDay) days" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, leftover = minutes % 60
        return leftover > 0 ? "\(hours) h \(leftover) min" : "\(hours) h"
    }

    /// "12 weeks left", "3 days left", "Due today", "Past its target", or "" with no target date.
    public static func weeksLeft(_ targetDate: String?, today: String) -> String {
        guard let targetDate, Day.isValid(targetDate) else { return "" }
        let days = Day.daysBetween(today, targetDate)
        if days < 0 { return "Past its target" }
        if days < 14 { return days == 0 ? "Due today" : "\(days) \(days == 1 ? "day" : "days") left" }
        return "\(Int((Double(days) / 7).rounded())) weeks left"
    }

    // MARK: the roadmap's timeline

    /// How much of time the roadmap shows at once.
    public enum TimelineScale: String, CaseIterable, Sendable {
        case month, quarter, year, years5
        public var title: String {
            switch self { case .month: "Month"; case .quarter: "Quarter"; case .year: "Year"; case .years5: "5 years" }
        }
        public var months: Int {
            switch self { case .month: 1; case .quarter: 3; case .year: 12; case .years5: 60 }
        }
        /// How far ‹ › move the window, in months.
        public var step: Int {
            switch self { case .month, .quarter: 1; case .year: 3; case .years5: 12 }
        }
    }

    /// Whole months of time: from the first of a month up to (not including) `to`.
    public struct TimelineWindow: Equatable, Sendable {
        public var from: String
        public var to: String
        public var days: Int
    }

    /// The first of the month `count` months from `day`'s month.
    public static func addMonths(_ day: String, _ count: Int) -> String {
        guard let (year, month, _) = Day.parse(day) else { return day }
        let total = year * 12 + month - 1 + count
        return String(format: "%04d-%02d-01", Int(floor(Double(total) / 12)), ((total % 12) + 12) % 12 + 1)
    }

    /// The window starting at the month holding `start`.
    public static func timelineWindow(_ scale: TimelineScale, start: String) -> TimelineWindow {
        let from = addMonths(start, 0)
        let to = addMonths(from, scale.months)
        return TimelineWindow(from: from, to: to, days: Day.daysBetween(from, to))
    }

    /// Where the window opens: this month for a month or a quarter, a month back for a year, January for five years.
    public static func defaultStart(_ scale: TimelineScale, today: String) -> String {
        switch scale {
        case .month, .quarter: addMonths(today, 0)
        case .year: addMonths(today, -1)
        case .years5: "\(today.prefix(4))-01-01"
        }
    }

    /// A day's place across the window: 0 at its start, 1 at its end (outside: below 0 or above 1).
    public static func fraction(_ day: String, in window: TimelineWindow) -> Double {
        Double(Day.daysBetween(window.from, day)) / Double(max(1, window.days))
    }

    /// One column of the timeline: a month (a half year on five years; a week on a month).
    public struct TimelineTick: Equatable, Sendable {
        public var day: String
        public var left: Double
        public var width: Double
        public var label: String
        /// A year starts here.
        public var startsYear: Bool
    }

    /// One column per month (per half year on five years), labelled "Oct", or "Jan 2027" where a year
    /// starts or the window opens. A month's window has a column a week from the 1st: "Nov 1", "8", "15"…
    public static func timelineTicks(_ scale: TimelineScale, window: TimelineWindow) -> [TimelineTick] {
        if scale == .month {
            guard let (_, month, _) = Day.parse(window.from) else { return [] }
            return stride(from: 0, to: window.days, by: 7).map { offset in
                let day = Day.addDays(window.from, offset)
                let next = offset + 7 < window.days ? Day.addDays(window.from, offset + 7) : window.to
                return TimelineTick(day: day, left: fraction(day, in: window), width: fraction(next, in: window) - fraction(day, in: window),
                                    label: offset == 0 ? "\(monthName(month)) 1" : String(Int(day.suffix(2)) ?? 0), startsYear: false)
            }
        }
        let monthsPerColumn = scale == .years5 ? 6 : 1
        return stride(from: 0, to: scale.months, by: monthsPerColumn).compactMap { offset in
            let day = addMonths(window.from, offset)
            let next = addMonths(window.from, offset + monthsPerColumn)
            guard let (year, month, _) = Day.parse(day) else { return nil }
            let startsYear = month == 1
            return TimelineTick(day: day, left: fraction(day, in: window), width: fraction(next, in: window) - fraction(day, in: window),
                                label: startsYear || offset == 0 ? "\(monthName(month)) \(year)" : monthName(month), startsYear: startsYear)
        }
    }

    /// "November 2026", "Oct – Dec 2026", or "Nov 2026 – Oct 2027".
    public static func windowLabel(_ window: TimelineWindow) -> String {
        let last = Day.addDays(window.to, -1)
        guard let (fromYear, fromMonth, _) = Day.parse(window.from), let (lastYear, lastMonth, _) = Day.parse(last) else { return "" }
        if fromYear == lastYear && fromMonth == lastMonth { return "\(fullMonthNames[fromMonth - 1]) \(fromYear)" }
        let end = "\(monthName(lastMonth)) \(lastYear)"
        return fromYear == lastYear ? "\(monthName(fromMonth)) – \(end)" : "\(monthName(fromMonth)) \(fromYear) – \(end)"
    }

    /// A bar's dates: from its start date (else the day it was made, else today), never after its
    /// end; `end` nil when it has no target date (an open bar).
    public static func barDates(startOn: String?, targetDate: String?, createdDay: String?, today: String) -> (start: String, end: String?) {
        let end = targetDate.flatMap { Day.isValid($0) ? $0 : nil }
        var start = [startOn, createdDay].compactMap { $0 }.first { Day.isValid($0) } ?? today
        if let end, start > end { start = end }
        return (start, end)
    }

    /// How long an open bar is drawn: about a sixteenth of the window, two weeks at least (four days on a month).
    public static func openBarDays(_ window: TimelineWindow) -> Int { max(window.days <= 31 ? 4 : 14, Int((Double(window.days) / 16).rounded())) }

    /// The part of a bar inside the window.
    public struct BarSpan: Equatable, Sendable {
        public var left: Double
        public var width: Double
        /// It runs past the window's start, or its end.
        public var cutAtStart: Bool
        public var cutAtEnd: Bool
        /// No target date: drawn short and dashed.
        public var isOpen: Bool
    }

    /// The part of a bar inside the window (its end day included), or nil when none of it is.
    public static func barSpan(start: String, end: String?, window: TimelineWindow) -> BarSpan? {
        let startFraction = fraction(start, in: window)
        let endFraction = end.map { fraction(Day.addDays($0, 1), in: window) } ?? startFraction + Double(openBarDays(window)) / Double(window.days)
        if endFraction <= 0 || startFraction >= 1 { return nil }
        let left = max(0, startFraction), right = min(1, endFraction)
        return BarSpan(left: left, width: right - left, cutAtStart: startFraction < 0, cutAtEnd: endFraction > 1, isOpen: end == nil)
    }

    // MARK: the planner

    /// The Sunday–Saturday week holding `day`.
    public static func week(of day: String) -> [String] {
        let sunday = Day.addDays(day, -(Day.weekday(day) - 1))
        return (0..<7).map { Day.addDays(sunday, $0) }
    }

    /// Every day of the month grid holding `day`: whole Sunday–Saturday weeks, so it starts and
    /// ends with days of the months beside it.
    public static func monthGrid(of day: String) -> [String] {
        let first = addMonths(day, 0)
        let last = Day.addDays(addMonths(first, 1), -1)
        let start = week(of: first)[0], end = week(of: last)[6]
        return (0...Day.daysBetween(start, end)).map { Day.addDays(start, $0) }
    }

    /// "Dec 13 – 19", or "Oct 28 – Nov 3".
    public static func weekLabel(_ days: [String]) -> String {
        guard let first = days.first.flatMap(Day.parse), let last = days.last.flatMap(Day.parse) else { return "" }
        return first.month == last.month
            ? "\(monthName(first.month)) \(first.day) – \(last.day)"
            : "\(monthName(first.month)) \(first.day) – \(monthName(last.month)) \(last.day)"
    }

    /// "December 2026".
    public static func monthLabel(_ day: String) -> String {
        guard let (year, month, _) = Day.parse(day) else { return "" }
        return "\(fullMonthNames[month - 1]) \(year)"
    }

    /// The day a task shows on in the planner: the day it's planned for, else its deadline. Nil for neither.
    public static func plannedDay(_ task: PlanTask) -> String? {
        task.scheduledDate ?? task.deadline
    }

    /// The tasks with no place in the planner: `overdue`, unfinished ones planned for a day that has
    /// passed (oldest first); `open`, unfinished ones with no day (most urgent first); and `ideas`,
    /// those kept for later with no day.
    public static func unscheduled(_ tasks: [PlanTask], today: String, isDone: (PlanTask) -> Bool) -> (overdue: [PlanTask], open: [PlanTask], ideas: [PlanTask]) {
        let unfinished = tasks.filter { !isDone($0) }
        let overdue = unfinished.filter { task in plannedDay(task).map { $0 < today } ?? false }
            .sorted { (plannedDay($0) ?? "", $0.priorityRank) < (plannedDay($1) ?? "", $1.priorityRank) }
        let open = unfinished.filter { $0.status != .backlog && plannedDay($0) == nil }.sorted { $0.priorityRank < $1.priorityRank }
        let ideas = unfinished.filter { $0.status == .backlog && plannedDay($0) == nil }.sorted { $0.priorityRank < $1.priorityRank }
        return (overdue, open, ideas)
    }
}
