import Foundation

/// What is filled in on the quick entry for one topic, before it is saved.
public struct EntryInput: Equatable, Sendable {
    public var topicID: Int
    public var topicName: String
    /// The writing, as typed: one paragraph per line. For a kind led by a name, its first line is the name.
    public var text: String
    /// Tags: only a text topic takes them.
    public var tags: [String]
    /// The topic's own fields' values, by field id.
    public var fieldValues: [String: JSONValue]
    /// A built-in kind's fields (taskDescription, severity…), by Chronicles' names.
    public var kindFields: [String: JSONValue]

    public init(topicID: Int, topicName: String, text: String = "", tags: [String] = [],
                fieldValues: [String: JSONValue] = [:], kindFields: [String: JSONValue] = [:]) {
        self.topicID = topicID; self.topicName = topicName; self.text = text; self.tags = tags
        self.fieldValues = fieldValues; self.kindFields = kindFields
    }
}

/// Turns the quick entry into what Chronicles saves: its text as HTML, and its metadata
/// (the topic, and `_customFields` holding the kind's fields, the tags and the person's own
/// fields under `_userFields`). The same rules as Chronicles' own save (entrySave.ts and
/// EntryForm): the name copied from the first line, a new task in the backlog, and the
/// fields' summary as the text when nothing was written.
public enum EntryComposer {
    /// The longest name kept in a name field.
    static let nameMax = 200

    public struct Composed: Equatable, Sendable {
        public let content: String
        public let metadata: JSONValue
    }

    /// The entry's name: the first line that has any words, single-spaced, at most 200 characters.
    public static func name(from text: String) -> String {
        let firstLine = text.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .first { !$0.isEmpty } ?? ""
        return String(firstLine.prefix(nameMax))
    }

    /// The person's own fields with a value worth keeping (an empty text or number left out;
    /// a switch kept on or off, as Chronicles keeps it once touched).
    static func keptValues(_ values: [String: JSONValue], fields: [TopicField]) -> [String: JSONValue] {
        let known = Set(fields.map(\.id))
        return values.filter { id, value in
            guard known.contains(id) else { return false }
            switch value {
            case .null: return false
            case .string(let text): return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            default: return true
            }
        }
    }

    /// Whether there is anything to save: words, a filled field of its own, or a kind's field
    /// (other than the ones the form sets by itself).
    public static func canSave(_ input: EntryInput, fields: [TopicField]) -> Bool {
        if !input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if !TopicFields.summary(fields, values: keptValues(input.fieldValues, fields: fields)).isEmpty { return true }
        if keptValues(input.fieldValues, fields: fields).values.contains(where: { if case .bool(true) = $0 { true } else { false } }) { return true }
        return input.kindFields.contains { key, value in
            guard !key.hasPrefix("_"), key != "isBacklog" else { return false }
            if case .string(let text) = value { return !text.isEmpty }
            return value != .null
        }
    }

    /// The entry to save, or nil when there is nothing to save.
    public static func compose(_ input: EntryInput, fields: [TopicField], now: Date = Date()) -> Composed? {
        guard canSave(input, fields: fields) else { return nil }
        let kind = EntryKind.of(topicName: input.topicName)
        let text = input.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // A built-in kind with a form: what was filled in over the values a new one starts with
        var customFields = input.kindFields
        if let kind, KindForms.rows(for: kind) != nil {
            customFields = KindForms.defaults(for: kind, now: now).merging(input.kindFields) { _, given in given }
        }
        // A kind led by a name: its name field is a copy of the first line
        if let nameField = kind?.nameField {
            let name = name(from: text)
            if !name.isEmpty { customFields[nameField] = .string(name) }
        }
        // A new task starts in the backlog, as Chronicles files one
        if kind == .task, customFields["isBacklog"] == nil { customFields["isBacklog"] = true }
        // Tags belong to text topics only
        if kind == nil, !input.tags.isEmpty {
            customFields["tags"] = .array(input.tags.map { .string($0) })
        }
        // A topic's own title field ("Title", "Book"…) is a copy of the first line too
        var givenValues = input.fieldValues
        if kind == nil, let titleField = TopicFields.titleField(of: fields) {
            let name = name(from: text)
            if !name.isEmpty { givenValues[titleField.id] = .string(name) }
        }
        let values = keptValues(givenValues, fields: fields)
        if !values.isEmpty { customFields["_userFields"] = .object(values) }

        // Nothing written: the fields' own summary is the text
        var content = ChroniclesShapes.html(text)
        // Exercise has no writing: its text is made from its fields ("Running · 30 min · 3 mi")
        if kind == .exercise { content = "<p>\(ChroniclesShapes.escape(KindForms.exerciseSummary(customFields)))</p>" }
        if text.isEmpty, kind != .exercise {
            let summary = TopicFields.summary(fields, values: values)
            if !summary.isEmpty { content = "<p>\(ChroniclesShapes.escape(summary))</p>" }
        }

        // A day's lists and a shopping list: their text as Chronicles' save writes it
        let today = Day.key(for: now)
        switch kind {
        case .wins:
            // Its title (the one it already has, when edited) over the wins as a list, from the fields
            let items = (customFields["wins"]?.array ?? []).compactMap { win -> WinsList.Item? in
                guard let id = win["id"]?.string, let words = win["text"]?.string, !words.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                return WinsList.Item(id: id, text: words)
            }
            customFields["wins"] = ChroniclesShapes.wins(items)
            let kept = text.range(of: #"Wins: \d{2}/\d{2}/\d{4}"#, options: .regularExpression).map { range in String(text[range]) }
            content = ChroniclesShapes.winsContent(title: kept ?? ChroniclesShapes.listTitle("Wins", day: today), items)
        case .priorities:
            customFields["priorities"] = ChroniclesShapes.priorities(PriorityList.items(from: customFields["priorities"]))
            if text.isEmpty { content = "<p>\(ChroniclesShapes.escape(ChroniclesShapes.listTitle("Priorities", day: today)))</p>" }
        case .shoppingList:
            if text.isEmpty { content = "<p>\(ChroniclesShapes.escape(ChroniclesShapes.shoppingListTitle(now, timeZone: TimeZone.current)))</p>" }
        case .wellness:
            // A day with a flow logged is a period day
            if let flow = customFields["flowIntensity"]?.string { customFields["periodToday"] = .bool(!flow.isEmpty) }
        default: break
        }

        var metadata: [String: JSONValue] = ["_taxonomyId": .number(Double(input.topicID))]
        if !customFields.isEmpty { metadata["_customFields"] = .object(customFields) }
        return Composed(content: content, metadata: .object(metadata))
    }
}
