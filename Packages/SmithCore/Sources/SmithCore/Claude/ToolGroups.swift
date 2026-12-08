import Foundation

/// Which of Smith's tools are in front of him on a turn. His identity and expression (memory,
/// reactions, faces) always are. The rest come in groups: brought in by plain words in what they
/// said (a question about the time, the agenda, a medication), or by Smith asking for a group
/// himself (`more_tools`). The words decide which capabilities are relevant, never what kind
/// of conversation it is; that is Smith's to judge.
public enum ToolGroups {
    public struct Group: Sendable {
        public let name: String
        /// What it holds, in a few words, for `more_tools`.
        public let holds: String
        public let tools: [String]
        /// Words (whole, lower-case) that bring it in when they appear in their message.
        public let words: [String]
    }

    /// Always given: his identity and expression, and saving what comes up in conversation
    /// (a meal, how they slept, something for their journal), which no word
    /// list could catch in time.
    public static let always: Set<String> = ["memory", "react", "express", "more_tools",
                                             "log_meal", "update_wellness", "save_note", "undo_change",
                                             // Saving what they sent, or the conversation, word for word: asked for in
                                             // any words ("keep this", "put that in my journal"), so always at hand
                                             "save_message", "save_conversation"]

    public static let groups: [Group] = [
        Group(name: "time_and_weather", holds: "the current time and date, and the weather where they are",
              tools: ["current_time", "weather"],
              words: ["time", "date", "day", "today", "tonight", "tomorrow", "weather", "rain", "raining", "snow", "sunny",
                      "cold", "hot", "temperature", "forecast", "outside", "clock", "o'clock", "morning", "evening", "late", "early"]),
        Group(name: "schedule", holds: "their agenda, calendar, tasks, priorities list, goals and bills in Chronicles, and changing tasks, events and priorities",
              tools: ["today_overview", "find_tasks", "plan_review", "goals_progress", "priorities", "bills_due",
                      "add_task", "set_task_status", "edit_task", "task_blockers", "delete_task", "edit_priorities",
                      "edit_event", "apply_plan"],
              words: ["agenda", "schedule", "calendar", "plan", "plans", "planned", "planning", "task", "tasks", "todo", "to-do",
                      "priority", "priorities", "goal", "goals", "deadline", "deadlines", "due", "bill", "bills", "appointment",
                      "appointments", "meeting", "meetings", "event", "events", "reschedule", "move", "busy", "week", "tomorrow",
                      "today", "undo", "remind", "milestone", "milestones", "overdue", "blocked"]),
        Group(name: "medications", holds: "their medications in Chronicles and the doses logged",
              tools: ["medications"],
              words: ["medication", "medications", "meds", "med", "pill", "pills", "dose", "doses", "dosage", "prescription",
                      "pharmacy", "refill", "tablet", "vitamin", "vitamins"]),
        Group(name: "journal", holds: "their journal entries and the tags on them",
              tools: ["search_journal", "find_tags"],
              words: ["journal", "wrote", "write", "written", "entry", "entries", "diary", "tag", "tags"]),
        Group(name: "media", holds: "their books, films, shows and music, and saving them on request",
              tools: ["find_media", "add_media", "update_media"],
              words: ["media", "book", "books", "reading", "read", "movie", "movies", "film", "films", "show", "shows",
                      "series", "watching", "watched", "watchlist", "watch list", "music", "album", "song", "songs", "listening"]),
        Group(name: "kitchen", holds: "their recipes and shopping list in Chronicles",
              tools: ["add_recipe", "update_recipe", "add_to_shopping_list"],
              words: ["recipe", "recipes", "cook", "cooking", "cooked", "bake", "baking", "baked", "ingredient", "ingredients",
                      "shopping", "groceries", "grocery", "store", "buy", "pick up", "supermarket", "list"]),
        Group(name: "news", holds: "today's news headlines, including sport results",
              tools: ["news"],
              words: ["news", "headline", "headlines", "happening", "happened", "world", "election", "politics", "president",
                      "economy", "stocks", "market", "sport", "sports", "f1", "formula", "grand prix", "race", "won", "win",
                      "winner", "wins", "result", "results", "score", "scores", "match", "game", "championship", "league",
                      "football", "soccer", "tennis", "golf", "cricket", "nba", "nfl"]),
        Group(name: "web", holds: "searching the web",
              tools: ["web_search"],
              words: ["search", "google", "look up", "lookup", "online", "internet", "news", "latest", "web", "website"]),
    ]

    /// The group a tool belongs to, if any.
    public static func group(of tool: String) -> Group? { groups.first { $0.tools.contains(tool) } }

    /// The groups their message brings in by its words.
    public static func groups(for text: String) -> [Group] {
        let t = text.lowercased()
        let words = Set(t.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "-" }).map(String.init))
        return groups.filter { g in g.words.contains { w in w.contains(" ") ? t.contains(w) : words.contains(w) } }
    }

    /// Tools named in tool calls already in the conversation (their groups stay in front of him,
    /// so every tool call in the history has its definition).
    public static func usedTools(in messages: [JSONValue]) -> Set<String> {
        var used = Set<String>()
        for m in messages {
            for b in m["content"]?.array ?? [] where b["type"]?.string == "tool_use" || b["type"]?.string == "server_tool_use" {
                if let n = b["name"]?.string { used.insert(n) }
            }
        }
        return used
    }
}

/// The tools in front of Smith for one reply. Shared with `more_tools`, which adds a group
/// partway through; the next step of the reply sees it.
public final class ToolExposure: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String>
    /// Web search can be offered at all (the AI service has it).
    public let webSearchPossible: Bool

    public init(names: Set<String>, webSearchPossible: Bool) { self.names = names; self.webSearchPossible = webSearchPossible }

    public var current: Set<String> { lock.withLock { names } }
    public func contains(_ tool: String) -> Bool { lock.withLock { names.contains(tool) } }
    public var webSearch: Bool { webSearchPossible && contains("web_search") }

    /// Adds a group. Returns the tools that are new.
    @discardableResult
    public func add(_ group: ToolGroups.Group) -> [String] {
        lock.withLock {
            let new = group.tools.filter { !names.contains($0) && ($0 != "web_search" || webSearchPossible) }
            names.formUnion(new)
            return new
        }
    }

    /// What one turn starts with: the tools always given, those their message's words bring in,
    /// and those already used in the conversation.
    public static func forTurn(message: String, history: [JSONValue], webSearchPossible: Bool) -> ToolExposure {
        var names = ToolGroups.always
        for g in ToolGroups.groups(for: message) { names.formUnion(g.tools) }
        for t in ToolGroups.usedTools(in: history) { if let g = ToolGroups.group(of: t) { names.formUnion(g.tools) } else { names.insert(t) } }
        if !webSearchPossible { names.remove("web_search") }
        return ToolExposure(names: names, webSearchPossible: webSearchPossible)
    }
}

/// Smith asking for a group of tools he doesn't have in front of him.
public struct MoreToolsTool: LocalTool {
    let exposure: ToolExposure
    public init(exposure: ToolExposure) { self.exposure = exposure }
    public var name: String { "more_tools" }
    public var description: String {
        "Adds a group of tools to the ones you have, for the rest of this reply: "
            + ToolGroups.groups.filter { $0.name != "web" || exposure.webSearchPossible }
                .map { "\($0.name) (\($0.holds))" }.joined(separator: "; ") + "."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "group": ["type": "string", "enum": .array(ToolGroups.groups.filter { $0.name != "web" || exposure.webSearchPossible }.map { .string($0.name) })],
        ], "required": ["group"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard let g = ToolGroups.groups.first(where: { $0.name == input["group"]?.string }) else { return "No such group." }
        if g.name == "web", !exposure.webSearchPossible { return "Web search isn't available with this AI service." }
        let new = exposure.add(g)
        return new.isEmpty ? "Already available: \(g.tools.joined(separator: ", "))." : "Now available: \(new.joined(separator: ", "))."
    }
}
