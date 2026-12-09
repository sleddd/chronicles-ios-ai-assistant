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
        var out: [String] = []
        if let t = MemoryTags.from(category) { out.append(t) }
        if let s = section, !s.isEmpty { out = EntryTags.adding(s.lowercased(), to: out) }
        return out
    }

    public func tagged(_ tag: String) -> Bool { allTags.contains { EntryTags.same($0, tag) } }

    public init(id: UUID = UUID(), text: String, category: Category, source: Source, confirmed: Bool, at: Date = Date()) {
        self.id = id; self.text = text; self.category = category; self.source = source; self.confirmed = confirmed
        self.createdAt = at; self.updatedAt = at; self.lastSeen = at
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
    public init(id: UUID = UUID(), marker: String, at: Date = Date()) { self.id = id; self.marker = marker; self.createdAt = at }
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
    public mutating func applySyncedFacts(_ incoming: [Fact], at: Date = Date()) {
        let retained = Set(incoming.map(\.id))
        let marked = Set(tombstones.map(\.id))
        for fact in facts where !retained.contains(fact.id) && !marked.contains(fact.id) {
            tombstones.append(Tombstone(id: fact.id, deletedAt: at))
        }
        // A later explicit restore from another device supersedes the local deletion marker.
        tombstones.removeAll { marker in
            incoming.contains { $0.id == marker.id && $0.updatedAt > marker.deletedAt }
        }
        facts = incoming
    }

    // MARK: changes the person makes

    @discardableResult
    public mutating func remember(_ text: String, category: Fact.Category, section: String? = nil, metadata: MemoryMetadata? = nil, at: Date = Date()) -> Fact {
        var f = Fact(text: text, category: category, source: .saidInChat, confirmed: true, at: at)
        f.section = section
        f.metadata = metadata
        facts.append(f)
        return f
    }

    public mutating func add(_ text: String, category: Fact.Category, at: Date = Date()) {
        facts.append(Fact(text: text, category: category, source: .addedByYou, confirmed: true, at: at))
    }

    /// An edit makes the fact confirmed and the person's wording the truth.
    public mutating func edit(_ id: UUID, text: String, category: Fact.Category? = nil, at: Date = Date()) {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return }
        preserveRevision(at: i, revisedAt: at)
        facts[i].text = text
        if let category { facts[i].category = category }
        facts[i].source = .editedByYou
        facts[i].confirmed = true
        if facts[i].metadata == nil { facts[i].metadata = MemoryMetadata() }
        facts[i].metadata?.evidence = .explicit
        facts[i].updatedAt = at
    }

    /// Deletes a fact (on every device). Returns it for Undo.
    @discardableResult
    public mutating func delete(_ id: UUID, at: Date = Date()) -> Fact? {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = facts.remove(at: i)
        tombstones.append(Tombstone(id: id, deletedAt: at))
        let derived = facts.filter { fact in
            let evidence = fact.metadata?.evidence
            return (evidence == .inferred || evidence == .reflection)
                && ((fact.metadata?.relatedIDs?.contains(id) ?? false) || fact.metadata?.supersedesID == id)
        }.map(\.id)
        for derivedID in derived { delete(derivedID, at: at) }
        for index in facts.indices {
            if facts[index].metadata?.relatedIDs?.contains(id) == true {
                facts[index].metadata?.relatedIDs?.removeAll { $0 == id }
                facts[index].updatedAt = at
            }
            if facts[index].metadata?.supersedesID == id {
                facts[index].metadata?.supersedesID = nil
                facts[index].updatedAt = at
            }
        }
        return removed
    }

    public mutating func undoDelete(_ fact: Fact, at: Date = Date()) {
        tombstones.removeAll { $0.id == fact.id }
        var f = fact; f.updatedAt = at
        facts.append(f)
    }

    public mutating func clearAll(at: Date = Date()) {
        tombstones += facts.map { Tombstone(id: $0.id, deletedAt: at) }
        facts = []
    }

    // MARK: learning

    /// Something Smith noticed in conversation and saved on his own (how an
    /// appointment went, news, a plan, a person, a like). Kept: nothing for them to
    /// approve (they can edit or remove it, on the Me page or in Chronicles).
    /// Returns nil when learning is paused or it's already known.
    public mutating func note(_ text: String, category: Fact.Category, section: String? = nil, day: String? = nil, metadata: MemoryMetadata? = nil, at: Date = Date()) -> Fact? {
        guard !paused else { return nil }
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // A life update carries its date, so "today" still makes sense next month
        if category == .updates, let day, !t.hasPrefix(Day.short(day)) { t = "\(Day.short(day)): \(t)" }
        var candidate = Fact(text: t, category: category, source: .noticed, confirmed: true, at: at)
        candidate.section = section
        candidate.metadata = metadata
        if let i = facts.firstIndex(where: {
            $0.text.caseInsensitiveCompare(t) == .orderedSame && $0.aboutSmith == candidate.aboutSmith
                && $0.metadata?.occurredAt == metadata?.occurredAt && $0.metadata?.evidence == metadata?.evidence
        }) {
            facts[i].lastSeen = at
            return nil
        }
        facts.append(candidate)
        return candidate
    }

    /// Adds facts suggested at the end of a conversation (kept, like the rest), unless
    /// learning is paused, the fact is sensitive (only an explicit "remember"
    /// saves those), or it's already known: in any words, as `similar(to:)` finds
    /// (the summary runs again after each pause, and Smith may have noted it himself).
    public mutating func suggest(_ suggestions: [(text: String, category: Fact.Category)], at: Date = Date()) -> [Fact] {
        var stated = MemoryMetadata()
        stated.evidence = .explicit; stated.subject = .user; stated.kinds = ["factual"]
        return suggestNotes(suggestions.prefix(3).map { SuggestedNote(text: $0.text, category: $0.category, metadata: stated) }, at: at)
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
    public mutating func suggestNotes(_ notes: [SuggestedNote], at: Date = Date()) -> [Fact] {
        guard !paused else { return [] }
        var added: [Fact] = []
        for s in notes {
            guard s.category != .sensitive, !s.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            var candidate = Fact(text: s.text, category: s.category, source: .noticed, confirmed: true, at: at)
            candidate.section = s.section
            candidate.metadata = s.metadata
            let known = similar(to: s.text).filter { $0.aboutSmith == candidate.aboutSmith }
            if !known.isEmpty {
                for f in known { if let i = facts.firstIndex(where: { $0.id == f.id }) { facts[i].lastSeen = at } }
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
        for i in facts.indices { facts[i].confirmed = true }
    }

    /// A memory's tags, replaced.
    public mutating func setTags(_ id: UUID, _ tags: [String], at: Date = Date()) {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return }
        facts[i].tags = MemoryTags.clean(tags)
        facts[i].updatedAt = at
    }

    /// Links memories to one another (each to every other), keeping the links they had.
    /// Returns how many links were new.
    @discardableResult
    public mutating func associate(_ ids: [UUID], at: Date = Date()) -> Int {
        var added = 0
        for id in ids {
            guard let i = facts.firstIndex(where: { $0.id == id }) else { continue }
            var metadata = facts[i].metadata ?? MemoryMetadata()
            var related = metadata.relatedIDs ?? []
            for other in ids where other != id && !related.contains(other) { related.append(other); added += 1 }
            guard related != (metadata.relatedIDs ?? []) else { continue }
            metadata.relatedIDs = related
            facts[i].metadata = metadata
            facts[i].updatedAt = at
        }
        return added
    }

    /// A memory no longer current: kept as it was, marked superseded by `by`.
    public mutating func supersede(_ id: UUID, by newer: UUID, at: Date = Date()) {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return }
        var metadata = facts[i].metadata ?? MemoryMetadata()
        metadata.state = .superseded
        var related = metadata.relatedIDs ?? []
        if !related.contains(newer) { related.append(newer) }
        metadata.relatedIDs = related
        facts[i].metadata = metadata
        facts[i].updatedAt = at
    }

    /// Smith moving a note: to another section, and/or to being about himself or about them.
    public mutating func move(_ id: UUID, section: String?, aboutSmith: Bool?, at: Date = Date()) {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return }
        if let section { facts[i].section = section }
        if let aboutSmith, aboutSmith != facts[i].aboutSmith { facts[i].category = aboutSmith ? .smith : .aboutYou }
        facts[i].updatedAt = at
    }

    /// Smith renaming one of his sections, on every note in it. Returns how many moved.
    @discardableResult
    public mutating func renameSection(_ old: String, to new: String, at: Date = Date()) -> Int {
        var n = 0
        for i in facts.indices where facts[i].sectionName.caseInsensitiveCompare(old) == .orderedSame {
            facts[i].section = new; facts[i].updatedAt = at; n += 1
        }
        return n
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
    /// roots the other has too (1 when one holds the other). `whole`: the share of the longer
    /// one's instead, so a note with something more to say isn't counted as the same. Below
    /// two shared roots is 0, so one word in common is never "the same".
    static func likeness(_ a: String, _ b: String, whole: Bool = false) -> Double {
        let pa = plain(a), pb = plain(b)
        guard !pa.isEmpty, !pb.isEmpty else { return 0 }
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty, !wb.isEmpty else { return 0 }
        if pa.contains(pb) || pb.contains(pa) { return 1 }
        let shared = wa.intersection(wb).count
        guard shared >= 2 else { return 0 }
        return Double(shared) / Double(whole ? max(wa.count, wb.count) : min(wa.count, wb.count))
    }

    static func plain(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
    public static func plainTextMatches(_ a: String, _ b: String) -> Bool { plain(a) == plain(b) }
    /// Words that say little about what a note is about.
    static let little: Set<String> = ["the", "and", "that", "with", "they", "them", "their", "have", "has", "had", "for", "this",
                                      "from", "about", "when", "what", "likes", "like", "really", "very", "just", "been", "into",
                                      "got", "get", "gets", "getting", "now", "recently", "today", "yesterday", "was", "were",
                                      "are", "is", "she", "her", "his", "him", "user", "person", "some", "also", "who", "which"]
    /// The meaningful words of a note, each cut to a rough root so plurals and tenses match.
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count > 2 && !little.contains($0) }.map(root))
    }
    /// "glasses" → "glass", "stories" → "story", "started" → "start", "running" → "runn": rough,
    /// but the same for both notes being compared, which is all it needs.
    static func root(_ w: String) -> String {
        guard w.count > 4 else { return w.hasSuffix("s") && !w.hasSuffix("ss") && w.count > 3 ? String(w.dropLast()) : w }
        if w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        for suffix in ["sses", "ing", "es", "ed"] where w.hasSuffix(suffix) {
            return suffix == "sses" ? String(w.dropLast(2)) : String(w.dropLast(suffix.count))
        }
        if w.hasSuffix("s"), !w.hasSuffix("ss") { return String(w.dropLast()) }
        return w
    }

    /// A short id for a note, as recall shows it: the first 8 characters of its UUID.
    public static func shortID(_ f: Fact) -> String { String(f.id.uuidString.lowercased().prefix(8)) }

    /// The note an id from recall names, or else the one sharing the most words with `ref`.
    public func find(_ ref: String) -> Fact? {
        let r = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]#"))
        if r.count >= 6, let f = facts.first(where: { $0.id.uuidString.lowercased().hasPrefix(r) }) { return f }
        let needle = Set(r.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 2 })
        func overlap(_ f: Fact) -> Int {
            needle.intersection(f.text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)).count
        }
        guard let best = facts.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else { return nil }
        return best
    }

    /// Smith changing one of his notes (something changed, or he had it wrong). Returns the old text.
    @discardableResult
    public mutating func revise(_ id: UUID, text: String, at: Date = Date()) -> String? {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return nil }
        let old = facts[i].text
        guard old != text else { return old }
        preserveRevision(at: i, revisedAt: at)
        facts[i].text = text; facts[i].updatedAt = at; facts[i].lastSeen = at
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
        let use = facts.filter { !excluding.contains($0.id) }.sorted { a, b in
            a.confirmed != b.confirmed ? a.confirmed : a.updatedAt > b.updatedAt
        }.prefix(Self.maxInContext)
        guard !use.isEmpty else { return nil }
        var lines = ["What you know about them (use it naturally; don't recite it back):"]
        for c in Fact.Category.allCases {
            let items = use.filter { $0.category == c }
            guard !items.isEmpty else { continue }
            lines.append("\(c.label):")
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
    public init(id: UUID = UUID(), day: String, text: String, at: Date = Date(), noteIDs: [UUID]? = nil) {
        self.id = id; self.day = day; self.text = text; self.updatedAt = at; self.noteIDs = noteIDs
    }
}
