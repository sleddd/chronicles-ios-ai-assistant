import Foundation

/// An entry's own tags (Chronicles' utils/entryTags.ts): custom tags on text
/// entries — the journal and topics of their own, never tasks or the other
/// built-in kinds. Kept in the entry's encrypted fields as `tags`, a list of names.
public enum EntryTags {
    public static let maxLength = 40
    public static let perEntry = 20

    /// A tag as typed, made tidy: one line, single spaces, no control characters, at most 40 characters.
    public static func clean(_ raw: String) -> String {
        let oneLine = raw.unicodeScalars.map { scalar in CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar) }.joined()
        return String(oneLine.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxLength))
    }

    public static func same(_ first: String, _ second: String) -> Bool {
        first.trimmingCharacters(in: .whitespaces).lowercased() == second.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// The tags in an entry's fields: names only, each once, in the order given, at most 20.
    public static func of(_ fields: JSONValue?) -> [String] {
        var tags: [String] = []
        for tagValue in fields?["tags"]?.array ?? [] {
            guard let tagName = tagValue.string else { continue }
            let tag = clean(tagName)
            if !tag.isEmpty, !tags.contains(where: { same($0, tag) }) { tags.append(tag) }
            if tags.count >= perEntry { break }
        }
        return tags
    }

    /// `tags` with `tag` added at the end (unchanged when it's blank, already there, or the list is full).
    public static func adding(_ tag: String, to tags: [String]) -> [String] {
        let cleaned = clean(tag)
        guard !cleaned.isEmpty, !tags.contains(where: { same($0, cleaned) }), tags.count < perEntry else { return tags }
        return tags + [cleaned]
    }

    public static func removing(_ tag: String, from tags: [String]) -> [String] { tags.filter { !same($0, tag) } }
}

/// A tagged text entry as Smith may show it: when it was written, its topic and its tags. Never its text.
public struct TaggedEntry: Equatable, Sendable {
    public var id: String
    public var day: String
    public var topic: String
    public var tags: [String]

    /// The tagged entries Smith may talk about. Nothing while the journal is kept from
    /// Smith (sharing off); never an entry in a "never mention" topic.
    public static func visible(_ records: [JournalRecord], mode: JournalShareMode, neverMention: Set<String>,
                               topics: [String: String]) -> [TaggedEntry] {
        guard mode != .off else { return [] }
        return records.compactMap { record in
            guard neverMention.isDisjoint(with: record.topicIDs) else { return nil }
            let topic = record.topicIDs.first.flatMap { topics[$0] } ?? "Journal"
            return TaggedEntry(id: record.id, day: record.day, topic: topic, tags: record.tags ?? [])
        }.sorted { ($0.day, $0.id) > ($1.day, $1.id) }
    }

    /// Every tag in use, most used first, then A–Z (Chronicles' tagsInUse).
    public static func inUse(_ entries: [TaggedEntry]) -> [(tag: String, count: Int)] {
        var tally: [String: (name: String, uses: Int)] = [:]
        for entry in entries {
            for tag in entry.tags {
                let lowercasedTag = tag.lowercased()
                tally[lowercasedTag] = (tally[lowercasedTag]?.name ?? tag, (tally[lowercasedTag]?.uses ?? 0) + 1)
            }
        }
        return tally.values.sorted { first, second in first.uses != second.uses ? first.uses > second.uses : first.name.localizedCompare(second.name) == .orderedAscending }
            .map { ($0.name, $0.uses) }
    }
}
