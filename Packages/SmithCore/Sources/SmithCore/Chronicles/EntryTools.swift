import Foundation

// General create / read / update / delete over Chronicles entries, in any topic the account
// shares with AI. What Chronicles keeps from AI (a topic on the "Don't share with AI" list,
// or an entry's own "Hide from AI" switch) is never listed, read, written or deleted here:
// the sync never holds it, and every write re-reads the entry and checks again first.

/// An entry's text, fields and topic, as the entry tools show it.
struct EntryView {
    let id: Int
    let topic: String
    let created: String
    let updated: String
    let text: String
    let fields: [String: JSONValue]

    init(_ e: LiveEntry, topicNames: [Int: String]) {
        id = e.id
        topic = ExportParser.topicNumber(e.metadata).flatMap { topicNames[$0] } ?? "Journal"
        created = e.createdAt
        updated = e.updatedAt
        text = ExportParser.plainText(fromHTML: e.content)
        fields = e.metadata["_customFields"]?.object ?? [:]
    }

    /// One line for a list: id, topic, day, the start of the text, and the fields set.
    var line: String {
        let words = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let start = words.count > 200 ? String(words.prefix(200)) + "…" : words
        let day = created.count >= 10 ? String(created.prefix(10)) : created
        var s = "#\(id) [\(topic)] \(day): \(start.isEmpty ? "(no text)" : start)"
        if !fields.isEmpty { s += " | fields: " + EntryView.fieldsText(fields, limit: 300) }
        return s
    }

    static func fieldsText(_ fields: [String: JSONValue], limit: Int) -> String {
        let text = JSONValue.object(fields).compactJSON
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}

extension JSONValue {
    /// Compact JSON text, keys sorted (for showing fields to the model).
    var compactJSON: String {
        guard let data = try? JSONEncoder.sorted.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension JSONEncoder {
    static var sorted: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }
}

extension ChroniclesActionContext {
    /// May the AI see and change an entry with this metadata (read fresh)?
    func entryIsShared(_ metadata: JSONValue) async -> Bool {
        if metadata["_aiHidden"]?.bool == true { return false }
        if let t = ExportParser.topicNumber(metadata), await isKeptFromAI(topic: t) { return false }
        return true
    }

    /// The shared topic with this name (case and spaces ignored), or why there isn't one.
    func sharedTopic(named name: String) async -> (id: Int?, problem: String?) {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        let topics = await sharedTopics()
        if let t = topics.first(where: { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == wanted }) { return (t.id, nil) }
        if let id = await topicID([name]), await isKeptFromAI(topic: id) {
            return (nil, "\(name) is kept from AI in Chronicles. Only they can change that, in Chronicles.")
        }
        return (nil, "There's no topic called \(name). Shared topics: " + topics.map(\.name).joined(separator: ", ") + ".")
    }

    /// Topics the account shares with AI, by name.
    func sharedTopics() async -> [(id: Int, name: String)] {
        let hidden = await hiddenTopicIDs()
        return await topicNames().filter { !hidden.contains($0.key) }.map { (id: $0.key, name: $0.value) }.sorted { $0.name < $1.name }
    }
}

/// Fields given to a write: an object of values; null takes a field away.
private func fieldChanges(_ input: JSONValue) -> [String: JSONValue]? { input["fields"]?.object }

private let fieldsProperty: JSONValue = [
    "type": "object",
    "description": "Custom fields to set, by name (the names list_topics and read_entry show for the topic). A value of null removes that field. Optional.",
    "additionalProperties": true,
]

private func entryID(_ input: JSONValue) -> Int? {
    input["id"]?.int ?? input["id"]?.string.flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) }
}

private let idProperty: JSONValue = ["type": "integer", "description": "The entry's id, from find_entries"]

private let locked = "Smith is locked; unlock first."
private let notShared = "That entry is kept from AI in Chronicles (or isn't there). Nothing was read or changed."

// MARK: read

/// The topics shared with AI, how many entries each holds, and the field names used in each.
public struct ListTopicsTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var name: String { "list_topics" }
    public var description: String {
        "Lists the Chronicles topics shared with AI: each one's name, how many entries it holds, and the custom field names its entries use."
    }
    public var inputSchema: JSONValue { ["type": "object", "properties": [:], "additionalProperties": false] }
    public func run(_ input: JSONValue) async throws -> String {
        guard await ctx.writer() != nil else { return locked }
        let topics = await ctx.sharedTopics()
        guard !topics.isEmpty else { return "No topics are shared with AI." }
        let entries = await ctx.visibleEntries()
        var count: [Int: Int] = [:], fieldNames: [Int: Set<String>] = [:]
        var journal = 0
        for e in entries {
            guard let t = ExportParser.topicNumber(e.metadata) else { journal += 1; continue }
            count[t, default: 0] += 1
            fieldNames[t, default: []].formUnion((e.metadata["_customFields"]?.object ?? [:]).keys)
        }
        var lines = topics.map { t -> String in
            let names = (fieldNames[t.id] ?? []).sorted()
            return "- \(t.name): \(count[t.id] ?? 0) entries" + (names.isEmpty ? "" : "; fields: " + names.joined(separator: ", "))
        }
        if journal > 0 { lines.append("- (no topic): \(journal) entries") }
        return lines.joined(separator: "\n")
    }
}

/// Finds entries by topic, words and dates.
public struct FindEntriesTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var name: String { "find_entries" }
    public var description: String {
        "Finds Chronicles entries shared with AI, newest first: in a topic, containing words (in the text or fields), created between two dates. "
            + "Each comes back with its id, topic, date, the start of its text and its fields. Read one whole with read_entry."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "topic": ["type": "string", "description": "Topic name. Optional."],
            "query": ["type": "string", "description": "Words that must all appear (any case). Optional."],
            "from": ["type": "string", "description": "Earliest creation date, YYYY-MM-DD. Optional."],
            "to": ["type": "string", "description": "Latest creation date, YYYY-MM-DD. Optional."],
            "limit": ["type": "integer", "description": "How many to return, 1–50; default 20."],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard await ctx.writer() != nil else { return locked }
        var topicID: Int?
        if let name = input["topic"]?.string, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            let (id, problem) = await ctx.sharedTopic(named: name)
            guard let id else { return problem ?? "No such topic." }
            topicID = id
        }
        let words = (input["query"]?.string ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let from = input["from"]?.string ?? "", to = input["to"]?.string ?? ""
        let limit = max(1, min(50, input["limit"]?.int ?? 20))
        let names = await ctx.topicNames()
        let hidden = await ctx.hiddenTopicIDs()
        let found = await ctx.visibleEntries().filter { e in
            let t = ExportParser.topicNumber(e.metadata)
            if e.metadata["_aiHidden"]?.bool == true || t.map(hidden.contains) == true { return false }
            if let topicID, t != topicID { return false }
            let day = String(e.createdAt.prefix(10))
            if !from.isEmpty, day < from { return false }
            if !to.isEmpty, day > to { return false }
            guard !words.isEmpty else { return true }
            let hay = (ExportParser.plainText(fromHTML: e.content) + " " + (e.metadata["_customFields"]?.compactJSON ?? "")).lowercased()
            return words.allSatisfy(hay.contains)
        }.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id }
        guard !found.isEmpty else { return "No entries match." }
        let shown = found.prefix(limit).map { EntryView($0, topicNames: names).line }
        return shown.joined(separator: "\n") + (found.count > limit ? "\n(\(found.count - limit) more match; narrow the search or raise the limit.)" : "")
    }
}

/// One entry, whole.
public struct ReadEntryTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var name: String { "read_entry" }
    public var description: String { "Reads one Chronicles entry whole, fresh from Chronicles: its topic, dates, full text and every field." }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": ["id": idProperty], "required": ["id"], "additionalProperties": false]
    }
    static let maxText = 20_000
    public func run(_ input: JSONValue) async throws -> String {
        guard let id = entryID(input) else { return "Give the entry's id." }
        guard let writer = await ctx.writer() else { return locked }
        guard let e = try? await writer.readEntry(id: id), await ctx.entryIsShared(e.metadata) else { return notShared }
        let view = EntryView(LiveEntry(id: id, content: e.content, metadata: e.metadata,
                                       createdAt: e.metadata["_createdAt"]?.string ?? "", updatedAt: ""), topicNames: await ctx.topicNames())
        let text = view.text.count > Self.maxText ? String(view.text.prefix(Self.maxText)) + "… (cut short)" : view.text
        var out = "#\(id) [\(view.topic)] created \(view.created)\n\n\(text.isEmpty ? "(no text)" : text)"
        if !view.fields.isEmpty { out += "\n\nFields: " + EntryView.fieldsText(view.fields, limit: 8000) }
        return out
    }
}

// MARK: write

/// A new entry in a shared topic.
public struct CreateEntryTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var changesData: Bool { true }
    public var name: String { "create_entry" }
    public var description: String {
        "Creates a Chronicles entry in a topic shared with AI, with text and custom fields. Undo works for two minutes."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "topic": ["type": "string", "description": "Topic name, from list_topics"],
            "text": ["type": "string", "description": "The entry's text"],
            "fields": fieldsProperty,
            "explicit": explicitProperty,
        ], "required": ["topic", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let topicName = String((input["topic"]?.string ?? "").prefix(ExportParser.maxName))
        let text = input["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fields = (fieldChanges(input) ?? [:]).filter { $0.value != .null }
        guard !text.isEmpty || !fields.isEmpty else { return "Nothing to save: give text or fields." }
        guard text.count <= ReadEntryTool.maxText else { return "That's too long for one entry." }
        guard let writer = await ctx.writer() else { return locked }
        let (topic, problem) = await ctx.sharedTopic(named: topicName)
        guard let topic else { return problem ?? "No such topic." }
        guard input["explicit"]?.bool == true else { return askFirst("create an entry in \(topicName)") }
        var meta: [String: JSONValue] = ["_taxonomyId": .number(Double(topic))]
        if !fields.isEmpty { meta["_customFields"] = .object(fields) }
        let id = try await writer.createEntry(content: text.isEmpty ? "" : ChroniclesShapes.html(text), metadata: .object(meta), now: ctx.now())
        let r = WriteResult(summary: "Created entry #\(id) in \(topicName).", undo: .deleteEntry(id: id))
        await ctx.didWrite(r)
        return r.summary + " (Undo is available for 2 minutes.)"
    }
}

/// Changes an entry's text, fields or topic.
public struct UpdateEntryTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var changesData: Bool { true }
    public var name: String { "update_entry" }
    public var description: String {
        "Changes a Chronicles entry shared with AI: replaces its whole text, sets or removes custom fields (others stay as they are), "
            + "or moves it to another shared topic. Read it first with read_entry. Undo works for two minutes."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "id": idProperty,
            "text": ["type": "string", "description": "The new text, replacing all of the old. Optional."],
            "fields": fieldsProperty,
            "topic": ["type": "string", "description": "A shared topic to move it to. Optional."],
            "explicit": explicitProperty,
        ], "required": ["id", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard let id = entryID(input) else { return "Give the entry's id." }
        let text = input["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = fieldChanges(input) ?? [:]
        let topicName = input["topic"]?.string.map { String($0.prefix(ExportParser.maxName)) }.flatMap { $0.isEmpty ? nil : $0 }
        guard text != nil || !fields.isEmpty || topicName != nil else { return "Nothing to change: give text, fields or a topic." }
        if let text, text.count > ReadEntryTool.maxText { return "That's too long for one entry." }
        guard let writer = await ctx.writer() else { return locked }
        guard let current = try? await writer.readEntry(id: id), await ctx.entryIsShared(current.metadata) else { return notShared }
        var newTopic: Int?
        if let topicName {
            let (t, problem) = await ctx.sharedTopic(named: topicName)
            guard let t else { return problem ?? "No such topic." }
            newTopic = t
        }
        guard input["explicit"]?.bool == true else { return askFirst("change entry #\(id)") }
        let before = try await writer.updateEntry(id: id) { content, meta in
            // Checked again on the copy being changed: hidden since the read above, it isn't touched
            guard meta["_aiHidden"]?.bool != true else { throw ChroniclesError.notFound(notShared) }
            if let text { content = text.isEmpty ? "" : ChroniclesShapes.html(text) }
            if !fields.isEmpty {
                var cf = meta["_customFields"]?.object ?? [:]
                for (k, v) in fields { if v == .null { cf.removeValue(forKey: k) } else { cf[k] = v } }
                meta["_customFields"] = .object(cf)
            }
            if let newTopic { meta["_taxonomyId"] = .number(Double(newTopic)) }
        }
        let r = WriteResult(summary: "Updated entry #\(id).", undo: .restoreEntry(id: id, content: before.content, metadata: before.metadata))
        await ctx.didWrite(r)
        return r.summary + " (Undo is available for 2 minutes.)"
    }
}

/// Deletes an entry (Chronicles keeps a copy for two weeks).
public struct DeleteEntryTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var changesData: Bool { true }
    public var name: String { "delete_entry" }
    public var description: String {
        "Deletes a Chronicles entry shared with AI. Chronicles keeps a copy they can put back for two weeks, and Undo works for two minutes."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": ["id": idProperty, "explicit": explicitProperty],
         "required": ["id", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard let id = entryID(input) else { return "Give the entry's id." }
        guard let writer = await ctx.writer() else { return locked }
        guard let current = try? await writer.readEntry(id: id), await ctx.entryIsShared(current.metadata) else { return notShared }
        guard input["explicit"]?.bool == true else { return askFirst("delete entry #\(id)") }
        let kept: Int?
        do { kept = try await writer.deleteEntry(id: id) } catch ChroniclesError.refused {
            return "Chronicles didn't let Smith delete it. They can delete it in Chronicles."
        }
        let r = WriteResult(summary: "Deleted entry #\(id). Chronicles keeps a copy for two weeks.", undo: kept.map { .restoreDeleted(changeID: $0) })
        await ctx.didWrite(r)
        return r.summary
    }
}

public enum EntryTools {
    public static func all(_ ctx: ChroniclesActionContext) -> [LocalTool] {
        [ListTopicsTool(ctx), FindEntriesTool(ctx), ReadEntryTool(ctx), CreateEntryTool(ctx), UpdateEntryTool(ctx), DeleteEntryTool(ctx)]
    }
}

// MARK: wellness

/// Their wellness check-ins (sleep, mood, stress, water, eating) for a span of days: numbers and
/// choices only, never notes. Read only.
public struct WellnessHistoryTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
    public var name: String { "wellness_history" }
    public var description: String {
        "Reads their wellness check-ins in Chronicles for a span of days: sleep hours and how rested, mood, stress, water, eating, "
            + "waking in the night. Default: the last 7 days."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "from": ["type": "string", "description": "First day, YYYY-MM-DD. Optional."],
            "to": ["type": "string", "description": "Last day, YYYY-MM-DD. Optional; default today."],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard await ctx.writer() != nil else { return "Smith is locked; unlock first." }
        let today = ctx.today
        let to = input["to"]?.string.flatMap { Day.isValid($0) ? $0 : nil } ?? today
        let from = input["from"]?.string.flatMap { Day.isValid($0) ? $0 : nil } ?? Day.addDays(to, -6)
        let hidden = await ctx.hiddenTopicIDs()
        let days = await ctx.visibleEntries().compactMap { e -> WellnessDay? in
            guard e.metadata["_widgetType"]?.string == "wellness-checkin", e.metadata["_aiHidden"]?.bool != true,
                  ExportParser.topicNumber(e.metadata).map(hidden.contains) != true,
                  let d = WellnessDay(entryID: String(e.id), fields: e.metadata["_customFields"] ?? [:]) else { return nil }
            return d.date >= from && d.date <= to ? d : nil
        }.sorted { $0.date > $1.date }
        guard !days.isEmpty else { return "No wellness check-ins from \(from) to \(to)." }
        return days.map(Self.line).joined(separator: "\n")
    }

    static func line(_ d: WellnessDay) -> String {
        var parts: [String] = []
        if d.sleepHours > 0 { parts.append("slept \(d.sleepHours.formatted())h" + (d.sleepQuality > 0 ? " (rested \(d.sleepQuality)/5)" : "")) }
        else if d.sleepQuality > 0 { parts.append("rested \(d.sleepQuality)/5") }
        if d.wokeAtNight == true { parts.append("woke in the night") }
        if d.mood > 0 { parts.append("mood \(d.mood)/5") }
        if d.stress > 0 { parts.append("stress \(d.stress)/5") }
        if d.water > 0 { parts.append("water \(d.water)/\(d.waterGoal)") }
        if let e = d.eating { parts.append("ate " + e.replacingOccurrences(of: "_", with: " ")) }
        return "\(d.date): " + (parts.isEmpty ? "nothing recorded" : parts.joined(separator: ", "))
    }
}
