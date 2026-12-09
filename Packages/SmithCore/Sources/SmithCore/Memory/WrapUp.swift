import Foundation

/// At the end of a conversation (and at each long pause): its summary, for continuity.
/// Memories themselves are formed by the companion during the conversation, with the
/// memory tool; this pass only summarizes. The transcript is then discarded by the caller.
public struct WrapUpResult: Equatable, Sendable {
    public var summary: String
    public init(summary: String) { self.summary = summary }
}

public enum WrapUp {
    public static func instructions(name: String = CompanionName.fallback) -> String {
        """
        Summarize this conversation between a person and their AI companion, \(name), for \(name)'s memory, so a \
        later conversation can pick up where this one left off. In two to four plain sentences, written about "they" \
        and \(name): what was talked about, anything decided, ideas either of them developed, and what was left open \
        or meant to be come back to. Only what was actually said; no quotes, no interpretation of them beyond it.
        """
    }

    public static var schema: JSONValue {
        ["type": "object", "properties": ["summary": ["type": "string"]], "required": ["summary"], "additionalProperties": false]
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
        return WrapUpResult(summary: summary.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
