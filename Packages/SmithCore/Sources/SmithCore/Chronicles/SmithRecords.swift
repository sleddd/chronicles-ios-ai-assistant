import Foundation

// Smith's own data lives in Chronicles as ordinary entries, end-to-end
// encrypted like everything else, in one topic Smith creates: "AI Memory".
// Memories, conversation summaries, letters, reminders and the records of plan
// changes all live there, told apart by their tags (and `smithKind`). Every device
// reads and writes the same entries, so the Mac and the iPad always agree.
// Entries Smith made carry `smithKind` and `smithId`; ones the person adds in
// Chronicles themselves are read too (they're the person's to edit there).

public enum SmithTopics {
    /// The one topic: everything Smith keeps.
    public static let aiMemory = "AI Memory"

    // The topics Smith used before AI Memory. Read only so what's in them moves to AI Memory;
    // nothing new goes in them, and once empty the person deletes them in Chronicles.
    public static let memories = "Smith memories"
    public static let letters = "Smith letters"
    public static let conversations = "Smith conversations"
    /// The record of each plan Smith changed: what, why, what depended on it, what was left alone.
    public static let changes = "Smith changes"
    public static let reminders = "Smith reminders"
    public static let legacy = [memories, letters, conversations, changes, reminders]
    /// What the letters topic was first called. Too ordinary a name: a "Letters" topic
    /// of the person's own would have been read as Smith's. Only entries Smith itself
    /// made there (they carry `smithKind`) are still read, and they are moved across.
    public static let legacyLetters = "Letters"

    public static func isLegacyLetters(_ name: String?) -> Bool {
        name?.trimmingCharacters(in: .whitespaces).lowercased() == legacyLetters.lowercased()
    }

    /// The topic every closed chat is saved to: Chronicles' own, the one its "/save chat" uses.
    public static let savedChats = "Saved Chats"
    /// Where Apple Health's figures for each day are kept (never on the wellness card).
    public static let appleHealth = "Apple Health"

    /// The icon Smith gives a topic when it makes it (Chronicles' icon names): a brain for AI
    /// Memory, Chronicles' own for Saved Chats, a heart for Apple Health; none for the rest.
    public static func icon(for name: String) -> String? {
        if which(name) == aiMemory { return "brain" }
        switch name.trimmingCharacters(in: .whitespaces).lowercased() {
        case savedChats.lowercased(): return "comments"
        case appleHealth.lowercased(): return "heart-pulse"
        default: return nil
        }
    }

    /// Every topic name Smith treats as its own: AI Memory, then the old ones.
    public static let all = [aiMemory] + legacy

    /// Which of Smith's topics this is, if any.
    public static func which(_ name: String?) -> String? {
        guard let trimmedName = name?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        return all.first { $0.lowercased() == trimmedName }
    }

    public static func isLegacy(_ name: String?) -> Bool { which(name).map { $0 != aiMemory } ?? false }
}

/// The tags that say what kind of record an AI Memory entry is. Sam adds tags of his own
/// (subjects, people, projects) alongside them.
public enum MemoryTags {
    // Generated records
    public static let conversation = "conversation"
    public static let summary = "summary"
    public static let transcript = "transcript"
    public static let letter = "letter"
    public static let change = "change"
    public static let reminder = "reminder"

    /// Foundational classifications for memories, with what each means (shown to the model).
    public static let foundational: [(tag: String, meaning: String)] = [
        ("background", "lasting facts about who they are and what they do: personal and professional history, never what they did on one day"),
        ("personality", "characteristics and dispositions"),
        ("values", "principles and perspectives"),
        ("interest", "intellectual or recreational interests"),
        ("preference", "established likes and dislikes that shape their choices"),
        ("detail", "a small standalone fact about them: something they own, a song, film or dish they like; not their history, character or a lasting preference"),
        ("interaction", "how they like conversation to go: tone, words, boundaries"),
        ("event", "experiences and incidents, and passing moments: what they did, felt or were doing on a given day"),
        ("project", "projects and endeavors"),
        ("conversation", "conversational continuity"),
        ("idea", "concepts and intellectual explorations"),
        ("reflection", "developed understanding"),
        ("relationship", "shared experiences and familiarity"),
    ]

    /// The tags that mark a record as something other than a memory.
    static let recordKinds = [letter, reminder, change]

    /// A memory's tags as kept: tidy, each once, at most as many as an entry holds.
    public static func clean(_ tags: [String]) -> [String] {
        tags.reduce(into: [String]()) { kept, tag in kept = EntryTags.adding(tag.lowercased(), to: kept) }
    }

    /// A tag for a note saved before tags: from the kind of note it was.
    static func from(_ category: Fact.Category) -> String? {
        switch category {
        case .aboutYou: "background"
        case .people: "people"
        case .likes, .dislikes: "preference"
        case .routines: "routine"
        case .style: "interaction"
        case .updates: "event"
        case .sensitive: "private"
        case .smith: nil
        }
    }
}

/// One of Smith's records, as kept on the device.
public enum SmithRecord: Equatable, Sendable {
    case fact(Fact)
    case dontLearn(DontLearn)
    case letter(Letter)
    case conversation(ConversationSummary)
    case reminder(Reminder)

    public var id: UUID {
        switch self {
        case .fact(let savedFact): savedFact.id
        case .dontLearn(let dontLearnNote): dontLearnNote.id
        case .letter(let savedLetter): savedLetter.id
        case .conversation(let summary): summary.id
        case .reminder(let savedReminder): savedReminder.id
        }
    }

    /// Every record lives in AI Memory; its tags say what it is.
    public var topic: String { SmithTopics.aiMemory }

    /// The tags written on the entry: what kind of record it is, and a memory's own tags.
    public var tags: [String] {
        switch self {
        case .fact(let savedFact): savedFact.allTags
        case .dontLearn: []
        case .letter: [MemoryTags.letter]
        case .conversation: [MemoryTags.conversation, MemoryTags.summary]
        case .reminder: [MemoryTags.reminder]
        }
    }

    var kind: String {
        switch self {
        case .fact: "fact"; case .dontLearn: "dontLearn"; case .letter: "letter"; case .conversation: "conversation"; case .reminder: "reminder"
        }
    }

    /// The text that makes up the entry's content (what Chronicles shows).
    var text: String {
        switch self {
        case .fact(let savedFact): savedFact.text
        case .dontLearn(let dontLearnNote): dontLearnNote.marker
        case .letter(let savedLetter): savedLetter.text
        case .conversation(let summary): summary.text
        case .reminder(let savedReminder): savedReminder.text
        }
    }

    /// A stable fingerprint of everything stored, to tell what changed since the last sync.
    public var fingerprint: String {
        var fields = entryFields().mapValues { $0 }
        fields["text"] = .string(text)
        return (try? JSONValue.object(fields).encoded(sortedKeys: true)).flatMap { String(data: $0, encoding: .utf8) } ?? text
    }

    // Made once: asked for on every record of every merge.
    // (Never changed after it is set up, and ISO8601DateFormatter is safe to use from any thread.)
    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return formatter
    }()
    nonisolated(unsafe) private static let isoWholeSeconds = ISO8601DateFormatter()
    static func date(_ field: JSONValue?) -> Date? {
        guard let isoText = field?.string else { return nil }
        return iso.date(from: isoText) ?? isoWholeSeconds.date(from: isoText)
    }

    /// Every custom-field key `entryFields()` can write, for any kind. When one of Smith's
    /// entries is saved again these are replaced; any other field on the entry stays.
    static let fieldKeys: Set<String> = ["smithKind", "smithId", "category", "section", "source", "confirmed", "createdAt", "lastSeen",
                                         "date", "yourMessage", "favorite", "day", "time", "done", "memoryMetadata", "memoryRevisions", "noteIds",
                                         "tags", "writerId", "title"]

    /// Everything but the text, kept in the entry's custom fields.
    func entryFields() -> [String: JSONValue] {
        var customFields: [String: JSONValue] = ["smithKind": .string(kind), "smithId": .string(id.uuidString)]
        // Chronicles' own tags, so the entries can be filtered by them there
        if !tags.isEmpty { customFields["tags"] = .array(tags.map { .string($0) }) }
        switch self {
        case .fact(let savedFact):
            customFields["category"] = .string(savedFact.category.rawValue)
            if let section = savedFact.section { customFields["section"] = .string(section) }
            customFields["source"] = .string(savedFact.source.rawValue)
            customFields["confirmed"] = .bool(savedFact.confirmed)
            customFields["createdAt"] = .string(Self.iso.string(from: savedFact.createdAt))
            customFields["lastSeen"] = .string(Self.iso.string(from: savedFact.lastSeen))
            if let metadata = savedFact.metadata, let data = try? JSONEncoder().encode(metadata) {
                customFields["memoryMetadata"] = try? JSONValue.parse(data)
            }
            if let revisions = savedFact.revisions, let data = try? JSONEncoder().encode(revisions) {
                customFields["memoryRevisions"] = try? JSONValue.parse(data)
            }
        case .dontLearn(let dontLearnNote):
            customFields["createdAt"] = .string(Self.iso.string(from: dontLearnNote.createdAt))
        case .letter(let savedLetter):
            customFields["date"] = .string(Self.iso.string(from: savedLetter.date))
            if let yourMessage = savedLetter.yourMessage { customFields["yourMessage"] = .string(yourMessage) }
            customFields["favorite"] = .bool(savedLetter.isFavorite)
            if let writerID = savedLetter.writerID { customFields["writerId"] = .string(writerID.uuidString) }
            if let title = savedLetter.title { customFields["title"] = .string(title) }
        case .conversation(let summary):
            customFields["day"] = .string(summary.day)
            if let ids = summary.noteIDs { customFields["noteIds"] = .array(ids.map { .string($0.uuidString) }) }
        case .reminder(let savedReminder):
            customFields["day"] = .string(savedReminder.day ?? "")
            customFields["time"] = .string(savedReminder.time ?? "")
            customFields["done"] = .bool(savedReminder.done)
            customFields["createdAt"] = .string(Self.iso.string(from: savedReminder.createdAt))
        }
        return customFields
    }

    /// The entry's content and metadata for Chronicles.
    public func entry(topicID: Int) -> (content: String, metadata: JSONValue) {
        let html = text.components(separatedBy: "\n\n")
            .map { "<p>" + ChroniclesShapes.escape($0).replacingOccurrences(of: "\n", with: "<br>") + "</p>" }
            .joined()
        return (html, ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(entryFields())])
    }

    /// HTML back to text, paragraphs kept apart by a blank line (a letter keeps its shape).
    static func text(fromHTML html: String) -> String {
        var plainText = html
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"</(p|div|h[1-6]|li)>"#, with: "\n\n", options: [.regularExpression, .caseInsensitive])
        plainText = ExportParser.withoutTags(plainText)
        plainText = plainText.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return plainText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Reads an entry from one of Smith's topics. Entries the person added in
    /// Chronicles (no smithKind) are read as a memory, letter or summary by topic.
    public static func from(content: String, metadata: JSONValue, topic: String, entryID: Int, updatedAt: Date) -> SmithRecord? {
        let customFields = metadata["_customFields"] ?? [:]
        let text = Self.text(fromHTML: content)
        guard !text.isEmpty else { return nil }
        let id = customFields["smithId"]?.string.flatMap(UUID.init(uuidString:)) ?? UUID.fromEntry(entryID)
        let created = date(customFields["createdAt"]) ?? updatedAt
        let tags = EntryTags.of(customFields)
        func tagged(_ tag: String) -> Bool { tags.contains { EntryTags.same($0, tag) } }
        // Smith's change records are for reading in Chronicles; they are not kept on the device
        if topic == SmithTopics.changes || customFields["smithKind"]?.string == "planChange" || tagged(MemoryTags.change) { return nil }
        // An entry they wrote themselves: in AI Memory its tags say what it is; in an old topic, the topic
        let byTopic: String = switch topic {
        case SmithTopics.letters: "letter"
        case SmithTopics.conversations: "conversation"
        case SmithTopics.reminders: "reminder"
        case SmithTopics.aiMemory:
            tagged(MemoryTags.letter) ? "letter" : tagged(MemoryTags.reminder) ? "reminder"
                : tagged(MemoryTags.conversation) && tagged(MemoryTags.summary) ? "conversation" : "fact"
        default: "fact"
        }
        switch customFields["smithKind"]?.string ?? byTopic {
        case "reminder":
            // One line, as a reminder is; one they wrote in Chronicles themselves has only its words
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            var savedReminder = Reminder(id: id, text: String(line.prefix(Reminder.maxText)), day: validDay(customFields["day"]?.string),
                             time: validTime(customFields["time"]?.string), done: customFields["done"]?.bool ?? false, at: created)
            savedReminder.updatedAt = updatedAt
            return .reminder(savedReminder)
        case "dontLearn":
            return .dontLearn(DontLearn(id: id, marker: text, at: created))
        case "letter":
            var savedLetter = Letter(id: id, date: date(customFields["date"]) ?? created, yourMessage: customFields["yourMessage"]?.string, text: text,
                           favorite: customFields["favorite"]?.bool ?? false,
                           writerID: customFields["writerId"]?.string.flatMap(UUID.init(uuidString:)),
                           title: customFields["title"]?.string.map { String($0.prefix(LetterTitles.maxLength)) })
            savedLetter.updatedAt = updatedAt
            return .letter(savedLetter)
        case "conversation":
            let day = customFields["day"]?.string ?? Day.key(for: created, in: .current)
            let noteIDs = customFields["noteIds"]?.array.map { $0.compactMap { $0.string.flatMap(UUID.init(uuidString:)) } }
            return .conversation(ConversationSummary(id: id, day: day, text: text, at: updatedAt, noteIDs: noteIDs))
        default:
            // Where a memory came from, and whether they confirmed it, is believed only from one
            // Smith saved itself (it carries smithKind). One without it was written outside Smith's
            // memory (in Chronicles, or by any other writer to the topic), so it is not taken as
            // "they added it and confirmed it": it waits, unconfirmed, like something noticed.
            let savedBySmith = customFields["smithKind"]?.string != nil
            let source = savedBySmith ? customFields["source"]?.string.flatMap(Fact.Source.init(rawValue:)) ?? .addedByYou : .noticed
            let confirmed = savedBySmith ? customFields["confirmed"]?.bool ?? true : false
            var savedFact = Fact(id: id, text: text, category: customFields["category"]?.string.flatMap(Fact.Category.init(rawValue:)) ?? .aboutYou,
                         source: source, confirmed: confirmed, at: created)
            savedFact.updatedAt = updatedAt
            savedFact.lastSeen = date(customFields["lastSeen"]) ?? updatedAt
            savedFact.section = customFields["section"]?.string.flatMap { $0.isEmpty ? nil : $0 }
            if let data = try? customFields["memoryMetadata"]?.encoded() {
                savedFact.metadata = try? JSONDecoder().decode(MemoryMetadata.self, from: data)
            }
            if let data = try? customFields["memoryRevisions"]?.encoded() {
                savedFact.revisions = try? JSONDecoder().decode([MemoryRevision].self, from: data)
            }
            // Its tags as they are in Chronicles, where they may have been changed. Ones that are
            // only what an untagged older note is given (see `allTags`) leave it untagged
            if customFields["tags"] != nil, MemoryTags.clean(tags) != savedFact.allTags { savedFact.tags = MemoryTags.clean(tags) }
            return .fact(savedFact)
        }
    }
}

extension UUID {
    /// A stable id for an entry the person added in Chronicles.
    static func fromEntry(_ id: Int) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[0] = 0x53; bytes[1] = 0x4d  // "SM"
        withUnsafeBytes(of: Int64(id).bigEndian) { idBytes in for (byteIndex, idByte) in idBytes.enumerated() { bytes[8 + byteIndex] = idByte } }
        bytes[6] = (bytes[6] & 0x0f) | 0x80; bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// A record as it is in Chronicles.
public struct RemoteSmithRecord: Equatable, Sendable {
    public var entryID: Int
    public var record: SmithRecord
    /// Made by Smith (so Smith may edit or delete it); otherwise the person's own.
    public var owned: Bool
    /// Still in one of Smith's old topics (or its letters in the old "Letters"), to be moved to AI Memory.
    public var misplaced = false
    /// The old topic it's in, when misplaced.
    public var oldTopic: String? = nil
    public init(entryID: Int, record: SmithRecord, owned: Bool, misplaced: Bool = false, oldTopic: String? = nil) {
        self.entryID = entryID; self.record = record; self.owned = owned; self.misplaced = misplaced; self.oldTopic = oldTopic
    }
}

/// Works out, from what's in Chronicles, what's on this device, and what both
/// agreed on at the last sync, what to keep and what to send.
public enum SmithMerge {
    public struct Plan: Equatable, Sendable {
        /// The records this device should now hold.
        public var keep: [SmithRecord] = []
        /// New here: create in Chronicles.
        public var create: [SmithRecord] = []
        /// Changed here: update the entry.
        public var update: [(entryID: Int, record: SmithRecord)] = []
        /// Deleted here: delete the entry.
        public var delete: [Int] = []

        public static func == (lhs: Plan, rhs: Plan) -> Bool {
            lhs.keep == rhs.keep && lhs.create == rhs.create && lhs.delete == rhs.delete
                && lhs.update.map(\.entryID) == rhs.update.map(\.entryID) && lhs.update.map(\.record) == rhs.update.map(\.record)
        }
    }

    /// `base`: each record's fingerprint at the last sync. Chronicles wins a
    /// conflict (both changed), so nothing is ever lost silently on its side.
    /// Entries the person wrote in Chronicles themselves are treated the same as
    /// Smith's: what they change or delete in Smith is sent, not quietly put back.
    public static func plan(remote: [RemoteSmithRecord], local: [SmithRecord], base: [UUID: String]) -> Plan {
        var plan = Plan()
        let remoteByID = Dictionary(remote.map { ($0.record.id, $0) }, uniquingKeysWith: { first, _ in first })
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Keep a stable order: Chronicles' order, then what's only here
        let ids = remote.map(\.record.id) + local.map(\.id).filter { remoteByID[$0] == nil }
        var seen = Set<UUID>()
        for id in ids where seen.insert(id).inserted {
            let remoteRecord = remoteByID[id], localRecord = localByID[id], syncedFingerprint = base[id]
            switch (remoteRecord, localRecord) {
            case (let remoteRecord?, let localRecord?):
                if localRecord.fingerprint == remoteRecord.record.fingerprint || localRecord.fingerprint == syncedFingerprint || syncedFingerprint == nil {
                    plan.keep.append(remoteRecord.record)                  // same, only Chronicles changed, or never agreed on
                } else if remoteRecord.record.fingerprint == syncedFingerprint {
                    plan.keep.append(localRecord); plan.update.append((remoteRecord.entryID, localRecord))   // only this device changed
                } else {
                    plan.keep.append(remoteRecord.record)                  // both changed: Chronicles wins
                }
            case (let remoteRecord?, nil):
                if syncedFingerprint != nil {
                    plan.delete.append(remoteRecord.entryID)               // deleted here
                } else {
                    plan.keep.append(remoteRecord.record)                  // new from elsewhere
                }
            case (nil, let localRecord?):
                if syncedFingerprint == nil { plan.keep.append(localRecord); plan.create.append(localRecord) }   // new here
                // else: deleted elsewhere, so it goes here too
            case (nil, nil):
                break
            }
        }
        return plan
    }
}
