import Foundation

/// A review of the day, the way a person gives one: a few spoken sentences about what
/// needs them, with the tasks themselves put on the screen to look over.
public enum DayReview {
    /// How a review is given. It says what to cover and how much, never the wording.
    public static let style = """
        A review of their day is about today and only today. Nothing that belongs to another day comes into it: \
        no tomorrow, no later this week, no upcoming deadlines, no other weekday by name. The one exception is \
        something already overdue, because it needs them today. The rest of the week is reviewed only when they \
        ask for the week.
        Keep it short and human: a few sentences, the most important thing first. Put today's tasks on the screen \
        with show_day_list and say the list is there for them to look over; do not read tasks, dates or times \
        out. Say only what needs them today:
        - a medication dose that was due and isn't marked taken, by its name, and the next one coming;
        - a bill that is due today or has already gone past and isn't marked paid, by its name, asked as a question;
        - the one or two things that matter most today;
        - the weather, only when it changes what they should do or take with them.
        Leave out counts, clock times (unless the time is the point) and anything that only fills the picture in. \
        If a lot is waiting, name what matters most and leave the rest to the list.
        """

    /// A titled group of lines for the on-screen list.
    public struct Section: Equatable, Sendable, Identifiable {
        public var title: String
        public var items: [String]
        public var id: String { title }
    }

    /// Today's list for the screen: titles only, most pressing group first. Today and what is
    /// already overdue; nothing from the days ahead.
    public static func sections(_ o: DayOverview) -> [Section] {
        func titles(_ tasks: [PlanTask]) -> [String] {
            tasks.filter(\.isOpen).sorted { $0.priorityRank < $1.priorityRank }.map(\.title)
        }
        var out: [Section] = []
        let priorities = o.priorityItems.filter { !$0.done }.map(\.text)
        if !priorities.isEmpty { out.append(Section(title: "Priorities", items: priorities)) }
        let overdue = titles(o.overdue)
        if !overdue.isEmpty { out.append(Section(title: "Overdue", items: overdue)) }
        let today = titles(o.tasksToday)
        if !today.isEmpty { out.append(Section(title: "Today", items: today)) }
        return out
    }
}

/// Puts today's tasks on the screen, so a review doesn't have to read them out.
public struct ShowDayListTool: LocalTool {
    /// Shows the list; answers how many lines are in each group.
    let show: @Sendable () async -> [DayReview.Section]
    public init(show: @escaping @Sendable () async -> [DayReview.Section]) { self.show = show }
    public var name: String { "show_day_list" }
    public var description: String {
        "Put today's task list on their screen (priorities, overdue, today; nothing from other days) for them to look over. Only for a review of their day: the morning briefing, or when they ask to see their list, their tasks or what's on today. Never to make conversation, keep them company or fill a quiet moment.\n" + DayReview.style
    }
    public var inputSchema: JSONValue { ["type": "object", "properties": [:], "additionalProperties": false] }
    public func run(_ input: JSONValue) async throws -> String {
        let sections = await show()
        guard !sections.isEmpty else { return "Nothing is on today's list, so nothing was put on the screen. Say so." }
        return "The list is on their screen now: " + sections.map { "\($0.title) (\($0.items.count))" }.joined(separator: ", ")
            + ". Tell them it is there; don't read it out."
    }
}
