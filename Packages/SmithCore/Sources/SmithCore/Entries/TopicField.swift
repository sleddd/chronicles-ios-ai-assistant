import Foundation

/// One field a person added to a topic in Chronicles (Topics → a topic → Fields): its
/// label and what it holds. Chronicles' UserFieldDef; its values are saved in an entry's
/// `_customFields._userFields`, by the field's id.
public struct TopicField: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum FieldType: String, Codable, Sendable { case text, number, date, boolean, url }

    public let id: String
    public let label: String
    public let type: FieldType

    public init(id: String, label: String, type: FieldType) { self.id = id; self.label = label; self.type = type }

    /// The label as Chronicles shows it: its first letter a capital.
    public var displayLabel: String { label.prefix(1).uppercased() + label.dropFirst() }

    /// A text field for longer writing (a quote, notes, a review…): a box of several lines.
    public var isLongText: Bool {
        type == .text && label.range(of: "quote|note|review|description|thought|lyric|summary|comment|excerpt", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A quote, an excerpt or lyrics: written in italics.
    public var isQuote: Bool {
        type == .text && label.range(of: "quote|excerpt|lyric", options: [.regularExpression, .caseInsensitive]) != nil
    }
}

public enum TopicFields {
    /// The longest label and the most fields kept for one topic (no more than Chronicles lets anyone add).
    static let maxLabel = 80
    static let maxPerTopic = 50

    /// Chronicles' `topicCustomFields` setting (topic id → its fields), read defensively: an
    /// unknown type or a field without an id or label is left out.
    public static func parse(_ setting: JSONValue?) -> [String: [TopicField]] {
        var fieldsByTopic: [String: [TopicField]] = [:]
        for (topicID, definitions) in setting?.object ?? [:] {
            guard Int(topicID) != nil else { continue }
            let fields: [TopicField] = (definitions.array ?? []).compactMap { definition in
                guard let id = definition["id"]?.string ?? definition["id"]?.int.map(String.init), !id.isEmpty,
                      let label = definition["label"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty,
                      let type = definition["type"]?.string.flatMap(TopicField.FieldType.init(rawValue:)) else { return nil }
                return TopicField(id: String(id.prefix(40)), label: String(label.prefix(maxLabel)), type: type)
            }
            if !fields.isEmpty { fieldsByTopic[topicID] = Array(fields.prefix(maxPerTopic)) }
        }
        return fieldsByTopic
    }

    /// A topic's own title field: its first field, when that is a text field naming the entry
    /// ("Title", "Name", "Book"…). In the entry form the first line of the writing is the name,
    /// so this field is not asked for separately.
    public static func titleField(of fields: [TopicField]) -> TopicField? {
        guard let first = fields.first, first.type == .text,
              first.label.trimmingCharacters(in: .whitespaces).range(of: "^(title|name|book|song|track|album|artist name)$", options: [.regularExpression, .caseInsensitive]) != nil
        else { return nil }
        return first
    }

    /// The fields' values in one line ("Dune · Frank Herbert · 5"), as Chronicles writes an entry's
    /// text when only its fields were filled in. Yes/no fields are left out.
    public static func summary(_ fields: [TopicField], values: [String: JSONValue]) -> String {
        fields.compactMap { field -> String? in
            guard field.type != .boolean, let value = values[field.id] else { return nil }
            let text = displayText(value)
            return text.isEmpty ? nil : text
        }.joined(separator: " · ")
    }

    /// A value as JavaScript's String() would write it: 3 not 3.0.
    static func displayText(_ value: JSONValue) -> String {
        switch value {
        case .string(let text): return text
        case .number(let number): return number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
        case .bool(let flag): return flag ? "true" : "false"
        default: return ""
        }
    }

    /// What a number field holds, from what was typed: digits, a point and a minus kept; a number
    /// when it reads as one, the typing itself when not, and "" when empty (as Chronicles keeps it).
    public static func numberValue(_ typed: String) -> JSONValue {
        let kept = String(typed.filter { ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "-" })
        if kept.isEmpty { return .string("") }
        return Double(kept).map { .number($0) } ?? .string(kept)
    }
}
