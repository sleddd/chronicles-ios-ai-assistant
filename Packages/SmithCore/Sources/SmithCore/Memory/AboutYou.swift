import Foundation

/// What Smith learns about the person (plan, section 11). Separate from
/// Chronicles data; never written back; editable and deletable by the person.
public struct Fact: Codable, Equatable, Sendable, Identifiable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        /// `smith`: about Smith himself (his likes, dislikes, interests, what matters to him).
        case aboutYou, people, likes, dislikes, routines, style, updates, sensitive, smith
        public var label: String {
            switch self {
            case .aboutYou: "About you"; case .people: "People"; case .likes: "Likes"; case .dislikes: "Dislikes"
            case .routines: "Routines"; case .style: "How you like Smith to be"; case .updates: "Life updates"
            case .sensitive: "Private"; case .smith: "Smith's own"
            }
        }
    }
    public enum Source: String, Codable, Sendable { case saidInChat, noticed, addedByYou, editedByYou }

    public var id: UUID
    public var text: String
    public var category: Category
    public var source: Source
    public var confirmed: Bool
    public var createdAt: Date
    public var updatedAt: Date
    /// When it last came up (saved, or noted again).
    public var lastSeen: Date
    /// The section Smith keeps it in: a name he chooses. nil: the kind's own name (older notes).
    public var section: String? = nil
    public var metadata: MemoryMetadata? = nil
    public var revisions: [MemoryRevision]? = nil
    /// Its tags (Chronicles' own): what kind of memory it is and what it's about.
    /// nil on notes saved before tags (`allTags` works one out from the kind of note).
    public var tags: [String]? = nil

    /// Whom it is about: Smith himself, or them.
    public var aboutSmith: Bool { category == .smith || metadata?.subject == .companion }
    /// The section it shows under.
    public var sectionName: String { section.flatMap { $0.isEmpty ? nil : $0 } ?? category.label }

    /// The tags it carries: its own, or for a note from before tags, one from its kind and section.
    public var allTags: [String] {
        if let tags, !tags.isEmpty { return tags }
        var derivedTags: [String] = []
        if let categoryTag = MemoryTags.from(category) { derivedTags.append(categoryTag) }
        if let ownSection = section, !ownSection.isEmpty { derivedTags = EntryTags.adding(ownSection.lowercased(), to: derivedTags) }
        return derivedTags
    }

    public func tagged(_ tag: String) -> Bool { allTags.contains { EntryTags.same($0, tag) } }

    public init(id: UUID = UUID(), text: String, category: Category, source: Source, confirmed: Bool, at date: Date = Date()) {
        self.id = id; self.text = text; self.category = category; self.source = source; self.confirmed = confirmed
        self.createdAt = date; self.updatedAt = date; self.lastSeen = date
    }

    public var sourceLabel: String {
        switch source {
        case .saidInChat: "Said in chat"; case .noticed: "Smith noticed"
        case .addedByYou: "Added by you"; case .editedByYou: "Edited by you"
        }
    }
}

/// An old "won't learn again" marker. No longer made or kept: read only so the ones already
/// in Chronicles are recognized, and deleted there at the next sync.
public struct DontLearn: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var marker: String
    public var createdAt: Date
    public init(id: UUID = UUID(), marker: String, at date: Date = Date()) { self.id = id; self.marker = marker; self.createdAt = date }
}

/// Deleted records are kept as small markers so a delete syncs and doesn't come back.
public struct Tombstone: Codable, Equatable, Sendable, Hashable {
    public var id: UUID
    public var deletedAt: Date
    public init(id: UUID, deletedAt: Date) { self.id = id; self.deletedAt = deletedAt }
}

public struct AboutYouStore: Codable, Equatable, Sendable {
    public var facts: [Fact] = []
    public var tombstones: [Tombstone] = []
    public var paused = false
    public var shareWithHenry = false
    /// When memory upkeep last ran (see `MemoryMaintenance`).
    public var lastMaintained: Date? = nil
    /// What the last upkeep changed, in words (for the memory page).
    public var lastMaintenance: [String]? = nil

    /// Deletions that took something out of memory: every deletion but a duplicate merged into
    /// a memory that is kept (on any device; the merge is recorded on the kept one).
    public var erased: [Tombstone] {
        let merged = Set(facts.flatMap { $0.metadata?.mergedIDs ?? [] })
        return merged.isEmpty ? tombstones : tombstones.filter { !merged.contains($0.id) }
    }
    public init() {}

    public static let maxInContext = 40

    /// A disappearance from Chronicles is a deletion observed by this device.
    public mutating func applySyncedFacts(_ incoming: [Fact], at date: Date = Date()) {
        let retained = Set(incoming.map(\.id))
        let marked = Set(tombstones.map(\.id))
        for fact in facts where !retained.contains(fact.id) && !marked.contains(fact.id) {
            tombstones.append(Tombstone(id: fact.id, deletedAt: date))
        }
        // A later explicit restore from another device supersedes the local deletion marker.
        tombstones.removeAll { marker in
            incoming.contains { $0.id == marker.id && $0.updatedAt > marker.deletedAt }
        }
        facts = incoming
    }

    // MARK: changes the person makes

    @discardableResult
    public mutating func remember(_ text: String, category: Fact.Category, section: String? = nil, metadata: MemoryMetadata? = nil, at date: Date = Date()) -> Fact {
        var fact = Fact(text: text, category: category, source: .saidInChat, confirmed: true, at: date)
        fact.section = section
        fact.metadata = metadata
        facts.append(fact)
        return fact
    }

    public mutating func add(_ text: String, category: Fact.Category, at date: Date = Date()) {
        facts.append(Fact(text: text, category: category, source: .addedByYou, confirmed: true, at: date))
    }

    /// An edit makes the fact confirmed and the person's wording the truth.
    public mutating func edit(_ id: UUID, text: String, category: Fact.Category? = nil, at date: Date = Date()) {
        guard let factIndex = facts.firstIndex(where: { $0.id == id }) else { return }
        preserveRevision(at: factIndex, revisedAt: date)
        facts[factIndex].text = text
        if let category { facts[factIndex].category = category }
        facts[factIndex].source = .editedByYou
        facts[factIndex].confirmed = true
        if facts[factIndex].metadata == nil { facts[factIndex].metadata = MemoryMetadata() }
        facts[factIndex].metadata?.evidence = .explicit
        facts[factIndex].updatedAt = date
    }

    /// Deletes a fact (on every device). Returns it for Undo.
    @discardableResult
    public mutating func delete(_ id: UUID, at date: Date = Date()) -> Fact? {
        guard let factIndex = facts.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = facts.remove(at: factIndex)
        tombstones.append(Tombstone(id: id, deletedAt: date))
        let derived = facts.filter { fact in
            let evidence = fact.metadata?.evidence
            return (evidence == .inferred || evidence == .reflection)
                && ((fact.metadata?.relatedIDs?.contains(id) ?? false) || fact.metadata?.supersedesID == id)
        }.map(\.id)
        for derivedID in derived { delete(derivedID, at: date) }
        for index in facts.indices {
            if facts[index].metadata?.relatedIDs?.contains(id) == true {
                facts[index].metadata?.relatedIDs?.removeAll { $0 == id }
                facts[index].updatedAt = date
            }
            if facts[index].metadata?.supersedesID == id {
                facts[index].metadata?.supersedesID = nil
                facts[index].updatedAt = date
            }
        }
        return removed
    }

    public mutating func undoDelete(_ fact: Fact, at date: Date = Date()) {
        tombstones.removeAll { $0.id == fact.id }
        var restored = fact; restored.updatedAt = date
        facts.append(restored)
    }

    public mutating func clearAll(at date: Date = Date()) {
        tombstones += facts.map { Tombstone(id: $0.id, deletedAt: date) }
        facts = []
    }

    // MARK: learning

    /// Something Smith noticed in conversation and saved on his own (how an
    /// appointment went, news, a plan, a person, a like). Kept: nothing for them to
    /// approve (they can edit or remove it, on the Me page or in Chronicles).
    /// Returns nil when learning is paused or it's already known.
    public mutating func note(_ text: String, category: Fact.Category, section: String? = nil, day: String? = nil, metadata: MemoryMetadata? = nil, at date: Date = Date()) -> Fact? {
        guard !paused else { return nil }
        var noteText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !noteText.isEmpty else { return nil }
        // A life update carries its date, so "today" still makes sense next month
        if category == .updates, let day, !noteText.hasPrefix(Day.short(day)) { noteText = "\(Day.short(day)): \(noteText)" }
        var candidate = Fact(text: noteText, category: category, source: .noticed, confirmed: true, at: date)
        candidate.section = section
        candidate.metadata = metadata
        if let existingIndex = facts.firstIndex(where: { existing in
            existing.text.caseInsensitiveCompare(noteText) == .orderedSame && existing.aboutSmith == candidate.aboutSmith
                && existing.metadata?.occurredAt == metadata?.occurredAt && existing.metadata?.evidence == metadata?.evidence
        }) {
            facts[existingIndex].lastSeen = date
            return nil
        }
        facts.append(candidate)
        return candidate
    }

    /// Adds facts suggested at the end of a conversation (kept, like the rest), unless
    /// learning is paused, the fact is sensitive (only an explicit "remember"
    /// saves those), or it's already known: in any words, as `similar(to:)` finds
    /// (the summary runs again after each pause, and Smith may have noted it himself).
    public mutating func suggest(_ suggestions: [(text: String, category: Fact.Category)], at date: Date = Date()) -> [Fact] {
        var stated = MemoryMetadata()
        stated.evidence = .explicit; stated.subject = .user; stated.kinds = ["factual"]
        return suggestNotes(suggestions.prefix(3).map { SuggestedNote(text: $0.text, category: $0.category, metadata: stated) }, at: date)
    }

    /// A note offered by the end-of-conversation summary.
    public struct SuggestedNote: Sendable {
        public var text: String
        public var category: Fact.Category
        public var section: String?
        public var metadata: MemoryMetadata?
        public init(text: String, category: Fact.Category, section: String? = nil, metadata: MemoryMetadata? = nil) {
            self.text = text; self.category = category; self.section = section; self.metadata = metadata
        }
    }

    /// Adds notes from the end-of-conversation summary, as `suggest` does: never while learning is
    /// paused, never a private one, never one already known in other words (about the same one of them).
    public mutating func suggestNotes(_ notes: [SuggestedNote], at date: Date = Date()) -> [Fact] {
        guard !paused else { return [] }
        var added: [Fact] = []
        for note in notes {
            guard note.category != .sensitive, !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            var candidate = Fact(text: note.text, category: note.category, source: .noticed, confirmed: true, at: date)
            candidate.section = note.section
            candidate.metadata = note.metadata
            let known = similar(to: note.text).filter { $0.aboutSmith == candidate.aboutSmith }
            if !known.isEmpty {
                for knownFact in known { if let factIndex = facts.firstIndex(where: { $0.id == knownFact.id }) { facts[factIndex].lastSeen = date } }
                continue
            }
            facts.append(candidate)
            added.append(candidate)
        }
        return added
    }

    /// Notes from before every note was kept: kept now (none waits for approval or fades).
    public mutating func keepAll() {
        guard facts.contains(where: { !$0.confirmed }) else { return }
        for factIndex in facts.indices { facts[factIndex].confirmed = true }
    }

    /// A memory's tags, replaced.
    public mutating func setTags(_ id: UUID, _ tags: [String], at date: Date = Date()) {
        guard let factIndex = facts.firstIndex(where: { $0.id == id }) else { return }
        facts[factIndex].tags = MemoryTags.clean(tags)
        facts[factIndex].updatedAt = date
    }

    /// Links memories to one another (each to every other), keeping the links they had.
    /// Returns how many links were new.
    @discardableResult
    public mutating func associate(_ ids: [UUID], at date: Date = Date()) -> Int {
        var added = 0
        for id in ids {
            guard let factIndex = facts.firstIndex(where: { $0.id == id }) else { continue }
            var metadata = facts[factIndex].metadata ?? MemoryMetadata()
            var related = metadata.relatedIDs ?? []
            for other in ids where other != id && !related.contains(other) { related.append(other); added += 1 }
            guard related != (metadata.relatedIDs ?? []) else { continue }
            metadata.relatedIDs = related
            facts[factIndex].metadata = metadata
            facts[factIndex].updatedAt = date
        }
        return added
    }

    /// A memory no longer current: kept as it was, marked superseded by `by`. Nothing changes
    /// (false) when either is gone, or when they are the same memory.
    @discardableResult
    public mutating func supersede(_ id: UUID, by newer: UUID, at date: Date = Date()) -> Bool {
        guard id != newer, facts.contains(where: { fact in fact.id == newer }),
              let factIndex = facts.firstIndex(where: { fact in fact.id == id }) else { return false }
        var metadata = facts[factIndex].metadata ?? MemoryMetadata()
        metadata.state = .superseded
        var related = metadata.relatedIDs ?? []
        if !related.contains(newer) { related.append(newer) }
        metadata.relatedIDs = related
        facts[factIndex].metadata = metadata
        facts[factIndex].updatedAt = date
        return true
    }

    /// Smith moving a note: to another section, and/or to being about himself or about them.
    public mutating func move(_ id: UUID, section: String?, aboutSmith: Bool?, at date: Date = Date()) {
        guard let factIndex = facts.firstIndex(where: { $0.id == id }) else { return }
        if let section { facts[factIndex].section = section }
        if let aboutSmith, aboutSmith != facts[factIndex].aboutSmith { facts[factIndex].category = aboutSmith ? .smith : .aboutYou }
        facts[factIndex].updatedAt = date
    }

    /// Smith renaming one of his sections, on every note in it. Returns how many moved.
    @discardableResult
    public mutating func renameSection(_ old: String, to new: String, at date: Date = Date()) -> Int {
        var movedCount = 0
        for factIndex in facts.indices where facts[factIndex].sectionName.caseInsensitiveCompare(old) == .orderedSame {
            facts[factIndex].section = new; facts[factIndex].updatedAt = date; movedCount += 1
        }
        return movedCount
    }

    /// Saved notes that already say much the same as `text`: most of their meaningful words
    /// in common (as word roots: "glasses" and "glass" are one word), or one holding the other.
    public func similar(to text: String) -> [Fact] {
        facts.filter { Self.likeness(text, $0.text) >= 0.6 }
    }

    /// Saved notes that say the same thing as `text`, near enough word for word: never saved
    /// again, even when he asks for it to be kept as well.
    public func repeats(of text: String) -> [Fact] {
        facts.filter { Self.likeness(text, $0.text, whole: true) >= 0.85 }
    }

    /// How much two notes say the same, 0 to 1: the share of the shorter one's meaningful word
    /// roots the other has too (1 when one holds the other, word for word). `whole`: the share
    /// of the longer one's instead, so a note with something more to say isn't counted as the
    /// same. Below two shared roots is 0, so one word in common is never "the same". A note that
    /// says the opposite of the other ("dislikes" for "likes", "no longer", "doesn't", "not") is
    /// never the same, however many words they share.
    static func likeness(_ firstNote: String, _ secondNote: String, whole: Bool = false) -> Double {
        let firstTokens = tokens(firstNote), secondTokens = tokens(secondNote)
        guard !firstTokens.isEmpty, !secondTokens.isEmpty else { return 0 }
        let firstRoots = words(firstNote), secondRoots = words(secondNote)
        guard !firstRoots.isEmpty, !secondRoots.isEmpty else { return 0 }
        if opposed(firstTokens, secondTokens) { return 0 }
        // One holds the other as whole words in order: "has a dog" is not in "has a dogwood tree"
        if holds(firstTokens, secondTokens) || holds(secondTokens, firstTokens) { return 1 }
        let shared = firstRoots.intersection(secondRoots).count
        guard shared >= 2 else { return 0 }
        return Double(shared) / Double(whole ? max(firstRoots.count, secondRoots.count) : min(firstRoots.count, secondRoots.count))
    }

    /// How much two notes share in words alone (shared word roots over the shorter's), with no
    /// judgement of whether they agree: for checking a duplicate the model named, which may say the
    /// same thing one with "not" and one without ("would not accept" / "rejected"). At least two
    /// shared roots, else 0.
    static func overlap(_ firstNote: String, _ secondNote: String) -> Double {
        let firstRoots = words(firstNote), secondRoots = words(secondNote)
        guard !firstRoots.isEmpty, !secondRoots.isEmpty else { return 0 }
        if holds(tokens(firstNote), tokens(secondNote)) || holds(tokens(secondNote), tokens(firstNote)) { return 1 }
        let shared = firstRoots.intersection(secondRoots).count
        guard shared >= 2 else { return 0 }
        return Double(shared) / Double(min(firstRoots.count, secondRoots.count))
    }

    /// How much of a note's word roots another text still carries (0...1): whether new wording
    /// still says what the note said, with no judgement of "not".
    static func coverage(of note: String, in text: String) -> Double {
        let noteRoots = words(note)
        guard !noteRoots.isEmpty else { return 0 }
        return Double(noteRoots.intersection(words(text)).count) / Double(noteRoots.count)
    }

    /// A note's words in order, lower-cased ("doesn't" is "doesn", "t").
    static func tokens(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { character in !character.isLetter && !character.isNumber }).map(String.init)
    }

    /// Whether `container` has every word of `contained`, together and in the same order.
    static func holds(_ container: [String], _ contained: [String]) -> Bool {
        guard !contained.isEmpty, contained.count <= container.count else { return false }
        for startIndex in 0...(container.count - contained.count)
        where container[startIndex..<(startIndex + contained.count)].elementsEqual(contained) {
            return true
        }
        return false
    }

    /// Words that turn a statement into its opposite ("no" covers "no longer"; "n't" is read
    /// apart, see `isNegated`).
    static let negations: Set<String> = ["not", "no", "never", "cannot", "nor", "neither", "none", "nothing"]
    /// Prefixes that make a word its opposite ("dislikes", "unhappy").
    static let oppositePrefixes = ["dis", "un"]
    /// The shortest word an opposite prefix is taken off to compare ("un" + "fit").
    static let shortestOppositeStem = 3

    /// Whether one note says the opposite of the other: only one of them negated, or a word in
    /// one that is the other's word with an opposite prefix.
    static func opposed(_ firstTokens: [String], _ secondTokens: [String]) -> Bool {
        if isNegated(firstTokens) != isNegated(secondTokens) { return true }
        return hasOppositeWord(firstTokens, of: secondTokens) || hasOppositeWord(secondTokens, of: firstTokens)
    }

    /// Whether a note is negated: a negating word, or "n't" ("doesn't" splits into "doesn", "t";
    /// a "t" after anything else, as in "t-shirt", is not one).
    static func isNegated(_ tokens: [String]) -> Bool {
        for (position, token) in tokens.enumerated() {
            if negations.contains(token) { return true }
            if token == "t", position > 0, tokens[position - 1].hasSuffix("n") { return true }
        }
        return false
    }

    private static func hasOppositeWord(_ tokens: [String], of otherTokens: [String]) -> Bool {
        let ownWords = Set(tokens), otherWords = Set(otherTokens)
        let otherRoots = Set(otherTokens.map(root))
        for token in ownWords {
            for prefix in oppositePrefixes where token.hasPrefix(prefix) {
                let stem = String(token.dropFirst(prefix.count))
                guard stem.count >= shortestOppositeStem, !ownWords.contains(stem) else { continue }
                if otherWords.contains(stem) || otherRoots.contains(root(stem)) { return true }
            }
        }
        return false
    }

    static func plain(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
    public static func plainTextMatches(_ firstText: String, _ secondText: String) -> Bool { plain(firstText) == plain(secondText) }
    /// Words that say little about what a note is about.
    static let little: Set<String> = ["the", "and", "that", "with", "they", "them", "their", "have", "has", "had", "for", "this",
                                      "from", "about", "when", "what", "likes", "like", "really", "very", "just", "been", "into",
                                      "got", "get", "gets", "getting", "now", "recently", "today", "yesterday", "was", "were",
                                      "are", "is", "she", "her", "his", "him", "user", "person", "some", "also", "who", "which"]
    /// The meaningful words of a note, each cut to a rough root so plurals and tenses match.
    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count > 2 && !little.contains($0) }.map(root))
    }
    /// "glasses" → "glass", "stories" → "story", "started" → "start", "running" → "runn": rough,
    /// but the same for both notes being compared, which is all it needs.
    static func root(_ word: String) -> String {
        guard word.count > 4 else { return word.hasSuffix("s") && !word.hasSuffix("ss") && word.count > 3 ? String(word.dropLast()) : word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        for suffix in ["sses", "ing", "es", "ed"] where word.hasSuffix(suffix) {
            return suffix == "sses" ? String(word.dropLast(2)) : String(word.dropLast(suffix.count))
        }
        if word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    /// A short id for a note, as recall shows it: the first 8 characters of its UUID.
    public static func shortID(_ fact: Fact) -> String { String(fact.id.uuidString.lowercased().prefix(8)) }

    /// The note an id from recall names, or else (when `allowWordMatch`) the one sharing the
    /// most words with `reference`. Removing or changing a note passes `allowWordMatch: false`:
    /// a guess from shared words must never delete or rewrite the wrong note.
    public func find(_ reference: String, allowWordMatch: Bool = true) -> Fact? {
        let query = reference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]#"))
        if query.count >= 6, let idMatch = facts.first(where: { $0.id.uuidString.lowercased().hasPrefix(query) }) { return idMatch }
        guard allowWordMatch else { return nil }
        let needle = Set(query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 2 })
        func overlap(_ candidate: Fact) -> Int {
            needle.intersection(candidate.text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)).count
        }
        guard let best = facts.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else { return nil }
        return best
    }

    /// Smith changing one of his notes (something changed, or he had it wrong). Returns the old text.
    @discardableResult
    public mutating func revise(_ id: UUID, text: String, at date: Date = Date()) -> String? {
        guard let factIndex = facts.firstIndex(where: { $0.id == id }) else { return nil }
        let old = facts[factIndex].text
        guard old != text else { return old }
        preserveRevision(at: factIndex, revisedAt: date)
        facts[factIndex].text = text; facts[factIndex].updatedAt = date; facts[factIndex].lastSeen = date
        return old
    }

    private mutating func preserveRevision(at index: Int, revisedAt: Date) {
        let fact = facts[index]
        let revision = MemoryRevision(text: fact.text, metadata: fact.metadata, recordedAt: fact.updatedAt, revisedAt: revisedAt)
        facts[index].revisions = (fact.revisions ?? []) + [revision]
    }

    /// The "About you" block for Smith's context.
    /// `excluding`: facts to leave out this time (a letter leaves out what earlier letters already said).
    public func contextText(excluding: Set<UUID> = []) -> String? {
        // Confirmed first, and within each the most recent: past the limit it is the
        // oldest that drop out, never what they just asked Smith to remember
        let use = facts.filter { !excluding.contains($0.id) }.sorted { firstFact, secondFact in
            firstFact.confirmed != secondFact.confirmed ? firstFact.confirmed : firstFact.updatedAt > secondFact.updatedAt
        }.prefix(Self.maxInContext)
        guard !use.isEmpty else { return nil }
        var lines = ["What you know about them (use it naturally; don't recite it back):"]
        for category in Fact.Category.allCases {
            let items = use.filter { $0.category == category }
            guard !items.isEmpty else { continue }
            lines.append("\(category.label):")
            lines += items.map { "- \($0.text)" }
        }
        return lines.joined(separator: "\n")
    }
}

/// A conversation, kept as a summary only (plan, section 2).
public struct ConversationSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var day: String
    public var text: String
    public var updatedAt: Date
    /// The notes it drew on: those saved in its conversation, and deleted notes it resembles.
    /// nil on summaries from before this was recorded.
    public var noteIDs: [UUID]? = nil
    public init(id: UUID = UUID(), day: String, text: String, at date: Date = Date(), noteIDs: [UUID]? = nil) {
        self.id = id; self.day = day; self.text = text; self.updatedAt = date; self.noteIDs = noteIDs
    }
}
