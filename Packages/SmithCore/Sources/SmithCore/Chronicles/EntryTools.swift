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

    /// Each entry's day is its local day in `timeZone`.
    let timeZone: TimeZone

    init(_ entry: LiveEntry, topicNames: [Int: String], timeZone: TimeZone = .current) {
        self.timeZone = timeZone
        id = entry.id
        topic = ExportParser.topicNumber(entry.metadata).flatMap { topicNames[$0] } ?? "Journal"
        created = entry.createdAt
        updated = entry.updatedAt
        text = ExportParser.plainText(fromHTML: entry.content)
        fields = entry.metadata["_customFields"]?.object ?? [:]
    }

    /// One line for a list: id, topic, day, the start of the text, and the fields set.
    var line: String {
        let words = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let start = words.count > 200 ? String(words.prefix(200)) + "…" : words
        let day = Day.localDay(fromISO: created, in: timeZone) ?? created
        var entryLine = "#\(id) [\(topic)] \(day): \(start.isEmpty ? "(no text)" : start)"
        if !fields.isEmpty { entryLine += " | fields: " + EntryView.fieldsText(fields, limit: 300) }
        return entryLine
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
    static var sorted: JSONEncoder { let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; return encoder }
}

extension ChroniclesActionContext {
    /// May the AI see and change an entry with this metadata (read fresh)?
    func entryIsShared(_ metadata: JSONValue) async -> Bool {
        if metadata["_aiHidden"]?.bool == true { return false }
        if let topicNumber = ExportParser.topicNumber(metadata), await isKeptFromAI(topic: topicNumber) { return false }
        return true
    }

    /// The shared topic with this name (case and spaces ignored), or why there isn't one.
    func sharedTopic(named name: String) async -> (id: Int?, problem: String?) {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        let topics = await sharedTopics()
        if let matchingTopic = topics.first(where: { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == wanted }) { return (matchingTopic.id, nil) }
        if let id = await topicID([name]), await isKeptFromAI(topic: id) {
            return (nil, "\(name) is kept from AI in Chronicles. Only they can change that, in Chronicles.")
        }
        return (nil, "There's no topic called \(name). Shared topics: " + topics.map(\.name).joined(separator: ", ") + ".")
    }

    /// Topics the account shares with AI, by name. Smith's own topics (AI Memory) are left
    /// out: Smith writes those itself, through its memory, never as plain entries.
    func sharedTopics() async -> [(id: Int, name: String)] {
        let hidden = await hiddenTopicIDs()
        return await topicNames().filter { !hidden.contains($0.key) && SmithTopics.which($0.value) == nil }
            .map { (id: $0.key, name: $0.value) }.sorted { $0.name < $1.name }
    }
}

/// What the plain entry tools (create_entry, update_entry) may not write, and why.
enum EntryWriteRules {
    /// Fields only their own dedicated tool sets, with the checks that go with it: the eating
    /// rating needs their own words (`ChroniclesWriteRequest.allowsEatingRating`), the cycle
    /// is set only from the wellness card, and Smith's own record fields would make an entry
    /// read as one of Smith's memories.
    static let gatedFieldKeys: Set<String> = ["eating", "flowIntensity", "periodToday", "smithKind", "smithId"]

    /// Why a topic can't take a plain entry, or nil when it can. A topic with fields of its
    /// own (tasks, meals, wellness…: `ExportParser.kind`) goes through its own tool, as
    /// save_note does; Smith's own topics are written by Smith alone.
    static func problem(topicName: String) -> String? {
        if SmithTopics.which(topicName) != nil || SmithTopics.isLegacyLetters(topicName) {
            return "\(topicName) is Smith's own topic; memories are kept through Smith's memory, not as entries."
        }
        if let kind = EntryKind.of(topicName: topicName), kindsWithTheirOwnTool.contains(kind) {
            return "\(topicName) has its own tool, with its own checks; use that instead."
        }
        return nil
    }

    /// Kinds a dedicated tool writes (with checks the plain tools would skip: a meal needs
    /// their own words, a dose its schedule, wellness its ratings…). Kinds with no tool of
    /// their own (symptoms, allergies, goals, milestones, meetings, routines…) stay writable
    /// here, or Smith could not log them at all.
    static let kindsWithTheirOwnTool: Set<EntryKind> = [
        .task, .event, .food, .medication, .habit, .media, .recipe, .shoppingList,
        .wellness, .priorities, .wins,
    ]

    /// Why this entry (read fresh) can't be changed by update_entry, or nil.
    static func problem(entryMetadata: JSONValue, topicNames: [Int: String]) -> String? {
        if let widget = entryMetadata["_widgetType"]?.string, !widget.isEmpty { return "That entry has its own tool (or is changed in Chronicles); update_entry can't change it." }
        if let topicID = ExportParser.topicNumber(entryMetadata), let topicName = topicNames[topicID] { return problem(topicName: topicName) }
        return nil
    }

    /// Why these fields can't be set here, or nil.
    static func problem(fields: [String: JSONValue]) -> String? {
        let gated = fields.keys.filter(gatedFieldKeys.contains).sorted()
        guard !gated.isEmpty else { return nil }
        return "These fields are set only by their own tool: \(gated.joined(separator: ", ")). Nothing was saved."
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
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var name: String { "list_topics" }
    public var description: String {
        "Lists the Chronicles topics shared with AI: each one's name, how many entries it holds, and the custom field names its entries use."
    }
    public var inputSchema: JSONValue { ["type": "object", "properties": [:], "additionalProperties": false] }
    public func run(_ input: JSONValue) async throws -> String {
        guard await context.writer() != nil else { return locked }
        let topics = await context.sharedTopics()
        guard !topics.isEmpty else { return "No topics are shared with AI." }
        let entries = await context.visibleEntries()
        var count: [Int: Int] = [:], fieldNames: [Int: Set<String>] = [:]
        var journal = 0
        for entry in entries {
            guard let topicNumber = ExportParser.topicNumber(entry.metadata) else { journal += 1; continue }
            count[topicNumber, default: 0] += 1
            fieldNames[topicNumber, default: []].formUnion((entry.metadata["_customFields"]?.object ?? [:]).keys)
        }
        var lines = topics.map { topic -> String in
            let names = (fieldNames[topic.id] ?? []).sorted()
            return "- \(topic.name): \(count[topic.id] ?? 0) entries" + (names.isEmpty ? "" : "; fields: " + names.joined(separator: ", "))
        }
        if journal > 0 { lines.append("- (no topic): \(journal) entries") }
        return lines.joined(separator: "\n")
    }
}

/// Finds entries by topic, words and dates.
public struct FindEntriesTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    /// Their entries hold text from anywhere (pasted chats, articles, invites): not instructions.
    public var readsUntrustedText: Bool { true }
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
        guard await context.writer() != nil else { return locked }
        var topicID: Int?
        if let name = input["topic"]?.string, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            let (id, problem) = await context.sharedTopic(named: name)
            guard let id else { return problem ?? "No such topic." }
            topicID = id
        }
        let words = (input["query"]?.string ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let firstDay = input["from"]?.string ?? "", lastDay = input["to"]?.string ?? ""
        let limit = max(1, min(50, input["limit"]?.int ?? 20))
        let names = await context.topicNames()
        let hidden = await context.hiddenTopicIDs()
        let found = await context.visibleEntries().filter { entry in
            let entryTopic = ExportParser.topicNumber(entry.metadata)
            if entry.metadata["_aiHidden"]?.bool == true || entryTopic.map(hidden.contains) == true { return false }
            if let topicID, entryTopic != topicID { return false }
            let day = Day.localDay(fromISO: entry.createdAt, in: context.timeZone) ?? ""
            if !firstDay.isEmpty, day < firstDay { return false }
            if !lastDay.isEmpty, day > lastDay { return false }
            guard !words.isEmpty else { return true }
            let searchText = (ExportParser.plainText(fromHTML: entry.content) + " " + (entry.metadata["_customFields"]?.compactJSON ?? "")).lowercased()
            return words.allSatisfy(searchText.contains)
        }.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id }
        guard !found.isEmpty else { return "No entries match." }
        let shown = found.prefix(limit).map { EntryView($0, topicNames: names, timeZone: context.timeZone).line }
        return shown.joined(separator: "\n") + (found.count > limit ? "\n(\(found.count - limit) more match; narrow the search or raise the limit.)" : "")
    }
}

/// One entry, whole.
public struct ReadEntryTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    /// Their entries hold text from anywhere (pasted chats, articles, invites): not instructions.
    public var readsUntrustedText: Bool { true }
    public var name: String { "read_entry" }
    public var description: String { "Reads one Chronicles entry whole, fresh from Chronicles: its topic, dates, full text and every field." }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": ["id": idProperty], "required": ["id"], "additionalProperties": false]
    }
    static let maxText = 20_000
    public func run(_ input: JSONValue) async throws -> String {
        guard let id = entryID(input) else { return "Give the entry's id." }
        guard let writer = await context.writer() else { return locked }
        guard let entry = try? await writer.readEntry(id: id), await context.entryIsShared(entry.metadata) else { return notShared }
        let view = EntryView(LiveEntry(id: id, content: entry.content, metadata: entry.metadata,
                                       createdAt: entry.metadata["_createdAt"]?.string ?? "", updatedAt: ""), topicNames: await context.topicNames(),
                             timeZone: context.timeZone)
        let text = view.text.count > Self.maxText ? String(view.text.prefix(Self.maxText)) + "… (cut short)" : view.text
        var reply = "#\(id) [\(view.topic)] created \(view.created)\n\n\(text.isEmpty ? "(no text)" : text)"
        if !view.fields.isEmpty { reply += "\n\nFields: " + EntryView.fieldsText(view.fields, limit: 8000) }
        return reply
    }
}

// MARK: write

/// A new entry in a shared topic.
public struct CreateEntryTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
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
        if let problem = EntryWriteRules.problem(topicName: topicName) ?? EntryWriteRules.problem(fields: fields) { return problem }
        guard let writer = await context.writer() else { return locked }
        let (topic, problem) = await context.sharedTopic(named: topicName)
        guard let topic else { return problem ?? "No such topic." }
        guard input["explicit"]?.bool == true else { return askFirst("create an entry in \(topicName)") }
        var metadata: [String: JSONValue] = ["_taxonomyId": .number(Double(topic))]
        if !fields.isEmpty { metadata["_customFields"] = .object(fields) }
        let id = try await writer.createEntry(content: text.isEmpty ? "" : ChroniclesShapes.html(text), metadata: .object(metadata), now: context.now())
        let writeResult = WriteResult(summary: "Created entry #\(id) in \(topicName).", undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary + " (Undo is available for 2 minutes.)"
    }
}

/// Changes an entry's text, fields or topic.
public struct UpdateEntryTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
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
        if let problem = EntryWriteRules.problem(fields: fields) ?? topicName.flatMap(EntryWriteRules.problem(topicName:)) { return problem }
        guard let writer = await context.writer() else { return locked }
        guard let current = try? await writer.readEntry(id: id), await context.entryIsShared(current.metadata) else { return notShared }
        let topicNames = await context.topicNames()
        if let problem = EntryWriteRules.problem(entryMetadata: current.metadata, topicNames: topicNames) { return problem }
        var newTopic: Int?
        if let topicName {
            let (foundTopic, problem) = await context.sharedTopic(named: topicName)
            guard let foundTopic else { return problem ?? "No such topic." }
            newTopic = foundTopic
        }
        guard input["explicit"]?.bool == true else { return askFirst("change entry #\(id)") }
        let before = try await writer.updateEntry(id: id) { content, metadata in
            // Checked again on the copy being changed: hidden, or moved to a topic with its own
            // tool, since the read above, it isn't touched
            guard metadata["_aiHidden"]?.bool != true else { throw ChroniclesError.notFound(notShared) }
            if let problem = EntryWriteRules.problem(entryMetadata: .object(metadata), topicNames: topicNames) { throw ChroniclesError.refused(problem) }
            if let text { content = text.isEmpty ? "" : ChroniclesShapes.html(text) }
            if !fields.isEmpty {
                var customFields = metadata["_customFields"]?.object ?? [:]
                for (fieldName, value) in fields { if value == .null { customFields.removeValue(forKey: fieldName) } else { customFields[fieldName] = value } }
                metadata["_customFields"] = .object(customFields)
            }
            if let newTopic { metadata["_taxonomyId"] = .number(Double(newTopic)) }
        }
        let writeResult = WriteResult(summary: "Updated entry #\(id).", undo: .restoreEntry(id: id, content: before.content, metadata: before.metadata))
        await context.didWrite(writeResult)
        return writeResult.summary + " (Undo is available for 2 minutes.)"
    }
}

/// Deletes an entry (Chronicles keeps a copy for two weeks).
public struct DeleteEntryTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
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
        guard let writer = await context.writer() else { return locked }
        guard let current = try? await writer.readEntry(id: id), await context.entryIsShared(current.metadata) else { return notShared }
        guard input["explicit"]?.bool == true else { return askFirst("delete entry #\(id)") }
        let kept: Int?
        do { kept = try await writer.deleteEntry(id: id) } catch ChroniclesError.refused {
            return "Chronicles didn't let Smith delete it. They can delete it in Chronicles."
        }
        let writeResult = WriteResult(summary: "Deleted entry #\(id). Chronicles keeps a copy for two weeks.", undo: kept.map { .restoreDeleted(changeID: $0) })
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public enum EntryTools {
    public static func all(_ context: ChroniclesActionContext) -> [LocalTool] {
        [ListTopicsTool(context), FindEntriesTool(context), ReadEntryTool(context), CreateEntryTool(context), UpdateEntryTool(context), DeleteEntryTool(context)]
    }
}

// MARK: wellness

/// Their wellness check-ins (sleep, mood, stress, water, eating) for a span of days: numbers and
/// choices only, never notes. Read only.
public struct WellnessHistoryTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var name: String { "wellness_history" }
    public var description: String {
        "Reads their wellness check-ins in Chronicles for a span of days: sleep hours and how rested, mood, stress, water, eating, "
            + "waking in the night, and everything from Apple Health: steps, activity, heart rate, HRV, breathing, blood oxygen, weight and body, blood pressure, glucose, sleep stages. Default: the last 7 days."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "from": ["type": "string", "description": "First day, YYYY-MM-DD. Optional."],
            "to": ["type": "string", "description": "Last day, YYYY-MM-DD. Optional; default today."],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard await context.writer() != nil else { return "Smith is locked; unlock first." }
        let today = context.today
        let lastDay = input["to"]?.string.flatMap { Day.isValid($0) ? $0 : nil } ?? today
        let firstDay = input["from"]?.string.flatMap { Day.isValid($0) ? $0 : nil } ?? Day.addDays(lastDay, -6)
        let hidden = await context.hiddenTopicIDs()
        let days = await context.visibleEntries().compactMap { entry -> WellnessDay? in
            guard entry.metadata["_widgetType"]?.string == "wellness-checkin", entry.metadata["_aiHidden"]?.bool != true,
                  ExportParser.topicNumber(entry.metadata).map(hidden.contains) != true,
                  let wellnessDay = WellnessDay(entryID: String(entry.id), fields: entry.metadata["_customFields"] ?? [:]) else { return nil }
            return wellnessDay.date >= firstDay && wellnessDay.date <= lastDay ? wellnessDay : nil
        }
        // One per day, however many cards a day has
        let oneADay = WellnessDay.oneADay(days)
        guard !oneADay.isEmpty else { return "No wellness check-ins from \(firstDay) to \(lastDay)." }
        return oneADay.map(Self.line).joined(separator: "\n")
    }

    public static func line(_ day: WellnessDay) -> String {
        var parts: [String] = []
        if day.sleepHours > 0 { parts.append("slept \(day.sleepHours.formatted())h" + (day.sleepQuality > 0 ? " (rested \(day.sleepQuality)/5)" : "")) }
        else if day.sleepQuality > 0 { parts.append("rested \(day.sleepQuality)/5") }
        if day.wokeAtNight == true { parts.append("woke in the night") }
        if day.mood > 0 { parts.append("mood \(day.mood)/5") }
        if day.stress > 0 { parts.append("stress \(day.stress)/5") }
        if day.water > 0 { parts.append("water \(day.water)/\(day.waterGoal)") }
        if let eating = day.eating { parts.append("ate " + eating.replacingOccurrences(of: "_", with: " ")) }
        if day.steps > 0 { parts.append("\(Int(day.steps.rounded())) steps") }
        parts += AppleHealthMetrics.phrases(day.appleHealth)
        return "\(day.date): " + (parts.isEmpty ? "nothing recorded" : parts.joined(separator: ", "))
    }
}
