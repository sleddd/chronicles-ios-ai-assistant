import Foundation

/// Which tools are in front of the model on a turn. Four always are: discovery, memory and
/// expression (the orb, reactions). Everything else sits in namespaces, and the model loads
/// what it needs with `discover_tools`, a whole namespace or single tools. Nothing decides
/// for it from the words of a message: when a capability is relevant is its call.
public enum ToolGroups {
    public struct Group: Sendable {
        public let name: String
        /// What it holds, in a few words, for `discover_tools`.
        public let holds: String
        public let tools: [String]
    }

    /// Memory on the hot path (the owner, 18 December 2026): the companion calls for what it needs
    /// instead of having it put in front of it, so what the guidance step used to gather is always at hand.
    public static let always: Set<String> = ["discover_tools", "memory", "express", "react", "health_data",
                                             "load_skill", "catch_up", "today_overview", "goals_progress", "search_journal"]

    /// The namespaces. A tool may sit in more than one (undo goes with every kind of change).
    public static let groups: [Group] = [
        Group(name: "planning", holds: "tasks, deadlines, priorities, goals, calendars and plan revisions",
              tools: ["find_tasks", "add_task", "set_task_status", "edit_task", "task_blockers", "delete_task",
                      "priorities", "edit_priorities", "goals_progress", "plan_review", "apply_plan", "edit_event", "undo_change"]),
        Group(name: "journal", holds: "entries, topics, tags, notes and conversations",
              tools: ["list_topics", "find_entries", "read_entry", "create_entry", "update_entry", "delete_entry",
                      "search_journal", "journal_summary", "find_tags", "tag_entry", "save_note", "save_message", "save_conversation", "undo_change"]),
        Group(name: "wellness", holds: "sleep, mood, hydration, meals, medications, habits and wins",
              tools: ["health_data", "wellness_history", "update_wellness", "log_meal", "medications", "log_dose", "add_medication", "update_medication", "check_habit", "wins", "add_win", "undo_change"]),
        Group(name: "media", holds: "books, films, television and music",
              tools: ["find_media", "add_media", "update_media", "web_search", "undo_change"]),
        Group(name: "household", holds: "shopping, recipes and bills",
              tools: ["add_to_shopping_list", "add_recipe", "update_recipe", "bills_due", "mark_bill_paid", "undo_change"]),
        Group(name: "daily", holds: "daily overview, briefings and reminders",
              tools: ["today_overview", "morning_briefing", "show_day_list", "reminders", "current_time"]),
        Group(name: "information", holds: "news and weather",
              tools: ["news", "weather", "web_search"]),
    ]

    /// The first namespace a tool belongs to, if any.
    public static func group(of tool: String) -> Group? { groups.first { $0.tools.contains(tool) } }

    /// Tools named in tool calls already in the conversation (they stay in front of the model,
    /// so every tool call in the history has its definition).
    public static func usedTools(in messages: [JSONValue]) -> Set<String> {
        var used = Set<String>()
        for message in messages {
            for block in message["content"]?.array ?? [] where block["type"]?.string == "tool_use" || block["type"]?.string == "server_tool_use" {
                if let toolName = block["name"]?.string { used.insert(toolName) }
            }
        }
        return used
    }
}

/// The tools in front of the model for one reply. Shared with `discover_tools`, which adds
/// some partway through; the next step of the reply sees them.
public final class ToolExposure: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String>
    /// Web search can be offered at all (the AI service has it).
    public let webSearchPossible: Bool

    public init(names: Set<String>, webSearchPossible: Bool) { self.names = names; self.webSearchPossible = webSearchPossible }

    public var current: Set<String> { lock.withLock { names } }
    public func contains(_ tool: String) -> Bool { lock.withLock { names.contains(tool) } }
    public var webSearch: Bool { webSearchPossible && contains("web_search") }

    /// Adds tools. Returns those that are new.
    @discardableResult
    public func add(_ tools: [String]) -> [String] {
        lock.withLock {
            var new: [String] = []
            for tool in tools where !names.contains(tool) && (tool != "web_search" || webSearchPossible) {
                names.insert(tool); new.append(tool)
            }
            return new
        }
    }

    /// How many of the person's messages a tool stays loaded for after it was last used: the
    /// message it was used for and the next one ("yes, do that"). Older use doesn't count.
    public static let retainedTurns = 2

    /// What one turn starts with: the four always given, and the tools called while answering the
    /// last `retainedTurns` messages. Within a reply, whatever `discover_tools` loads stays until the
    /// reply ends. Nothing else carries over: not the rest of a namespace, not what was discovered
    /// but not used, not a tool used further back (it is discovered again if it's needed again).
    public static func forTurn(history: [JSONValue], webSearchPossible: Bool) -> ToolExposure {
        var names = ToolGroups.always
        names.formUnion(ToolGroups.usedTools(in: recent(history, turns: retainedTurns)))
        if !webSearchPossible { names.remove("web_search") }
        return ToolExposure(names: names, webSearchPossible: webSearchPossible)
    }

    /// The history from the start of the last `turns` messages the person wrote (tool results,
    /// which also travel as user messages, don't count as theirs).
    static func recent(_ history: [JSONValue], turns: Int) -> [JSONValue] {
        var seen = 0
        for messageIndex in history.indices.reversed() {
            let message = history[messageIndex]
            guard message["role"]?.string == "user" else { continue }
            let isToolResult = message["content"]?.array?.contains { $0["type"]?.string == "tool_result" } ?? false
            if isToolResult { continue }
            seen += 1
            if seen == turns { return Array(history[messageIndex...]) }
        }
        return history
    }
}

/// The model loading capabilities it doesn't have in front of it: a namespace, or single tools.
public struct DiscoverToolsTool: LocalTool {
    let exposure: ToolExposure
    /// Every tool that can be loaded, by name, with its description.
    let catalog: [String: String]
    public init(exposure: ToolExposure, catalog: [String: String]) { self.exposure = exposure; self.catalog = catalog }

    /// The namespaces, holding only tools that exist right now (no Chronicles actions while locked).
    var namespaces: [ToolGroups.Group] {
        ToolGroups.groups.map { group in
            ToolGroups.Group(name: group.name, holds: group.holds,
                             tools: group.tools.filter { tool in catalog[tool] != nil || (tool == "web_search" && exposure.webSearchPossible) })
        }.filter { !$0.tools.isEmpty }
    }

    public var name: String { "discover_tools" }
    public var description: String {
        "Discover and load capabilities by namespace or tool name. Loaded tools last for the rest of this reply; "
            + "a tool you use stays loaded for your next reply too.\n\nAvailable namespaces:\n"
            + namespaces.map { "- \($0.name): \(holds($0))" }.joined(separator: "\n")
            + "\n\nTo see a namespace's tool names without loading them, use directory."
    }

    /// Web search is named only when it can be used.
    func holds(_ group: ToolGroups.Group) -> String {
        guard group.tools.contains("web_search") else { return group.holds }
        switch group.name {
        case "information": return "news, weather and web search"
        case "media": return group.holds + ", and looking them up on the web"
        default: return group.holds
        }
    }

    public var inputSchema: JSONValue {
        let names: JSONValue = .array(namespaces.map { .string($0.name) })
        return ["type": "object", "properties": [
            "namespace": ["type": "string", "enum": names, "description": "A namespace to load whole. Optional."],
            "tools": ["type": "array", "items": ["type": "string"], "description": "Tool names to load. Optional."],
            "directory": ["type": "string", "enum": names, "description": "A namespace whose tool names to list, loading nothing. Optional."],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        if let directoryName = input["directory"]?.string {
            guard let group = namespaces.first(where: { $0.name == directoryName }) else { return "No namespace called \(directoryName)." }
            return "\(group.name): " + group.tools.map { tool in
                tool == "web_search" ? "web_search (search the web)" : "\(tool) (\(Self.gist(catalog[tool] ?? "")))"
            }.joined(separator: "; ") + "."
        }
        var wanted: [String] = []
        if let namespaceName = input["namespace"]?.string {
            guard let group = namespaces.first(where: { $0.name == namespaceName }) else { return "No namespace called \(namespaceName)." }
            wanted += group.tools
        }
        let named = (input["tools"]?.array ?? []).compactMap(\.string)
        let unknown = named.filter { toolName in catalog[toolName] == nil && !(toolName == "web_search" && exposure.webSearchPossible) }
        wanted += named.filter { !unknown.contains($0) }
        guard !wanted.isEmpty else {
            return unknown.isEmpty ? "Name a namespace or tools to load, or a namespace's directory." : "No tools called \(unknown.joined(separator: ", "))."
        }
        exposure.add(wanted)
        // Names only: the definitions come with the tools, and this answer stays in the history
        var reply = "Loaded for this reply: " + Set(wanted).sorted().joined(separator: ", ") + "."
        if !unknown.isEmpty { reply += " Not found: \(unknown.joined(separator: ", "))." }
        return reply
    }

    /// A few words on what a tool does: its first sentence, cut short.
    static func gist(_ description: String) -> String {
        var firstSentence = description.range(of: ". ").map { String(description[..<$0.lowerBound]) } ?? description
        if firstSentence.hasSuffix(".") { firstSentence.removeLast() }
        return firstSentence.count > 80 ? String(firstSentence.prefix(79)) + "…" : firstSentence
    }
}
