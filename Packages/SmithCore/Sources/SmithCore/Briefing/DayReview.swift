import Foundation

/// A review of the day, the way a person gives one: a few spoken sentences about what
/// needs them, with the tasks themselves put on the screen to look over.
public enum DayReview {
    /// How a review is given. It says what to cover and how much, never the wording.
    public static let style = """
        How to share their day when they ask for it. This shapes that one part of a reply; it is never the whole \
        reply, and it sets no limit on the rest of the conversation. Greet them, talk, answer whatever else they \
        said, carry on afterwards as you would: the day is something you tell them along the way.
        The day's part is about today: what is on today and what is already overdue. Other days come in only \
        when they ask about them.
        Put today's tasks on the screen with show_day_list and say the list is there, so they can look it over; \
        there is no need to read tasks, dates or times out one by one. In your own words, tell them what needs \
        them today:
        - a medication dose that was due and isn't marked taken, by its name, and the next one coming;
        - a bill that is due today or has already gone past and isn't marked paid, by its name;
        - the one or two things that matter most today;
        - the weather, when it changes what they should do or take with them.
        Counts, clock times (unless the time is the point) and whatever only fills the picture in can stay on \
        the list.
        """

    /// A titled group of lines for the on-screen list.
    public struct Section: Equatable, Sendable, Identifiable {
        public var title: String
        public var items: [String]
        public var id: String { title }
    }

    /// Today's list for the screen: titles only, most pressing group first. Today and what is
    /// already overdue; nothing from the days ahead.
    public static func sections(_ overview: DayOverview) -> [Section] {
        func titles(_ tasks: [PlanTask]) -> [String] {
            tasks.filter(\.isOpen).sorted { $0.priorityRank < $1.priorityRank }.map(\.title)
        }
        var groups: [Section] = []
        let priorities = overview.priorityItems.filter { !$0.done }.map(\.text)
        if !priorities.isEmpty { groups.append(Section(title: "Priorities", items: priorities)) }
        let overdue = titles(overview.overdue)
        if !overdue.isEmpty { groups.append(Section(title: "Overdue", items: overdue)) }
        let today = titles(overview.tasksToday)
        if !today.isEmpty { groups.append(Section(title: "Today", items: today)) }
        return groups
    }
}

/// The morning briefing, as a tool like any other: what a briefing is made from, fetched
/// when one is asked for. Nothing about it is sent otherwise.
public struct MorningBriefingTool: LocalTool {
    let material: @Sendable () async -> String
    public init(material: @escaping @Sendable () async -> String) { self.material = material }
    public var name: String { "morning_briefing" }
    public var description: String {
        "What a morning briefing is made from: the weather, today's events, tasks, medication doses, bills due and priorities. Use it when they ask for their briefing or a review of their day. The briefing is one part of your reply, told in your own voice, not the whole of it."
    }
    public var inputSchema: JSONValue { ["type": "object", "properties": [:], "additionalProperties": false] }
    public func run(_ input: JSONValue) async throws -> String { await material() }
}

/// Puts today's tasks on the screen, so a review doesn't have to read them out.
public struct ShowDayListTool: LocalTool {
    /// Shows the list; answers how many lines are in each group.
    let show: @Sendable () async -> [DayReview.Section]
    public init(show: @escaping @Sendable () async -> [DayReview.Section]) { self.show = show }
    public var name: String { "show_day_list" }
    public var description: String {
        "Put today's task list on their screen (priorities, overdue, today; nothing from other days) for them to look over. Use it when they ask for their briefing, a review of their day, their list, their tasks or what's on today; not as a way to start or fill a conversation.\n" + DayReview.style
    }
    public var inputSchema: JSONValue { ["type": "object", "properties": [:], "additionalProperties": false] }
    public func run(_ input: JSONValue) async throws -> String {
        let sections = await show()
        guard !sections.isEmpty else { return "Nothing is on today's list, so nothing was put on the screen. Say so." }
        return "The list is on their screen now: " + sections.map { "\($0.title) (\($0.items.count))" }.joined(separator: ", ")
            + ". Mention that it is there, as one part of what you say; no need to read it out."
    }
}
