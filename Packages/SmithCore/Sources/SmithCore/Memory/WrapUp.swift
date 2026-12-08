import Foundation

/// At the end of a conversation: one short summary, up to three facts the person clearly
/// stated, up to two views or interests the companion expressed, and up to two unfinished
/// threads. The transcript is then discarded by the caller.
public struct WrapUpResult: Equatable, Sendable {
    public var summary: String
    public var facts: [(text: String, category: Fact.Category)]
    /// The companion's own views, interests or preferences, as it expressed them.
    public var own: [String]
    /// Ideas left open, or things either of them meant to come back to.
    public var threads: [String]

    public init(summary: String, facts: [(text: String, category: Fact.Category)], own: [String] = [], threads: [String] = []) {
        self.summary = summary; self.facts = facts; self.own = own; self.threads = threads
    }

    public static func == (a: WrapUpResult, b: WrapUpResult) -> Bool {
        a.summary == b.summary && a.facts.map(\.text) == b.facts.map(\.text) && a.own == b.own && a.threads == b.threads
    }

    /// The companion's views and the open threads as notes, tagged for what they are.
    public var notes: [AboutYouStore.SuggestedNote] {
        var expressed = MemoryMetadata()
        expressed.evidence = .explicit; expressed.subject = .companion; expressed.kinds = ["autobiographical"]
        var open = MemoryMetadata()
        open.evidence = .observed; open.subject = .shared; open.kinds = ["prospective"]; open.state = .unresolved
        return own.prefix(2).map { .init(text: $0, category: .smith, metadata: expressed) }
            + threads.prefix(2).map { .init(text: $0, category: .aboutYou, section: "Unfinished threads", metadata: open) }
    }
}

public enum WrapUp {
    public static func instructions(name: String = CompanionName.fallback) -> String {
        """
        Summarize this conversation between a person and their AI companion, \(name), for \(name)'s memory.
        summary: one or two plain sentences of what was talked about and anything decided, written about "they" \
        (e.g. "Talked through the launch plan; decided to block Thursday morning for it."). Leave out anything about \
        their journal, any money amounts, and health details. Topics only: leave out how they were feeling, their \
        mood, tiredness, stress or how the day went for them emotionally, and anything about crisis lines or safety. \
        No quotes.
        facts: up to three things the person clearly stated about themselves that would help \(name) know them \
        (likes, dislikes, routines, people in their life and who they are to them, how they like \(name) to talk). \
        Only what they actually said, not guesses or hints. Never health, moods or their state of mind, religion, sexuality, politics, money, or \
        anything from their journal. Short third-person lines, e.g. "Loves Sunday hikes". Use an empty list if none.
        own: up to two views, interests or preferences \(name) itself expressed in this conversation and would want \
        to keep as its own, in first person, e.g. "I find cathedral acoustics fascinating". Only what \(name) actually \
        said. Use an empty list if none.
        threads: up to two ideas left open or things either of them meant to come back to, e.g. "Unfinished: whether \
        the garden plan needs a second bed". The same exclusions as facts. Use an empty list if none.
        """
    }

    public static var schema: JSONValue {
        ["type": "object", "properties": [
            "summary": ["type": "string"],
            "facts": ["type": "array", "items": ["type": "object", "properties": [
                "text": ["type": "string"],
                "category": ["type": "string", "enum": ["aboutYou", "people", "likes", "dislikes", "routines", "style"]],
            ], "required": ["text", "category"], "additionalProperties": false]],
            "own": ["type": "array", "items": ["type": "string"]],
            "threads": ["type": "array", "items": ["type": "string"]],
        ], "required": ["summary", "facts", "own", "threads"], "additionalProperties": false]
    }

    /// The conversation as plain text (only the words said; no tool output, no thinking).
    public static func transcript(_ messages: [JSONValue], name: String = CompanionName.fallback) -> String {
        messages.compactMap { m -> String? in
            let who = m["role"]?.string == "user" ? "Them" : name
            let text: String
            if let s = m["content"]?.string { text = s }
            else { text = (m["content"]?.array ?? []).filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined(separator: " ") }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : "\(who): \(t)"
        }.joined(separator: "\n")
    }

    public static func request(for messages: [JSONValue], model: ClaudeModel, name: String = CompanionName.fallback) -> ClaudeRequest {
        var r = ClaudeRequest(model: model, maxTokens: 2000, effort: "low", system: [SystemBlock(instructions(name: name))],
                              messages: [["role": "user", "content": .string(transcript(messages, name: name))]], jsonSchema: schema)
        // Smith's own housekeeping, not something they asked: a summary the AI declines
        // is never counted against them
        r.countsRefusals = false
        return r
    }

    public static func parse(_ text: String) -> WrapUpResult? {
        guard let v = try? JSONValue.parse(Data(text.utf8)), let summary = v["summary"]?.string else { return nil }
        let facts = (v["facts"]?.array ?? []).compactMap { f -> (String, Fact.Category)? in
            guard let t = f["text"]?.string, !t.isEmpty, let c = f["category"]?.string.flatMap(Fact.Category.init(rawValue:)) else { return nil }
            return (t, c)
        }
        func lines(_ key: String) -> [String] {
            (v[key]?.array ?? []).compactMap { $0.string?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        return WrapUpResult(summary: summary, facts: facts, own: Array(lines("own").prefix(2)), threads: Array(lines("threads").prefix(2)))
    }
}
