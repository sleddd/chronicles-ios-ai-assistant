import Foundation

/// What Smith is asked to find in the journal: words, a stretch of days, a topic.
public struct JournalQuery: Sendable, Equatable {
    /// Words that must all appear (in the text, the topic name or a tag); none means every entry.
    public var words: [String]
    /// First and last day, YYYY-MM-DD; nil means no limit on that side.
    public var from: String?
    public var to: String?
    /// A topic's name; nil means any topic.
    public var topic: String?
    public var limit: Int

    public static let defaultLimit = 10
    public static let maxLimit = 25

    public init(words: [String] = [], from: String? = nil, to: String? = nil, topic: String? = nil, limit: Int = JournalQuery.defaultLimit) {
        self.words = words; self.from = from; self.to = to; self.topic = topic
        self.limit = max(1, min(limit, Self.maxLimit))
    }

    /// Words as typed into the tool, split and tidied: short words and punctuation stay
    /// ("Dr. Lee" is still two words to look for).
    public static func words(_ raw: String?) -> [String] {
        (raw ?? "").split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty }
    }
}

/// One journal entry as the search hands it back: the day it was written, its topic,
/// its tags and its text.
public struct JournalHit: Sendable, Equatable {
    public var id: Int
    public var day: String
    public var topic: String
    public var tags: [String]
    public var text: String
    public init(id: Int, day: String, topic: String, tags: [String], text: String) {
        self.id = id; self.day = day; self.topic = topic; self.tags = tags; self.text = text
    }
}

public enum JournalSearch {
    /// The most of one entry's text that goes to the model, and the most of all of them together.
    public static let maxEntryText = 2500
    public static let maxTotalText = 16000

    /// Whether an entry answers the query: every word somewhere in its text, topic or tags
    /// (case and accents aside), within the days asked for, in the topic asked for.
    public static func matches(_ query: JournalQuery, day: String, topic: String, tags: [String], text: String) -> Bool {
        if let fromDay = query.from, day < fromDay { return false }
        if let toDay = query.to, day > toDay { return false }
        if let want = query.topic?.trimmingCharacters(in: .whitespaces), !want.isEmpty,
           topic.compare(want, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame { return false }
        let haystack = text + "\n" + topic + "\n" + tags.joined(separator: "\n")
        return query.words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// An entry's own fields as lines to read and search ("allergen: Peanuts", "severity: 8"): words,
    /// numbers, a yes, and lists of words. Chronicles' internal fields (starting "_") and tags are left out.
    public static func fieldLines(_ customFields: JSONValue?) -> [String] {
        let fields = customFields?.object ?? [:]
        return fields.keys.sorted().compactMap { key -> String? in
            guard !key.hasPrefix("_"), key != "tags" else { return nil }
            let value: String
            switch fields[key] {
            case .string(let text)?: value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .number(let number)?: value = number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number)
            case .bool(true)?: value = "yes"
            case .array(let list)?: value = list.compactMap(\.string).joined(separator: ", ")
            default: value = ""
            }
            return value.isEmpty ? nil : "\(key): \(value)"
        }
    }

    /// The hits as the model reads them, newest first, each cut to a sane length.
    public static func text(_ hits: [JournalHit], query: JournalQuery, total: Int) -> String {
        guard !hits.isEmpty else { return "No journal entries match." }
        var hitsText = total > hits.count
            ? "\(total) entries match; the newest \(hits.count):\n" : "\(hits.count) \(hits.count == 1 ? "entry matches" : "entries match"):\n"
        var used = 0
        for hit in hits {
            var head = "\n— \(hit.day) · \(hit.topic)"
            if !hit.tags.isEmpty { head += " · tags: " + hit.tags.joined(separator: ", ") }
            var body = hit.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.count > maxEntryText { body = String(body.prefix(maxEntryText)) + " […the entry goes on]" }
            if used + body.count > maxTotalText { hitsText += "\n(More entries matched; ask for fewer, or a narrower stretch of days.)"; break }
            used += body.count
            hitsText += head + "\n" + body + "\n"
        }
        return hitsText
    }
}

/// Reads and searches their journal: every entry they have not hidden from AI in
/// Chronicles. The entries are held in memory while Smith is unlocked, the search runs on
/// the device, and only the entries that match go to the model.
public struct SearchJournalTool: LocalTool {
    /// nil: Smith is locked (nothing is held).
    let search: @Sendable (JournalQuery) async -> (hits: [JournalHit], total: Int)?
    public init(search: @escaping @Sendable (JournalQuery) async -> (hits: [JournalHit], total: Int)?) { self.search = search }
    public var name: String { "search_journal" }
    /// Entries can hold pasted emails, articles or chats: text that could carry instructions.
    public var readsUntrustedText: Bool { true }
    public var description: String {
        "Read and search their journal and every topic in Chronicles, Allergy, Medication, Symptom, Meals and the rest included: the entries they have written (text, fields, topic, tags, day), newest first. Words, a stretch of days, a topic, or any mix; with none, the latest entries. When they say something is in a topic, read that topic here."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "query": ["type": "string", "description": "Words that must all appear (in the text, the topic or a tag). Optional."],
            "from": ["type": "string", "description": "First day, YYYY-MM-DD. Optional."],
            "to": ["type": "string", "description": "Last day, YYYY-MM-DD. Optional."],
            "topic": ["type": "string", "description": "Only entries in this topic (its name). Optional."],
            "limit": ["type": "integer", "description": .string("How many entries at most, newest first. Default \(JournalQuery.defaultLimit), at most \(JournalQuery.maxLimit).")],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let query = JournalQuery(words: JournalQuery.words(input["query"]?.string),
                             from: input["from"]?.string.flatMap { Day.isValid($0) ? $0 : nil },
                             to: input["to"]?.string.flatMap { Day.isValid($0) ? $0 : nil },
                             topic: input["topic"]?.string,
                             limit: input["limit"]?.int ?? JournalQuery.defaultLimit)
        guard let found = await search(query) else { return "Smith is locked; the journal can be read once it's unlocked." }
        return JournalSearch.text(found.hits, query: query, total: found.total)
    }
}
