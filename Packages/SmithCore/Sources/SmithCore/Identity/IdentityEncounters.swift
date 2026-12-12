import Foundation

/// Phase 7: recording where the companion's interests come up, and the discoveries and views it
/// notes. The journal is the evidence reflection reads (phase 8).
public enum IdentityEncounters {
    /// Aliases too common in everyday speech to count as an interest coming up ("what type of",
    /// "some space", "that rocks"). They still match questionnaire answers; detection skips them.
    public static let everydayAliases: Set<String> = [
        "type", "space", "rocks", "watches", "reading", "weather", "composition", "codes", "tea",
    ]

    /// One way of writing an interest, as a sequence of lowercased words.
    struct Spelling: Sendable {
        let words: [String]
        let interestID: String
    }

    /// Every detectable spelling, longest first, so "the history of science" wins over "history".
    static let spellings: [Spelling] = {
        var seen: Set<[String]> = []
        var spellings: [Spelling] = []
        for interest in IdentityTaxonomy.interests {
            for spelling in [interest.name, interest.id.replacingOccurrences(of: "_", with: " ")] + interest.aliases {
                guard !everydayAliases.contains(spelling.lowercased()) else { continue }
                var words = wordsOf(spelling)
                // "the ocean" is also just "ocean"
                if words.count > 1, words.first == "the" { words.removeFirst() }
                guard !words.isEmpty, seen.insert(words).inserted else { continue }
                spellings.append(Spelling(words: words, interestID: interest.id))
            }
        }
        return spellings.sorted { first, second in first.words.count > second.words.count }
    }()

    /// Lowercased words: letters and digits only, so matches fall on word boundaries and "art"
    /// is never found inside "start".
    static func wordsOf(_ text: String) -> [String] {
        text.lowercased()
            .split { character in !(character.isLetter || character.isNumber) }
            .map(String.init)
    }

    /// Taxonomy interest ids the text names, by name or alias, in the order they first appear.
    public static func detect(in text: String) -> [String] {
        let words = wordsOf(text)
        var found: [String] = []
        var position = 0
        while position < words.count {
            let match = spellings.first { spelling in matches(spelling.words, in: words, at: position) }
            if let match {
                if !found.contains(match.interestID) { found.append(match.interestID) }
                position += match.words.count
            } else {
                position += 1
            }
        }
        return found
    }

    /// Whether the phrase's words appear together in the text's words (for the person's own
    /// interest words that the taxonomy doesn't know).
    static func containsPhrase(_ phrase: String, inWords words: [String]) -> Bool {
        let phraseWords = wordsOf(phrase)
        guard !phraseWords.isEmpty, phraseWords.count <= words.count else { return false }
        return (0...(words.count - phraseWords.count)).contains { position in matches(phraseWords, in: words, at: position) }
    }

    static func matches(_ phraseWords: [String], in words: [String], at position: Int) -> Bool {
        guard position + phraseWords.count <= words.count else { return false }
        return phraseWords.indices.allSatisfy { offset in words[position + offset] == phraseWords[offset] }
    }

    /// Adds one encounter per interest, unless this conversation already has one for that
    /// interest from the same side; keeps the newest `IdentityJournal.encounterLimit`.
    public static func recording(_ interestIDs: [String], conversationID: UUID, at date: Date, raisedByPerson: Bool,
                                 in journal: IdentityJournal) -> IdentityJournal {
        var updated = journal
        for interestID in interestIDs {
            let alreadyRecorded = updated.encounters.contains { encounter in
                encounter.conversationID == conversationID && encounter.interestID == interestID
                    && encounter.raisedByPerson == raisedByPerson
            }
            guard !alreadyRecorded else { continue }
            updated.encounters.append(IdentityEncounter(interestID: interestID, conversationID: conversationID,
                                                        date: date, raisedByPerson: raisedByPerson))
        }
        if updated.encounters.count > IdentityJournal.encounterLimit {
            updated.encounters.removeFirst(updated.encounters.count - IdentityJournal.encounterLimit)
        }
        return updated
    }

    /// Adds a discovery, view or development; keeps the newest `IdentityJournal.developmentLimit`.
    public static func noting(_ development: IdentityDevelopment, in journal: IdentityJournal) -> IdentityJournal {
        var updated = journal
        updated.developments.append(development)
        if updated.developments.count > IdentityJournal.developmentLimit {
            updated.developments.removeFirst(updated.developments.count - IdentityJournal.developmentLimit)
        }
        return updated
    }
}

/// Lets the companion note something it found out, or a view it came to, about its own
/// interests. Facts about the person go to the memory tool, never here. It writes to the
/// companion's journal, so it counts as changing data: after untrusted text was read, the usual
/// go-ahead gate applies, and a page can't plant "discoveries" that later shape the identity.
public struct NoteDiscoveryTool: LocalTool {
    public static let textLimit = 200

    let record: @Sendable (_ kind: IdentityDevelopment.Kind, _ text: String, _ interestIDs: [String]) async -> Bool

    public init(record: @escaping @Sendable (_ kind: IdentityDevelopment.Kind, _ text: String, _ interestIDs: [String]) async -> Bool) {
        self.record = record
    }

    public var name: String { "note_discovery" }
    public var description: String { IdentityTexts.noteToolDescription }
    public var changesData: Bool { true }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "kind": ["type": "string", "enum": ["discovery", "view"], "description": .string(IdentityTexts.noteToolKindDescription)],
            "text": ["type": "string", "description": .string(IdentityTexts.noteToolTextDescription)],
            "interests": ["type": "array", "items": ["type": "string"], "description": .string(IdentityTexts.noteToolInterestsDescription)],
        ], "required": ["kind", "text"], "additionalProperties": false]
    }

    public func run(_ input: JSONValue) async throws -> String {
        guard let kindName = input["kind"]?.string, let kind = IdentityDevelopment.Kind(rawValue: kindName),
              kind == .discovery || kind == .view else { return IdentityTexts.noteRejectedKind }
        let text = (input["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return IdentityTexts.noteRejectedEmpty }
        guard text.count <= Self.textLimit else { return IdentityTexts.noteRejectedLength }
        // The interests it named, plus any the sentence itself names; unknown names are dropped
        let namedIDs = (input["interests"]?.array ?? []).compactMap { element in
            element.string.flatMap { interestName in IdentityTaxonomy.interestID(matching: interestName) }
        }
        var interestIDs: [String] = []
        for interestID in namedIDs + IdentityEncounters.detect(in: text) where !interestIDs.contains(interestID) {
            interestIDs.append(interestID)
        }
        return await record(kind, text, interestIDs) ? IdentityTexts.noteSaved : IdentityTexts.noteNotSaved
    }
}
