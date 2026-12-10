import Foundation

/// At the end of a conversation (and at each long pause): its summary, for continuity, and the
/// threads it leaves open. Memories themselves are formed by the companion during the
/// conversation, with the memory tool; this pass only summarizes. The transcript is then
/// discarded by the caller.
public struct WrapUpResult: Equatable, Sendable {
    /// Something the conversation leaves open: what may come up again, and the day it concerns
    /// ("yyyy-MM-dd") when the conversation established one.
    public struct Thread: Equatable, Sendable {
        public var text: String
        public var day: String?
        public init(text: String, day: String? = nil) { self.text = text; self.day = day }
    }
    /// An earlier open thread this conversation settled.
    public struct Settled: Equatable, Sendable {
        public enum Status: String, Sendable { case resolved, superseded }
        /// The thread's short id, as it was given.
        public var threadID: String
        public var status: Status
        public init(threadID: String, status: Status) { self.threadID = threadID; self.status = status }
    }
    public var summary: String
    public var openThreads: [Thread]
    public var settled: [Settled]
    public init(summary: String, openThreads: [Thread] = [], settled: [Settled] = []) {
        self.summary = summary; self.openThreads = openThreads; self.settled = settled
    }
}

public enum WrapUp {
    /// `today`: the day the conversation took place ("yyyy-MM-dd"), so relative words become dates
    /// when written, and the summary still reads right next week.
    public static func instructions(name: String = CompanionName.fallback, today: String? = nil) -> String {
        var text = """
            Summarize this conversation between a person and their AI companion, \(name), for \(name)'s memory, so a \
            later conversation can pick up where this one left off. In two to four plain sentences, written about "they" \
            and \(name): what was talked about, anything decided, ideas either of them developed, and what was left open \
            or meant to be come back to. Only what was actually said; no quotes, no interpretation of them beyond it.
            """
        if let today, let date = Day.date(today) {
            text += "\n\n" + """
                The conversation took place on \(long(date)). In the summary and in the threads, write every time it \
                mentions as a date, resolved from that day: "tomorrow morning" becomes "on the morning of 9 December", \
                "next week" becomes "the week of 14 December". No relative words ("today", "tomorrow", "next week") \
                should remain. Where the conversation did not establish when something happens, leave it undated \
                rather than guess.
                """
        }
        text += "\n\n" + """
            Then list the open threads it leaves: things they are waiting on or about to do, decisions still being made, \
            and subjects either of them meant to come back to, practical or not. A thread is something that could \
            naturally come up again in conversation, not a task for \(name). Threads are about their life or a \
            subject, never about the conversation itself (who asked what, or what went unanswered). Give each the date it concerns \
            (yyyy-MM-dd) only when the conversation established one. Leave out anything settled within the conversation.

            If earlier open threads are listed with the conversation, also name those this conversation settled \
            ("resolved": what was waited on has happened or been decided) or overtook with a change of plan or \
            circumstances ("superseded"), by their id. Leave the others out.
            """
        return text
    }

    public static var schema: JSONValue {
        ["type": "object", "properties": [
            "summary": ["type": "string"],
            "open_threads": ["type": "array", "items": ["type": "object", "properties": [
                "text": ["type": "string"],
                "date": ["type": ["string", "null"]],
            ], "required": ["text", "date"], "additionalProperties": false]],
            "settled": ["type": "array", "items": ["type": "object", "properties": [
                "id": ["type": "string"],
                "status": ["type": "string", "enum": ["resolved", "superseded"]],
            ], "required": ["id", "status"], "additionalProperties": false]],
        ], "required": ["summary", "open_threads", "settled"], "additionalProperties": false]
    }

    /// The conversation as plain text (only the words said; no tool output, no thinking).
    public static func transcript(_ messages: [JSONValue], name: String = CompanionName.fallback) -> String {
        messages.compactMap { message -> String? in
            let who = message["role"]?.string == "user" ? "Them" : name
            let text: String
            if let contentText = message["content"]?.string { text = contentText }
            else { text = (message["content"]?.array ?? []).filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined(separator: " ") }
            // The hidden reading stays out of what is summarized
            let spokenText = StateBlockFilter.strip(text).trimmingCharacters(in: .whitespacesAndNewlines)
            return spokenText.isEmpty ? nil : "\(who): \(spokenText)"
        }.joined(separator: "\n")
    }

    /// The transcript, with the threads that were open when it began (so it can settle them).
    public static func input(transcript: String, openThreads: [Fact] = []) -> String {
        guard !openThreads.isEmpty else { return transcript }
        let listed = openThreads.map { "- [\(AboutYouStore.shortID($0))] \($0.text)" }.joined(separator: "\n")
        return "Open threads from earlier conversations:\n" + listed + "\n\nThe conversation:\n" + transcript
    }

    public static func request(for messages: [JSONValue], model: ClaudeModel, name: String = CompanionName.fallback,
                               today: String? = nil, openThreads: [Fact] = []) -> ClaudeRequest {
        let text = input(transcript: transcript(messages, name: name), openThreads: openThreads)
        var wrapUpRequest = ClaudeRequest(model: model, maxTokens: 2000, effort: "low", system: [SystemBlock(instructions(name: name, today: today))],
                              messages: [["role": "user", "content": .string(text)]], jsonSchema: schema)
        // Smith's own housekeeping, not something they asked: a summary the AI declines
        // is never counted against them
        wrapUpRequest.countsRefusals = false
        return wrapUpRequest
    }

    public static func parse(_ text: String) -> WrapUpResult? {
        guard let response = try? JSONValue.parse(Data(text.utf8)), let summary = response["summary"]?.string else { return nil }
        let threads = (response["open_threads"]?.array ?? []).compactMap { item -> WrapUpResult.Thread? in
            guard let threadText = item["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !threadText.isEmpty else { return nil }
            // Only a real date counts; anything else stays undated rather than guessed
            let day = item["date"]?.string.flatMap { Day.isReal($0) ? $0 : nil }
            return .init(text: threadText, day: day)
        }
        let settled = (response["settled"]?.array ?? []).compactMap { item -> WrapUpResult.Settled? in
            guard let threadID = item["id"]?.string, let status = item["status"]?.string.flatMap(WrapUpResult.Settled.Status.init(rawValue:)) else { return nil }
            return .init(threadID: threadID, status: status)
        }
        return WrapUpResult(summary: summary.trimmingCharacters(in: .whitespacesAndNewlines), openThreads: threads, settled: settled)
    }

    /// "Wednesday 9 December 2026".
    static func long(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB"); formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEEE d MMMM yyyy"
        return formatter.string(from: date)
    }
}
